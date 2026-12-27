# -*- coding: utf-8 -*-
"""幂等键工具（v1.13.11 第 2/3 项：M-2 剩余 / T303）。

存储形态按计划 §五.2 定稿方案 a：新表 `idempotency_keys`，由 `create_all` 首启自动补建，
旧库零迁移。语义：

- `Idempotency-Key` 为**可选** header：不传时行为与旧版完全一致（老客户端零影响）；
- 同一 `(user_id, endpoint, key)` 第二次到达 → 直接回放首次响应（含状态码），
  不重复执行写操作（数量不再 +2、借单不再建两条、归还不再二次扣库存）；
- `endpoint` 含资源维度（如 `items.quantity:<item_id>`），同一 key 用在不同资源上
  视为不同幂等域，不会串响应；
- 写入方须在同一事务里提交业务写与 `save`（调用方负责 commit），配合 `get_db_write`
  的 `BEGIN IMMEDIATE` 串行化，「查重 → 写 → 存快照」不会与并发重放交错。
"""
from __future__ import annotations

import json
import re
from datetime import timedelta

from fastapi import HTTPException, status
from fastapi.responses import JSONResponse
from sqlalchemy.orm import Session

from . import models
from .timeutil import utc_now_naive

KEY_MAX_LEN = 64
TTL_DAYS = 7
# 可见 ASCII（0x21~0x7E）：去空白后 1~64 字符
_KEY_RE = re.compile(r"^[\x21-\x7e]{1,64}$")


def normalize_key(raw: str | None) -> str | None:
    """校验并归一化 `Idempotency-Key`：None/空串 → None（不启用幂等）。

    非法格式（超长/含空白或非可见 ASCII）→ 400。客户端若只做「去掉首尾空白」的
    宽松处理，这里先 strip 再判，避免因换行/尾随空格误报。
    """
    if raw is None:
        return None
    key = raw.strip()
    if not key:
        return None
    if not _KEY_RE.match(key):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="幂等键非法（需 1~64 位可见 ASCII 字符）",
        )
    return key


def replay(db: Session, user_id: str, endpoint: str, key: str) -> JSONResponse | None:
    """命中已存快照 → 回放首次响应（状态码 + 响应体）；未命中返回 None。"""
    row = (
        db.query(models.IdempotencyKey)
        .filter(
            models.IdempotencyKey.user_id == user_id,
            models.IdempotencyKey.endpoint == endpoint,
            models.IdempotencyKey.key == key,
        )
        .first()
    )
    if row is None:
        return None
    snap = json.loads(row.response_snapshot)
    return JSONResponse(content=snap["body"], status_code=int(snap.get("status", 200)))


def save(
    db: Session,
    user_id: str,
    endpoint: str,
    key: str,
    status_code: int,
    body: dict,
) -> None:
    """登记首次响应快照（调用方随业务写一起 commit）；顺手清理过期行（TTL）。"""
    purge_expired(db)
    db.add(
        models.IdempotencyKey(
            user_id=user_id,
            endpoint=endpoint,
            key=key,
            response_snapshot=json.dumps(
                {"status": int(status_code), "body": body}, ensure_ascii=False
            ),
        )
    )


def purge_expired(db: Session, days: int = TTL_DAYS) -> int:
    """删除超过 TTL 的快照行（默认 7 天，足够覆盖客户端重试窗口）。"""
    cutoff = utc_now_naive() - timedelta(days=days)
    return (
        db.query(models.IdempotencyKey)
        .filter(models.IdempotencyKey.created_at < cutoff)
        .delete(synchronize_session=False)
    )
