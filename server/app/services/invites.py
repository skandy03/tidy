"""邀请码服务（v6）：生成查重 / 校验限速 / 原子占码。

- 字符集与 spaces/items 短码同族（决策 1：同字符集、不同命名空间与生命周期）
- v1.13.12 第 1 项（M-6）：邀请码独立长度 INVITE_CODE_LEN=6（物品/空间 4 位短码与打印标签
  协议不动），存量 4 位码在有效期内照常校验；校验失败统一文案消除存在性预言机；
  IP + 账号双维限速，锁定期命中正确码放行（防 DoS 合法加入）；撤销/过期码冷却防复用
- code 全局 unique 索引兜底；查重范围 = 未撤销且未过期的存量码 + 冷却期内的码
"""
import os
import secrets
from datetime import datetime, timedelta

from fastapi import HTTPException, Request, status
from sqlalchemy import update
from sqlalchemy.orm import Session

from .. import models
from ..rate_limit import client_ip, invite_limiter
from ..routers.codes import CODE_ALPHABET
from ..timeutil import utc_now_naive

_GEN_RETRIES = 10

# v1.13.12 第 1 项：邀请码独立长度（30^6 ≈ 7.29e8 组合），与 4 位物品/空间短码解耦
INVITE_CODE_LEN = 6
# 撤销/过期后同码冷却期（按 expires_at 判断，零 schema 变更）
INVITE_REUSE_COOLDOWN_HOURS = 24
# v1.15.0 P1-3：邀请码默认有效期（小时）可配——环境变量 TIDY_INVITE_DEFAULT_HOURS，
# 未设/非法一律回落 72h，并夹在 1..168（7 天）内与创建校验口径一致。
INVITE_DEFAULT_HOURS_ENV = "TIDY_INVITE_DEFAULT_HOURS"
INVITE_DEFAULT_HOURS = 72
INVITE_MAX_HOURS = 24 * 7


def invite_default_hours() -> int:
    raw = os.getenv(INVITE_DEFAULT_HOURS_ENV, "").strip()
    if not raw:
        return INVITE_DEFAULT_HOURS
    try:
        hours = int(raw)
    except ValueError:
        return INVITE_DEFAULT_HOURS
    return max(1, min(INVITE_MAX_HOURS, hours))


# 统一失败文案：不区分「不存在 / 已撤销 / 已过期 / 次数用完」，消除存在性预言机
INVITE_FAIL_DETAIL = "邀请码无效或已失效，请核对后重试"
INVITE_LOCK_DETAIL = "尝试次数过多，请 5 分钟后再试"


def _now() -> datetime:
    return utc_now_naive()


def _invite_keys(request: Request, *, user=None, username: str | None = None) -> list[str]:
    """限速键：IP 维度 + 账号维度（已登录按 user.id；注册加入按用户名归一化）。"""
    keys = ["ip:" + client_ip(request)]
    if user is not None:
        keys.append("acct:" + str(user.id))
    elif username:
        keys.append("acct:" + username.strip().casefold())
    return keys


def _locked(keys: list[str]) -> bool:
    return any(invite_limiter.remaining_lock(k) > 0 for k in keys)


def invite_locked(request: Request, *, user=None, username: str | None = None) -> bool:
    """当前请求是否处于邀请码限速锁定（供占码失败分支判定 429/400）。"""
    return _locked(_invite_keys(request, user=user, username=username))


def record_invite_failure(request: Request, *, user=None, username: str | None = None) -> None:
    """记一次邀请码失败（占码落败等路径与校验失败同口径）。"""
    for k in _invite_keys(request, user=user, username=username):
        invite_limiter.record_failure(k)


def clear_failures(request: Request, *, user=None, username: str | None = None) -> None:
    for k in _invite_keys(request, user=user, username=username):
        invite_limiter.clear(k)


def validate_invite(
    db: Session,
    raw_code: str,
    request: Request,
    *,
    user=None,
    username: str | None = None,
) -> models.HouseInvite:
    """校验邀请码：存在/未撤销/未过期/未用完。

    v1.13.12 第 1 项：
    - 失败一律 `400 邀请码无效或已失效`（不泄露是哪一步失败）；
    - 限速键 = IP + 账号双维；锁定期内**命中正确码仍放行**（防锁死合法加入）；
    - 仅失败路径计次；成功加入不清零失败计数（v1.14.0 S5：保留 IP 防爆破计数）。
    """
    keys = _invite_keys(request, user=user, username=username)
    code = (raw_code or "").strip().upper()
    invite = None
    if code:
        invite = (
            db.query(models.HouseInvite).filter(models.HouseInvite.code == code).first()
        )
    if (
        invite is not None
        and not invite.revoked
        and invite.expires_at >= _now()
        and invite.used_count < invite.max_uses
    ):
        # 命中正确码直接放行（锁定期同样放行，防 DoS 合法加入）；
        # v1.14.0 S5：成功不清零失败计数，占码失败继续计次，保留 IP 防爆破计数
        return invite
    if _locked(keys):
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS, detail=INVITE_LOCK_DETAIL
        )
    record_invite_failure(request, user=user, username=username)
    raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=INVITE_FAIL_DETAIL)


def claim_invite(db: Session, invite: models.HouseInvite) -> bool:
    """原子占码：并发下同一 max_uses=1 的码只能成功一次。"""
    stmt = (
        update(models.HouseInvite)
        .where(
            models.HouseInvite.id == invite.id,
            models.HouseInvite.used_count < models.HouseInvite.max_uses,
            models.HouseInvite.revoked.is_(False),
            models.HouseInvite.expires_at >= _now(),
        )
        .values(used_count=models.HouseInvite.used_count + 1)
    )
    return db.execute(stmt).rowcount == 1


def generate_code(db: Session) -> str:
    """生成 INVITE_CODE_LEN 位邀请码：排除有效存量码与冷却期内（刚过期/撤销）的码。"""
    cooling_cutoff = _now() - timedelta(hours=INVITE_REUSE_COOLDOWN_HOURS)
    rows = (
        db.query(models.HouseInvite.code)
        .filter(models.HouseInvite.expires_at > cooling_cutoff)
        .all()
    )
    taken = {r[0] for r in rows}
    for _ in range(_GEN_RETRIES):
        code = "".join(secrets.choice(CODE_ALPHABET) for _ in range(INVITE_CODE_LEN))
        if code not in taken:
            return code
    raise HTTPException(
        status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail="邀请码生成失败，请重试"
    )
