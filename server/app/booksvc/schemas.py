"""Single serialisation outlet. Field names are an API contract shared with the app."""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
from typing import Any

# v1.13.13 第 3 项：上游字段长度闸（防超长文本撑爆缓存 / 响应 / 客户端渲染）。
MAX_TITLE = 200
MAX_AUTHOR = 100
MAX_AUTHORS = 20
MAX_INTRO = 20000
MAX_FIELD = 200
MAX_CANDIDATE_TITLE = 200
MAX_COVER_URL = 500


def _clip(value: Any, limit: int) -> str:
    text = "" if value is None else str(value)
    return text[:limit]


@dataclass
class BookRecord:
    found: bool = True
    isbn: str = ""
    title: str = ""
    authors: list[str] = field(default_factory=list)
    publisher: str = ""
    publish_date: str = ""
    pages: str = ""
    price: str = ""
    intro: str = ""
    # Relative path only, e.g. /covers/<uuid>.jpg. The client joins it with its
    # own bookSvcUrl. Never put an absolute third-party URL here.
    cover: str | None = None
    sources: list[str] = field(default_factory=list)
    cached: bool = False
    # item_form_page.dart matches category names exactly.
    category: str = "书籍"
    # 二级分类提示（豆瓣 tags / Google categories / OpenLibrary subjects 提取），
    # 空串表示该源没有可用分类；App 端 match-or-create。
    subcategory: str = ""
    # Internal only, dropped from the HTTP response.
    fetched_at: int = 0

    def to_dict(self) -> dict[str, Any]:
        data = asdict(self)
        data.pop("fetched_at", None)
        data["title"] = _clip(data.get("title"), MAX_TITLE)
        data["authors"] = [
            _clip(a, MAX_AUTHOR) for a in (data.get("authors") or []) if str(a)
        ][:MAX_AUTHORS]
        for key in ("publisher", "publish_date", "pages", "price", "subcategory"):
            data[key] = _clip(data.get(key), MAX_FIELD)
        data["intro"] = _clip(data.get("intro"), MAX_INTRO)
        return data


@dataclass
class BookCandidate:
    subject_id: str = ""
    title: str = ""
    subtitle: str = ""
    # Absolute third-party URL (Douban) used for thumbnail display only.
    cover_url: str = ""

    def to_dict(self) -> dict[str, Any]:
        data = asdict(self)
        data["title"] = _clip(data.get("title"), MAX_CANDIDATE_TITLE)
        data["subtitle"] = _clip(data.get("subtitle"), MAX_CANDIDATE_TITLE)
        data["cover_url"] = _clip(data.get("cover_url"), MAX_COVER_URL)
        return data


def lookup_miss(isbn: str, reason: str) -> dict[str, Any]:
    return {
        "found": False,
        "isbn": isbn,
        "reason": reason,
        "category": "书籍",
        "subcategory": "",
        "cached": False,
    }
