"""认证路由：首用户注册 / 登录 / 当前用户。

- /api/auth/register 仅当 users 表为空时放行（首用户即管理员），之后一律 403
  抢占用 INSERT...SELECT...WHERE NOT EXISTS 单语句完成（SQLite 原子），并发注册只会有一个成功
- /api/auth/login 用 OAuth2 form-data（对齐 shounabao 约定）
"""
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, status
from fastapi.security import OAuth2PasswordRequestForm
from sqlalchemy import func, insert as sa_insert, literal, select
from sqlalchemy.orm import Session

from .. import auth, models, schemas
from ..deps import get_current_user, get_db

router = APIRouter(prefix="/api/auth", tags=["auth"])


@router.post("/register", response_model=schemas.TokenOut, status_code=status.HTTP_201_CREATED)
def register(body: schemas.RegisterIn, db: Session = Depends(get_db)):
    # 快路径（非原子）：已初始化时直接 403，保持「关闭优先于参数校验」的原报错语义
    if db.query(models.User).count() > 0:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="系统已初始化，注册已关闭")
    if len(body.username) < 2 or len(body.username) > 50:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="用户名长度需在 2~50 字符")
    if len(body.password) < 6:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="密码至少 6 位")
    # T1 原子抢占：先查后插在并发下可能双写两个首用户，
    # 用 INSERT...SELECT...WHERE NOT EXISTS 单语句（SQLite 下原子）兜底。
    now = datetime.now(timezone.utc).replace(tzinfo=None)
    stmt = sa_insert(models.User.__table__).from_select(
        ["id", "username", "email", "nickname", "hashed_password", "created_at"],
        select(
            literal(models._uuid()),
            literal(body.username),
            literal(body.email),
            literal(body.nickname or body.username),
            literal(auth.hash_password(body.password)),
            literal(now),
        ).where(
            select(func.count()).select_from(models.User.__table__).scalar_subquery() == 0
        ),
    )
    result = db.execute(stmt)
    if result.rowcount == 0:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="系统已初始化，注册已关闭")
    db.commit()
    user = db.query(models.User).filter(models.User.username == body.username).first()
    return schemas.TokenOut(access_token=auth.create_access_token(user.id))


@router.post("/login", response_model=schemas.TokenOut)
def login(form: OAuth2PasswordRequestForm = Depends(), db: Session = Depends(get_db)):
    user = db.query(models.User).filter(models.User.username == form.username).first()
    if not user or not auth.verify_password(form.password, user.hashed_password):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="用户名或密码错误")
    return schemas.TokenOut(access_token=auth.create_access_token(user.id))


@router.get("/me", response_model=schemas.UserOut)
def me(user: models.User = Depends(get_current_user)):
    return user
