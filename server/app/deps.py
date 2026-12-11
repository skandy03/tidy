"""公共依赖：数据库会话、当前用户（含 token_version 撤销）、成员资格裁决。

v6 家庭共享：
- get_current_user 校验 JWT payload 的 tv 与库中 token_version 一致，
  改角色/移除成员时 token_version+1 → 旧 token 全端点立即 401（决策 4-A）
- get_house_member：house-scoped 路由统一裁决闸——非成员 404（不透露存在性），
  角色不够 403（服务端唯一裁决者，客户端隐藏入口只是体验层）
"""
from fastapi import Depends, HTTPException, status
from fastapi.security import OAuth2PasswordBearer
from sqlalchemy.orm import Session

from . import auth, models
from .database import SessionLocal

# tokenUrl 仅为 OpenAPI 文档展示用
oauth2_scheme = OAuth2PasswordBearer(tokenUrl="/api/auth/login", auto_error=False)

ROLE_ORDER = {"viewer": 0, "editor": 1, "owner": 2}


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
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
    if int(payload.get("tv", 0) or 0) != user.token_version:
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
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="家庭不存在")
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
    用户在任意家庭持有 min_role 即放行——viewer 全家只读。"""
    rows = (
        db.query(models.HouseMembership.role)
        .filter(models.HouseMembership.user_id == user_id)
        .all()
    )
    return any(ROLE_ORDER.get(r[0], -1) >= ROLE_ORDER[min_role] for r in rows)
