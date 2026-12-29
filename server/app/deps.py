"""公共依赖：数据库会话、当前用户（含 token_version 撤销）、成员资格裁决。

v6 家庭共享：
- get_current_user 校验 JWT payload 的 tv 与库中 token_version 一致，
  改角色/移除成员时 token_version+1 → 旧 token 全端点立即 401（决策 4-A）
- get_house_member：house-scoped 路由统一裁决闸——非成员 404（不透露存在性），
  角色不够 403（服务端唯一裁决者，客户端隐藏入口只是体验层）
"""
import logging

from fastapi import Depends, HTTPException, status
from fastapi.security import OAuth2PasswordBearer
from sqlalchemy import text
from sqlalchemy.exc import OperationalError, TimeoutError as PoolTimeoutError
from sqlalchemy.orm import Session

import os

from . import auth, models
from .database import SessionLocal, WriteSessionLocal
from .services import activity as activity_svc

# tokenUrl 仅为 OpenAPI 文档展示用
oauth2_scheme = OAuth2PasswordBearer(tokenUrl="/api/auth/login", auto_error=False)

logger = logging.getLogger("tidy.deps")

ROLE_ORDER = {"viewer": 0, "editor": 1, "owner": 2}

# v1.13.12 第 5 项（F1）：资源不存在与无权访问统一文案（物品/空间/目标家庭级）。
# 不再区分「不存在 / 跨家庭 / 无权」，消除存在性预言机。
RESOURCE_NOT_FOUND_DETAIL = "资源不存在或无权访问"

# v1.13.13 第 6 项（F1/A3）：写锁等待超时统一 503 + Retry-After。
# 客户端不自动重试（B4），由用户稍后再点；服务端给出明确可等待秒数。
BUSY_DETAIL = "服务繁忙，请稍后重试"
BUSY_RETRY_AFTER = "2"


CONFLICT_DETAIL = "资源已存在或名称冲突"


def conflict_http_error(detail: str = CONFLICT_DETAIL) -> HTTPException:
    """409 统一构造（v1.13.13 第 11 项）：唯一索引冲突（重复 id / 同名 / 短码撞车）同口径。"""
    return HTTPException(status_code=status.HTTP_409_CONFLICT, detail=detail)


def busy_http_error() -> HTTPException:
    """503 + Retry-After 统一构造（锁等待超时 / 连接池等待超时同口径）。"""
    return HTTPException(
        status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
        detail=BUSY_DETAIL,
        headers={"Retry-After": BUSY_RETRY_AFTER},
    )


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


def get_db_write():
    """写事务 session：读前 `BEGIN IMMEDIATE` 取 SQLite 写锁（v1.11.7 D1=B）。

    供借出/归还/延期/取消等「读-判-写」入口使用。普通 get_db 用默认 DEFERRED
    隔离级别，SQLite 在首次**写**才升级锁，无法串行化「先读后写」竞态；本依赖
    绑 autocommit 写引擎，在第一条语句前显式 BEGIN IMMEDIATE，使整段读-改-写
    同处一个写事务、读前即持 RESERVED 锁。锁等待超 busy_timeout → OperationalError
    （"database is locked"），依赖阶段捕获转 503 + Retry-After（FastAPI 会把未捕获的
    OperationalError 变 500，故须在此转）；finally 兜底回滚释放锁。
    """
    db = WriteSessionLocal()
    try:
        try:
            db.execute(text("BEGIN IMMEDIATE"))
        except OperationalError as exc:
            # v1.13.13 第 6 项：锁等待超时（database is locked / busy）→ 503 + Retry-After；
            # 其它 OperationalError（如只读库）原样上抛，交由全局处理器判 503「存储目录不可写」
            low = str(exc).lower()
            if "locked" in low or "busy" in low:
                raise busy_http_error() from exc
            raise
        except PoolTimeoutError as exc:
            # v1.13.13 第 6 项：连接池等待超时（并发突发把池借空）同样 503 + Retry-After，
            # 不让请求挂到 pool_timeout 之后变成 500
            raise busy_http_error() from exc
        yield db
    finally:
        if db.in_transaction():
            db.rollback()
        db.close()


def get_current_user(
    token: str | None = Depends(oauth2_scheme),
    db: Session = Depends(get_db),
) -> models.User:
    if not token:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="未登录",
            headers={"WWW-Authenticate": "Bearer"},
        )
    payload = auth.decode_token(token)
    if not payload or not payload.get("sub"):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="登录已过期，请重新登录",
            headers={"WWW-Authenticate": "Bearer"},
        )
    user = db.get(models.User, payload["sub"])
    if not user:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="用户不存在，请重新登录",
            headers={"WWW-Authenticate": "Bearer"},
        )
    # v6：token_version 不一致 = 权限已变更（被移出/降级/重置），旧 token 全端点失效
    # v1.14.0 S10：tv 非数字返回 401 而非 500；user.token_version 为 None 按 0 处理
    raw_tv = payload.get("tv", 0)
    if isinstance(raw_tv, bool) or not isinstance(raw_tv, (int, str)):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="登录凭证无效，请重新登录",
            headers={"WWW-Authenticate": "Bearer"},
        )
    try:
        token_tv = int(raw_tv)
    except ValueError:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="登录凭证无效，请重新登录",
            headers={"WWW-Authenticate": "Bearer"},
        )
    if token_tv != (user.token_version or 0):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="权限已变更，请重新登录",
            headers={"WWW-Authenticate": "Bearer"},
        )
    return user


def bump_token_version(db: Session, user_id: str) -> None:
    """撤销目标用户全部旧 token（改角色/移除成员时调用）。"""
    user = db.get(models.User, user_id)
    if user:
        user.token_version = (user.token_version or 0) + 1


def ensure_house_owner(db: Session, house_id: str) -> bool:
    """v1.13.13 第 4 项：无主家庭自救（best-effort）。

    屋主账号被 DB 直删后，house.owner_id 悬空且成员表里没有 owner：由最早加入的
    editor 自动认领屋主并留一条 owner_claim 动态。返回是否改写了成员角色。
    v1.14.0 S10：所有实际写操作隔离到独立 WriteSessionLocal 写事务，
    主读依赖传入的 db 全程只读、不写库、不 commit；写后结束只读快照以便当前请求读到新角色。
    任何异常只记日志，不影响主请求。
    """
    try:
        house = db.get(models.House, house_id)
        if house is None:
            return False
        owner_m = (
            db.query(models.HouseMembership)
            .filter(
                models.HouseMembership.house_id == house_id,
                models.HouseMembership.role == "owner",
            )
            .first()
        )
        if owner_m is not None:
            if house.owner_id:
                return False
            with WriteSessionLocal() as wdb:
                wdb.execute(text("BEGIN IMMEDIATE"))
                wdb.query(models.House).filter(
                    models.House.id == house_id,
                    models.House.owner_id.is_(None),
                ).update({"owner_id": owner_m.user_id}, synchronize_session=False)
                wdb.commit()
            db.rollback()  # 结束只读快照
            return False
        candidate = (
            db.query(models.HouseMembership)
            .filter(
                models.HouseMembership.house_id == house_id,
                models.HouseMembership.role == "editor",
            )
            .order_by(
                models.HouseMembership.joined_at.asc(),
                models.HouseMembership.id.asc(),
            )
            .first()
        )
        if candidate is None:
            return False
        with WriteSessionLocal() as wdb:
            try:
                wdb.execute(text("BEGIN IMMEDIATE"))
                # 写锁内复核并发下仍无主且候选者仍是 editor
                still_owner = (
                    wdb.query(models.HouseMembership)
                    .filter(
                        models.HouseMembership.house_id == house_id,
                        models.HouseMembership.role == "owner",
                    )
                    .first()
                )
                if still_owner is not None:
                    wdb.rollback()
                    return False
                cand = wdb.get(models.HouseMembership, candidate.id)
                if cand is None or cand.role != "editor":
                    wdb.rollback()
                    return False
                cand.role = "owner"
                wdb.get(models.House, house_id).owner_id = cand.user_id
                wdb.commit()
            except Exception:
                wdb.rollback()
                raise
        activity_svc.log_activity(
            house_id, candidate.user_id, "owner_claim", "member",
            activity_svc._display_name(db, candidate.user_id, house_id),
            activity_svc.summary_owner_claim(db, candidate.user_id, house_id),
            target_id=candidate.user_id,
            meta={"reason": "ownerless_auto_claim"},
        )
        db.rollback()  # 结束只读快照，让 get_membership 的 refresh 看到新角色
        return True
    except Exception:  # noqa: BLE001
        logger.exception("ownerless house claim failed (house=%s)", house_id)
        return False


def get_membership(
    db: Session, user: models.User, house_id: str
) -> models.HouseMembership:
    """查成员资格：非成员 404（不透露家庭存在性），角色不足 403。"""
    m = (
        db.query(models.HouseMembership)
        .filter(
            models.HouseMembership.house_id == house_id,
            models.HouseMembership.user_id == user.id,
        )
        .first()
    )
    if not m:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=RESOURCE_NOT_FOUND_DETAIL)
    # v1.13.13 第 4 项：屋主不是本人时顺带确认家庭有没有主（无主则自动接手）
    if m.role != "owner" and ensure_house_owner(db, house_id):
        try:
            db.refresh(m)
        except Exception:  # noqa: BLE001 行被并发删除时按原成员资格返回
            pass
    return m


def require_house_role(min_role: str = "viewer"):
    """FastAPI 依赖工厂：按路径 house_id 裁决成员资格与最低角色。

    用法：`m: models.HouseMembership = Depends(require_house_role("editor"))`
    """

    def dependency(
        house_id: str,
        user: models.User = Depends(get_current_user),
        db: Session = Depends(get_db),
    ) -> models.HouseMembership:
        m = get_membership(db, user, house_id)
        if ROLE_ORDER.get(m.role, -1) < ROLE_ORDER[min_role]:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN, detail="没有编辑权限"
            )
        return m

    return dependency


def user_house_ids(db: Session, user_id: str) -> list[str]:
    """当前用户是其成员的全部家庭 id。"""
    rows = (
        db.query(models.HouseMembership.house_id)
        .filter(models.HouseMembership.user_id == user_id)
        .all()
    )
    return [r[0] for r in rows]


def user_owned_house_ids(db: Session, user_id: str) -> list[str]:
    """当前用户是屋主的全部家庭 id（export/import/maintenance 闸用）。"""
    rows = (
        db.query(models.HouseMembership.house_id)
        .filter(
            models.HouseMembership.user_id == user_id,
            models.HouseMembership.role == "owner",
        )
        .all()
    )
    return [r[0] for r in rows]


def user_has_min_role_anywhere(db: Session, user_id: str, min_role: str = "editor") -> bool:
    """全局资源（categories/tags/attributes 等无 house_id 的表）写操作闸：
    用户在任意家庭持有 min_role 即放行——viewer 全家只读。

    v1.13.9 第 2 项：本函数不再用于全局字典写闸（自建家庭即解锁的 H-2 残留），
    全局字典写改走 require_instance_admin；保留本函数供其他「任意家庭」语义复用。"""
    rows = (
        db.query(models.HouseMembership.role)
        .filter(models.HouseMembership.user_id == user_id)
        .all()
    )
    return any(ROLE_ORDER.get(r[0], -1) >= ROLE_ORDER[min_role] for r in rows)


def instance_admin_user_ids(db: Session) -> list[str]:
    """v1.13.9 第 2 项：实例管理员认定（单机自托管无全局角色表，取最小实现）。

    优先级：
    ① `TIDY_ADMIN_USERNAMES`（env，逗号分隔用户名）显式名单；
    ② env 为 `*` → 不设限（仅限单用户/测试环境，DEPLOY.md 已警示）；
    ③ env 未配置 → 回退「注册时间最早且当前仍是任一家庭屋主」的用户。
    返回 `["*"]` 表示全员放行；空列表表示无人是管理员（相关闸全拒）。"""
    raw = (os.environ.get("TIDY_ADMIN_USERNAMES") or "").strip()
    if raw == "*":
        return ["*"]
    if raw:
        names = [n.strip() for n in raw.split(",") if n.strip()]
        if names:
            rows = db.query(models.User.id).filter(models.User.username.in_(names)).all()
            return [r[0] for r in rows]
    row = (
        db.query(models.HouseMembership.user_id)
        .join(models.User, models.User.id == models.HouseMembership.user_id)
        .filter(models.HouseMembership.role == "owner")
        .order_by(models.User.created_at.asc(), models.User.id.asc())
        .first()
    )
    return [row[0]] if row else []


def is_instance_admin(db: Session, user_id: str) -> bool:
    ids = instance_admin_user_ids(db)
    return "*" in ids or user_id in ids


def require_instance_admin(
    db: Session, user: models.User, detail: str = "仅实例管理员可执行该操作"
) -> None:
    """GC / 全局字典写闸（v1.13.9 第 2 项）：自建家庭不再自动解锁实例级特权。

    双条件：① 实例管理员（env 名单或最早注册屋主回退）；② 在任意家庭持有
    editor+ 角色——防止 viewer 被 env 误配成管理员后绕过只读语义。"""
    if not is_instance_admin(db, user.id) or not user_has_min_role_anywhere(db, user.id, "editor"):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail=detail)
