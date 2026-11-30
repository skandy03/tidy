"""Per-request source configuration supplied by the App.

The App sends one header, ``X-Book-Config``, containing a compact JSON object:

    {
      "enabled": {"douban": true, "showapi": false, "isbnwork": true,
                  "juhe": true, "google": false, "openlibrary": true},
      "keys": {"showapi_appid": "", "showapi_secret": "", "isbnwork_key": "",
               "juhe_key": "", "google_key": ""},
      "limit": 300
    }

``limit`` (optional) is the per-request daily lookup quota; clamped to
1..100000, missing/invalid means "use the server env BOOKSVC_DAILY_LIMIT".

When the header is absent or malformed we fall back to the server environment
settings, so existing clients and NAS deployments keep working unchanged.
This module never reads os.environ itself -- env values are passed in from
``config.load_settings()`` by the caller.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from typing import Any, Mapping

HEADER = "X-Book-Config"

SOURCE_NAMES = ("douban", "showapi", "isbnwork", "juhe", "google", "openlibrary")

DAILY_LIMIT_MIN = 1
DAILY_LIMIT_MAX = 100000


def _clamp_limit(value: Any) -> int | None:
    """Clamp an incoming per-request daily limit; None when absent/invalid."""
    if isinstance(value, bool):
        return None
    if isinstance(value, str):
        try:
            value = int(value.strip())
        except (ValueError, AttributeError):
            return None
    if isinstance(value, int):
        return max(DAILY_LIMIT_MIN, min(value, DAILY_LIMIT_MAX))
    return None


@dataclass(frozen=True)
class SourceConfig:
    enabled: dict[str, bool]
    showapi_appid: str
    showapi_secret: str
    isbnwork_key: str
    juhe_key: str
    google_key: str
    daily_limit: int | None = None  # App 下发的每日配额；None=沿用服务端 env


def _enabled_from_env(settings: Any) -> dict[str, bool]:
    """Douban and OpenLibrary are keyless; paid sources need their keys."""
    return {
        "douban": True,
        "showapi": bool(settings.showapi_appid and settings.showapi_secret),
        "isbnwork": bool(settings.isbnwork_key),
        "juhe": bool(settings.juhe_key),
        "google": bool(settings.google_key),
        "openlibrary": True,
    }


def _from_env(settings: Any) -> SourceConfig:
    return SourceConfig(
        enabled=_enabled_from_env(settings),
        showapi_appid=settings.showapi_appid,
        showapi_secret=settings.showapi_secret,
        isbnwork_key=settings.isbnwork_key,
        juhe_key=settings.juhe_key,
        google_key=settings.google_key,
    )


def parse_source_config(headers: Mapping[str, str], settings: Any) -> SourceConfig:
    raw = headers.get(HEADER, "") or headers.get(HEADER.lower(), "")
    base = _from_env(settings)
    if not raw:
        return base
    try:
        obj = json.loads(raw)
    except (ValueError, TypeError):
        return base
    if not isinstance(obj, dict):
        return base

    enabled = dict(base.enabled)
    incoming_enabled = obj.get("enabled")
    if isinstance(incoming_enabled, dict):
        for name in SOURCE_NAMES:
            if name in incoming_enabled:
                value = incoming_enabled[name]
                if isinstance(value, bool):
                    enabled[name] = value
                elif isinstance(value, (int, str)):
                    enabled[name] = str(value).strip().lower() in ("1", "true", "yes", "on")

    keys = obj.get("keys")
    if not isinstance(keys, dict):
        keys = {}

    def key_of(name: str, fallback: str) -> str:
        value = keys.get(name, None)
        if value is None:
            return fallback
        # Empty means "not set on the App" -> keep the server env value, so a
        # fresh App with blank keys still uses keys configured in NAS compose.
        text = str(value).strip()
        return text if text else fallback

    return SourceConfig(
        enabled=enabled,
        showapi_appid=key_of("showapi_appid", base.showapi_appid),
        showapi_secret=key_of("showapi_secret", base.showapi_secret),
        isbnwork_key=key_of("isbnwork_key", base.isbnwork_key),
        juhe_key=key_of("juhe_key", base.juhe_key),
        google_key=key_of("google_key", base.google_key),
        daily_limit=_clamp_limit(obj.get("limit")),
    )
