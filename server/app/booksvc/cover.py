"""Cover download and safe local storage.

A cover is saved only when both Content-Type and magic bytes look like an image;
Douban returns HTML with 404/418 and that must never be stored as .jpg.
"""

from __future__ import annotations

import asyncio
import re
import uuid
from pathlib import Path

import httpx

_NAME_RE = re.compile(r"^[0-9a-f-]{36}\.jpg$")
_MAGIC = (b"\xff\xd8\xff", b"\x89PNG", b"RIFF")
_DEFAULT_REFERER = "https://m.douban.com/"
_DEFAULT_UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"


class LocalCoverStore:
    def __init__(self, covers_dir: Path):
        self.covers_dir = Path(covers_dir)

    def ensure_dir(self) -> None:
        self.covers_dir.mkdir(parents=True, exist_ok=True)

    async def save_from_url(
        self,
        client: httpx.AsyncClient,
        url: str,
        timeout: float,
        referer: str = _DEFAULT_REFERER,
    ) -> str | None:
        if not url:
            return None
        try:
            resp = await client.get(
                url,
                headers={"Referer": referer or _DEFAULT_REFERER, "User-Agent": _DEFAULT_UA},
                timeout=timeout,
            )
        except Exception:
            return None
        if resp.status_code != 200:
            return None
        content_type = resp.headers.get("content-type", "").lower()
        data = resp.content
        if not content_type.startswith("image/") or not any(data.startswith(m) for m in _MAGIC):
            return None
        name = f"{uuid.uuid4()}.jpg"
        path = self.covers_dir / name
        await asyncio.to_thread(path.write_bytes, data)
        return f"/covers/{name}"

    def resolve(self, name: str) -> Path:
        if not _NAME_RE.fullmatch(name or ""):
            raise ValueError("invalid cover name")
        base = self.covers_dir.resolve()
        target = (base / name).resolve()
        if target.parent != base:
            raise ValueError("invalid cover path")
        return target
