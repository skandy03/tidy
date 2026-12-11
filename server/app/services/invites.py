"""邀请码服务（v6）：生成查重 / 校验限速 / 原子占码。

- 字符集与 spaces/items 短码同族（决策 1：同字符集、不同命名空间与生命周期）
- code 全局 unique 索引兜底；查重范围 = 未撤销且未过期的存量码（含已用完）
- 校验失败按 IP 限速（决策 6.2，单 worker 有效）
"""
import secrets
from datetime import datetime, timedelta, timezone

from fastapi import HTTPException, Request, status
from sqlalchemy import update
from sqlalchemy.orm import Session

from .. import models
from ..rate_limit import invite_limiter
from ..routers.codes import CODE_ALPHABET, CODE_LEN

_GEN_RETRIES = 10


def _now() -> datetime:
    return datetime.now(timezone.utc).replace(tzinfo=None)


def _client_ip(request: Request) -> str:
    return request.client.host if request.client else "unknown"


def _check_not_locked(request: Request) -> None:
    ip = _client_ip(request)
    if invite_limiter.remaining_lock(ip) > 0:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="尝试次数过多，请 5 分钟后再试",
        )


def validate_invite(db: Session, raw_code: str, request: Request) -> models.HouseInvite:
    """校验邀请码：存在/未撤销/未过期/未用完。失败计一次限速失败并给出中文指路。"""
    ip = _client_ip(request)

    def fail(detail: str) -> HTTPException:
        invite_limiter.record_failure(ip)
        return HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=detail)

    code = raw_code.strip().upper()
    invite = db.query(models.HouseInvite).filter(models.HouseInvite.code == code).first()
    if not invite:
        raise fail("邀请码不存在，请核对后重试")
    if invite.revoked:
        raise fail("邀请码已被屋主撤销，请联系屋主重新生成")
    if invite.expires_at < _now():
        raise fail("邀请码已过期，请联系屋主重新生成")
    if invite.used_count >= invite.max_uses:
        raise fail("邀请码使用次数已用完，请联系屋主重新生成")
    return invite


def claim_invite(db: Session, invite: models.HouseInvite) -> bool:
    """原子占码：并发下同一 max_uses=1 的码只能成功一次。"""
    stmt = (
        update(models.HouseInvite)
        .where(
            models.HouseInvite.id == invite.id,
            models.HouseInvite.used_count < models.HouseInvite.max_uses,
            models.HouseInvite.revoked.is_(False),
        )
        .values(used_count=models.HouseInvite.used_count + 1)
    )
    return db.execute(stmt).rowcount == 1


def clear_failures(request: Request) -> None:
    invite_limiter.clear(_client_ip(request))


def generate_code(db: Session) -> str:
    """生成 4 位邀请码：与未撤销且未过期的存量码查重（含已用完），unique 索引兜底。"""
    active = (
        db.query(models.HouseInvite.code)
        .filter(
            models.HouseInvite.revoked.is_(False),
            models.HouseInvite.expires_at > _now(),
        )
        .all()
    )
    taken = {r[0] for r in active}
    for _ in range(_GEN_RETRIES):
        code = "".join(secrets.choice(CODE_ALPHABET) for _ in range(CODE_LEN))
        if code not in taken:
            return code
    raise HTTPException(
        status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail="邀请码生成失败，请重试"
    )
