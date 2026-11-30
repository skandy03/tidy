"""The only place that reads environment variables.

Keep every parameter explicit: source functions and the store take values from
here as arguments, never read os.environ themselves. On merge day this module
can be replaced by the main service's config without touching business code.
"""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

PREFIX = "BOOKSVC_"


def _get(name: str, default: str = "") -> str:
    return os.environ.get(PREFIX + name, default)


def _get_int(name: str, default: int) -> int:
    try:
        return int(_get(name, str(default)))
    except (TypeError, ValueError):
        return default


@dataclass(frozen=True)
class Settings:
    data_dir: Path
    offline: bool
    daily_limit: int
    showapi_appid: str
    showapi_secret: str
    isbnwork_key: str
    juhe_key: str
    google_key: str

    @property
    def db_path(self) -> Path:
        return self.data_dir / "booksvc.db"

    @property
    def covers_dir(self) -> Path:
        return self.data_dir / "covers"


def _default_data_dir() -> str:
    # 并入主服务后默认落在 TIDY_DATA_DIR（容器内 /app/data，即持久卷）下；
    # 独立部署仍可用 BOOKSVC_DATA_DIR 覆盖。
    tidy_dir = os.environ.get("TIDY_DATA_DIR", "").strip()
    return os.path.join(tidy_dir, "booksvc") if tidy_dir else "./data"


def load_settings() -> Settings:
    return Settings(
        data_dir=Path(_get("DATA_DIR", _default_data_dir())).expanduser(),
        offline=_get("OFFLINE", "0").strip().lower() in ("1", "true", "yes", "on"),
        daily_limit=_get_int("DAILY_LIMIT", 300),
        showapi_appid=_get("SHOWAPI_APPID").strip(),
        showapi_secret=_get("SHOWAPI_SECRET").strip(),
        isbnwork_key=_get("ISBNWORK_KEY").strip(),
        juhe_key=_get("JUHE_KEY").strip(),
        google_key=_get("GOOGLE_KEY").strip(),
    )
