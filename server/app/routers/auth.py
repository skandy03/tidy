"""认证路由：首用户注册 / 登录 / 当前用户 / 邀请码注册（join）/ 初始化探测。

- /api/auth/register 仅当 users 表为空时放行（首用户即管理员），之后一律 403
  抢占用 INSERT...SELECT...WHERE NOT EXISTS 单语句完成（SQLite 原子），并发注册只会有一个成功
- /api/auth/login 用 OAuth2 form-data（对齐 shounabao 约定）
- /api/auth/status 公开探测（无需 token）：App 连接页三入口渲染依据（决策 2）
- /api/auth/join 邀请码注册：建号 + 入家庭一步完成（决策 2），邀请码校验失败按 IP 限速（决策 6）
"""
from datetime import datetime
from functools import lru_cache

from fastapi import APIRouter, Depends, HTTPException, Request, status
from fastapi.security import OAuth2PasswordRequestForm
from sqlalchemy import func, insert as sa_insert, literal, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .. import auth, models, schemas
from ..database import IMAGES_DIR, MEDIUM_DIR, THUMBS_DIR
from ..deps import bump_token_version, get_current_user, get_db
from ..images_utils import is_safe_filename
from ..observability import audit_event
from ..rate_limit import (
    client_ip,
    login_account_limiter,
    login_limiter,
    password_limiter,
)
from ..services import activity as activity_svc
from ..services.activity import log_activity
from ..services.invites import (
    INVITE_FAIL_DETAIL,
    INVITE_LOCK_DETAIL,
    claim_invite,
    invite_locked,
    record_invite_failure,
    validate_invite,
)
from ..timeutil import utc_now_naive

router = APIRouter(prefix="/api/auth", tags=["auth"])


def _now() -> datetime:
    return utc_now_naive()


@lru_cache(maxsize=1)
def _dummy_password_hash() -> str:
    """v1.13.10 第 10 项（M-7 切片）：账号不存在时也跑一次 bcrypt 的占位哈希，
    让「用户名存在/不存在」两条失败路径开销一致，消除时延枚举。惰性生成，不在导入期付 bcrypt 成本。"""
    return auth.hash_password("tidy-timing-equalizer-not-a-real-password")


def _validate_password(password: str) -> None:
    """v1.13.7：注册 / 邀请码注册 / 自助改密三入口统一密码策略。

    下限 6 字符；上限 72 UTF-8 字节（bcrypt 5.x 硬上限，超长会 ValueError）。
    """
    if len(password) < 6:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="密码至少 6 位")
    if len(password.encode("utf-8")) > 72:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="密码不能超过 72 字节（中文按 3 字节计）"
        )


def _norm_username(raw: str) -> str:
    """v1.13.11 第 7 项（M-7）：用户名归一化——去首尾空白，保留用户书写的大小写。

    长度闸也改在归一化之后判定，避免 `"  ab  "` 这类前后空串绕过 2~50 字符口径。
    """
    return (raw or "").strip()


def _find_user_by_username(db: Session, name: str):
    """按归一化用户名查用户：先精确匹配（存量库里可能已并存 alice/ALICE 两条），
    未命中再按 casefold 唯一化查找（SQLite lower() 仅折 ASCII，故两个变体都带上）。"""
    if not name:
        return None
    user = db.query(models.User).filter(models.User.username == name).first()
    if user is not None:
        return user
    folded = sorted({name.lower(), name.casefold()})
    return (
        db.query(models.User)
        .filter(func.lower(models.User.username).in_(folded))
        .first()
    )


@router.get("/status", response_model=schemas.AuthStatusOut)
def auth_status(db: Session = Depends(get_db)):
    """公开端点：系统是否已初始化（有无用户）。

    两条注册路径的统一口径：未初始化 → 只有首用户注册可用；
    已初始化 → register 恒 403，加入只能走 /join（邀请码注册）或 /api/houses/join（已登录凭码）。
    """
    return schemas.AuthStatusOut(initialized=db.query(models.User).count() > 0)


@router.post("/register", response_model=schemas.TokenOut, status_code=status.HTTP_201_CREATED)
def register(body: schemas.RegisterIn, db: Session = Depends(get_db)):
    # 快路径（非原子）：已初始化时直接 403，保持「关闭优先于参数校验」的原报错语义
    if db.query(models.User).count() > 0:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="系统已初始化，注册已关闭")
    uname = _norm_username(body.username)
    if len(uname) < 2 or len(uname) > 50:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="用户名长度需在 2~50 字符")
    _validate_password(body.password)
    if _find_user_by_username(db, uname) is not None:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="用户名已存在")
    # T1 原子抢占：先查后插在并发下可能双写两个首用户，
    # 用 INSERT...SELECT...WHERE NOT EXISTS 单语句（SQLite 下原子）兜底。
    stmt = sa_insert(models.User.__table__).from_select(
        ["id", "username", "email", "nickname", "hashed_password", "created_at"],
        select(
            literal(models._uuid()),
            literal(uname),
            literal(body.email),
            literal(body.nickname or uname),
            literal(auth.hash_password(body.password)),
            literal(_now()),
        ).where(
            select(func.count()).select_from(models.User.__table__).scalar_subquery() == 0
        ),
    )
    result = db.execute(stmt)
    if result.rowcount == 0:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="系统已初始化，注册已关闭")
    db.commit()
    user = db.query(models.User).filter(models.User.username == uname).first()
    return schemas.TokenOut(access_token=auth.create_access_token(user.id, user.token_version))


@router.post("/login", response_model=schemas.TokenOut)
def login(
    request: Request,
    form: OAuth2PasswordRequestForm = Depends(),
    db: Session = Depends(get_db),
):
    # v1.13.6：按 IP 失败限流，5 次锁 5 分钟；文案与 401 语义均不变（不泄露账号存在性）
    # v1.13.7：增加账号维度限流（同文案 429，不泄露账号是否存在），IP 由 client_ip 安全解析
    ip = client_ip(request)
    uname = _norm_username(form.username)
    account_key = "acct:" + uname.casefold()
    if login_limiter.remaining_lock(ip) > 0 or login_account_limiter.remaining_lock(account_key) > 0:
        audit_event("auth.login_blocked", username=uname, reason="rate_limited", ip=ip)
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="尝试次数过多，请 5 分钟后再试",
        )
    # v1.13.11 第 7 项（M-7）：用户名查找与注册口径统一——去空白 + casefold，
    # 登录大小写变体也能命中（存量精确匹配优先，老账号不受影响）
    user = _find_user_by_username(db, uname)
    if not user:
        # v1.13.10 第 10 项：不存在的账号同样做一次 bcrypt 校验，两条失败路径耗时对齐
        auth.verify_password(form.password, _dummy_password_hash())
        login_limiter.record_failure(ip)
        login_account_limiter.record_failure(account_key)
        audit_event("auth.login_failed", username=uname, reason="unknown_user", ip=ip)
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="用户名或密码错误")
    if not auth.verify_password(form.password, user.hashed_password):
        login_limiter.record_failure(ip)
        login_account_limiter.record_failure(account_key)
        audit_event("auth.login_failed", username=uname, user_id=user.id, reason="bad_password", ip=ip)
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="用户名或密码错误")
    login_limiter.clear(ip)
    login_account_limiter.clear(account_key)
    audit_event("auth.login_success", username=uname, user_id=user.id, ip=ip)
    return schemas.TokenOut(access_token=auth.create_access_token(user.id, user.token_version))


@router.put("/password")
def change_password(
    request: Request,
    body: schemas.PasswordChangeIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """v1.13.6：自助改密。复用 token_version 撤销全部旧 token，不签发新 token。

    v1.13.10 第 10 项（M-7 切片）：旧密码校验加用户维度限速（5 次错锁 5 分钟），
    防止 token 泄露后对旧密码无限爆破；计数独立于登录限速，互不污染。
    """
    pwd_key = f"pwd:{user.id}"
    if password_limiter.remaining_lock(pwd_key) > 0:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="原密码错误次数过多，请 5 分钟后再试",
        )
    if not auth.verify_password(body.old_password, user.hashed_password):
        password_limiter.record_failure(pwd_key)
        audit_event("auth.password_change_failed", user_id=user.id, reason="bad_old_password")
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="原密码错误")
    password_limiter.clear(pwd_key)
    _validate_password(body.new_password)
    if body.new_password == body.old_password:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="新密码不能与原密码相同")
    user.hashed_password = auth.hash_password(body.new_password)
    bump_token_version(db, user.id)
    db.commit()
    audit_event("auth.password_changed", user_id=user.id)
    return {"changed": True}


@router.post("/revoke-all")
def revoke_all_sessions(
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """v1.13.6：撤销当前用户全部会话（bump token_version，旧 token 全端点 401）。"""
    bump_token_version(db, user.id)
    db.commit()
    audit_event("auth.sessions_revoked", user_id=user.id)
    return {"revoked": True}


@router.get("/me", response_model=schemas.UserOut)
def me(user: models.User = Depends(get_current_user)):
    return user


@router.put("/me", response_model=schemas.UserOut)
def update_me(
    body: schemas.NicknameIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """v1.13.13 第 4 项：自助改昵称（1~40 字，去首尾空白后判定；无迁移）。

    只改 users.nickname，不动各家庭 membership.display_name（家庭内显示名独立）。
    """
    nickname = (body.nickname or "").strip()
    if len(nickname) < 1 or len(nickname) > 40:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="昵称长度需在 1~40 字符"
        )
    user.nickname = nickname
    db.commit()
    db.refresh(user)
    return user


@router.delete("/me")
def delete_me(
    body: schemas.DeleteAccountIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """v1.13.13 第 4 项：注销账号（最小口径）。

    - 登录密码二次确认（错 403，在任何写操作之前；独立限速）；
    - 名下仍有 owner 家庭 / 未归还借单 / 未完成盘点分派 → 409，先交接；
    - 删成员资格、作废本人创建的邀请码；历史动态署名是写入时快照，原样保留。
    """
    pwd_key = f"del:{user.id}"
    if password_limiter.remaining_lock(pwd_key) > 0:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="密码错误次数过多，请 5 分钟后再试",
        )
    if not body.password or not auth.verify_password(body.password, user.hashed_password):
        password_limiter.record_failure(pwd_key)
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN, detail="登录密码错误，注销已取消"
        )
    password_limiter.clear(pwd_key)

    owned = (
        db.query(models.HouseMembership)
        .filter(
            models.HouseMembership.user_id == user.id,
            models.HouseMembership.role == "owner",
        )
        .count()
    )
    if owned:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"你名下还有 {owned} 个家庭，请先转移屋主或删除家庭后再注销",
        )
    active_loans = (
        db.query(models.ItemLoan)
        .filter(
            models.ItemLoan.borrower_user_id == user.id,
            models.ItemLoan.status == "active",
        )
        .count()
    )
    if active_loans:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"你名下还有 {active_loans} 笔未归还借单，请先归还后再注销",
        )
    open_assignments = (
        db.query(models.InventoryAssignment)
        .join(
            models.InventorySession,
            models.InventorySession.id == models.InventoryAssignment.session_id,
        )
        .filter(
            models.InventoryAssignment.assignee_user_id == user.id,
            models.InventoryAssignment.status != "done",
            models.InventorySession.status == "active",
        )
        .count()
    )
    if open_assignments:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=(
                f"你还有 {open_assignments} 个未完成的盘点分派，"
                "请先完成或请屋主关闭后再注销"
            ),
        )

    memberships = (
        db.query(models.HouseMembership)
        .filter(models.HouseMembership.user_id == user.id)
        .all()
    )
    # 删除前快照各家庭显示名：删完 _display_name 只能回退成「有人」
    snapshot = [
        (m.house_id, activity_svc._display_name(db, user.id, m.house_id), m.role)
        for m in memberships
    ]
    for m in memberships:
        db.delete(m)
    db.query(models.HouseInvite).filter(
        models.HouseInvite.created_by == user.id
    ).update({"revoked": True}, synchronize_session=False)
    db.delete(user)
    db.commit()
    for house_id, name, role in snapshot:
        log_activity(
            house_id, user.id, "member_leave", "member", name,
            f"{name} 注销了账号",
            meta={"account_deleted": True, "role": role},
        )
    return {"deleted": True}


@router.put("/me/avatar", response_model=schemas.UserOut)
def set_avatar(
    body: schemas.AvatarIn,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """v7：把用户头像指向已上传的三档图片。

    body.original 是 /api/images/upload 返回的 original 文件名；校验 uuid 命名 + 原图存在。
    medium/thumb 由 images.thumb 接口按需懒生成（_ensure_derived），此处不强校验。
    旧图片文件交 image GC 清理（换头像不主动删，避免误删被其他记录引用）。
    """
    name = body.original
    if not is_safe_filename(name):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="头像文件名格式非法")
    stem = name.rsplit(".", 1)[0]
    # v1.13.14 第 10 项：校验上传者 / 同家庭归属，禁止拿别人的图片 uuid 当头像
    from .images import avatar_stem_claimable
    if not avatar_stem_claimable(db, user, stem):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="只能使用本人上传或本家庭已使用的图片作为头像",
        )
    # v1.13.14 第 10 项：校验上传者 / 同家庭归属，禁止拿别人的图片 uuid 当头像
    from .images import avatar_stem_claimable
    if not avatar_stem_claimable(db, user, stem):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="只能使用本人上传或本家庭已使用的图片作为头像",
        )
    original = IMAGES_DIR / name
    medium = MEDIUM_DIR / f"{stem}_m.webp"
    thumb = THUMBS_DIR / f"{stem}_t.webp"
    if not original.is_file() or not medium.is_file() or not thumb.is_file():
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="头像图片不存在，请先上传")
    user.avatar_file = name
    db.commit()
    db.refresh(user)
    return user


@router.delete("/me/avatar", response_model=schemas.UserOut)
def clear_avatar(
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """v7：置空头像，成员头像回退首字母；旧文件交 image GC。"""
    user.avatar_file = None
    db.commit()
    db.refresh(user)
    return user


@router.post("/join", response_model=schemas.TokenOut, status_code=status.HTTP_201_CREATED)
def join(body: schemas.JoinIn, request: Request, db: Session = Depends(get_db)):
    """邀请码注册（决策 2）：没有邀请码就永远进不来，不开放公开注册。

    并发安全：used_count 自增走条件 UPDATE，rowcount==1 才继续建号；
    同一 max_uses=1 的码并发下只能成功一次。校验失败按 IP 限速（决策 6）。
    """
    invite = validate_invite(db, body.invite_code, request, username=body.username)

    uname = _norm_username(body.username)
    if len(uname) < 2 or len(uname) > 50:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="用户名长度需在 2~50 字符")
    _validate_password(body.password)
    if _find_user_by_username(db, uname) is not None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="用户名已被使用，换一个试试；已是注册用户请登录后在家庭页凭码加入",
        )

    # 原子占码：并发用同一 max_uses=1 的码只能成功一次
    if not claim_invite(db, invite):
        db.rollback()
        # v1.13.12 第 1 项：先判锁再计次（第 5 次失败仍回 400 并落锁，第 6 次起 429）
        if invite_locked(request, username=body.username):
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS, detail=INVITE_LOCK_DETAIL
            )
        record_invite_failure(request, username=body.username)
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=INVITE_FAIL_DETAIL,
        )

    try:
        user = models.User(
            username=uname,
            hashed_password=auth.hash_password(body.password),
            nickname=body.nickname or uname,
        )
        db.add(user)
        db.flush()
        db.add(
            models.HouseMembership(
                house_id=invite.house_id,
                user_id=user.id,
                role=invite.role,
                display_name=body.nickname or uname,
            )
        )
        invite.used_at = _now()
        invite.used_by = user.id
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST, detail="用户名已被使用，换一个试试"
        )
    # v1.14.0 S5：成功不无条件清零失败计数，保留 IP 防爆破计数
    return schemas.TokenOut(access_token=auth.create_access_token(user.id, user.token_version))
