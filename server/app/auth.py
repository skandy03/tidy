"""认证：bcrypt 密码 + JWT（30 天）。

SECRET_KEY 来源优先级：环境变量 > /data/.secret_key（docker-entrypoint.sh 生成）> 本地 dev 随机（重启掉线，仅开发用）。
"""
import os
import uuid
from datetime import datetime, timedelta, timezone

import bcrypt
import jwt

_SECRET_KEY = os.environ.get("SECRET_KEY")
TOKEN_EXPIRE_DAYS = 30
ALGORITHM = "HS256"


def get_secret_key() -> str:
    global _SECRET_KEY
    if _SECRET_KEY:
        return _SECRET_KEY
    # 兜底：entrypoint 没跑（本地裸跑 uvicorn）时读数据目录下的 .secret_key
    from .database import DATA_DIR
    key_file = os.path.join(DATA_DIR, ".secret_key")
    if os.path.exists(key_file):
        # v1.14.0 S10：禁空密钥（空文件会导致 HS256 以空串签名，fail-closed）
        with open(key_file, encoding="utf-8") as f:
            stored = f.read().strip()
        if not stored:
            raise RuntimeError(f"SECRET_KEY 文件为空，拒绝启动：{key_file}")
        _SECRET_KEY = stored
    else:
        _SECRET_KEY = uuid.uuid4().hex + uuid.uuid4().hex
        try:
            # v1.14.0 S10：以 0o600 创建，防同机其他用户读取 JWT 签名密钥
            fd = os.open(key_file, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write(_SECRET_KEY)
        except OSError:
            pass  # 只读盘等极端场景：用进程内随机 key（重启掉线）
    return _SECRET_KEY


BCRYPT_MAX_PASSWORD_BYTES = 72  # v1.14.0 S10：bcrypt 硬上限，超限不得 500


def hash_password(password: str) -> str:
    raw = password.encode("utf-8")
    if len(raw) > BCRYPT_MAX_PASSWORD_BYTES:
        raise ValueError(f"密码超过 bcrypt {BCRYPT_MAX_PASSWORD_BYTES} 字节上限")
    return bcrypt.hashpw(raw, bcrypt.gensalt()).decode("utf-8")


def verify_password(password: str, hashed: str) -> bool:
    raw = password.encode("utf-8")
    if len(raw) > BCRYPT_MAX_PASSWORD_BYTES:
        return False
    try:
        return bcrypt.checkpw(raw, hashed.encode("utf-8"))
    except ValueError:
        return False


def create_access_token(user_id: str, token_version: int = 0) -> str:
    """签发 JWT：payload 带 tv（token_version），供 get_current_user 校验撤销（决策 4-A）。"""
    expire = datetime.now(timezone.utc) + timedelta(days=TOKEN_EXPIRE_DAYS)
    payload = {"sub": user_id, "tv": token_version, "exp": expire}
    return jwt.encode(payload, get_secret_key(), algorithm=ALGORITHM)


def decode_token(token: str) -> dict | None:
    try:
        return jwt.decode(token, get_secret_key(), algorithms=[ALGORITHM])
    except jwt.PyJWTError:
        return None
