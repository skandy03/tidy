"""Pure source adapters.

Every function receives its keys and timeout explicitly and never reads global
config. Each returns (record | None, definite_miss: bool) so the caller can write
a negative cache only when a source really said "no such book" (404 / code 0
with empty data), never on timeout, 429 or 5xx.
"""

from __future__ import annotations

import hashlib
import html as html_mod
import re
from typing import Any

import httpx

MOBILE_UA = (
    "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 "
    "(KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
)
OL_UA = "TidyBookSvc/0.1 (mailto:tidy@localhost)"
DOUBAN_BOOK_HEADERS = {"Referer": "https://m.douban.com/book/", "User-Agent": MOBILE_UA}
DOUBAN_COVER_REFERER = "https://m.douban.com/"


def timeout_for(seconds: float) -> httpx.Timeout:
    return httpx.Timeout(connect=2.0, read=max(0.1, seconds), write=2.0, pool=1.0)


def _text(value: Any) -> str:
    """Douban returns List[str] for author/press/pubdate/pages/price."""
    if value is None:
        return ""
    if isinstance(value, (list, tuple)):
        return str(value[0]).strip() if value else ""
    return str(value).strip()


_TAG_RE = re.compile(r"<[^>]+>")
_WS_RE = re.compile(r"[ \t\r\f\v]+")


def _intro(value: Any) -> str:
    """Plain-text book description: decode HTML entities, drop tags, collapse spaces.

    Douban/Google/Juhe descriptions contain entities such as `&nbsp;` and inline
    HTML (`<br>`, `<p>`). Sending them verbatim makes the app show literal
    `&nbsp;` in the item remark. Newlines are kept as paragraph breaks.
    """
    text = _text(value)
    if not text:
        return ""
    text = html_mod.unescape(text)
    text = _TAG_RE.sub(" ", text)
    text = text.replace("\u00a0", " ").replace("\u3000", " ")
    lines = [_WS_RE.sub(" ", line).strip() for line in text.splitlines()]
    return "\n".join(line for line in lines if line)


def _authors(value: Any) -> list[str]:
    if isinstance(value, (list, tuple)):
        return [str(v).strip() for v in value if str(v).strip()]
    text = _text(value)
    return [text] if text else []


def _price(value: Any) -> str:
    import re

    text = _text(value)
    match = re.search(r"[\d.]+", text)
    return match.group(0) if match else ""


def _subcategory(
    candidates: Any, title: str = "", authors: list[str] | None = None
) -> str:
    """Pick the first usable category hint from a source's tags/subjects.

    Accepts a list of plain strings (Google BISAC, openlibrary /isbn fallback)
    or dicts with a ``name``/``title`` key (douban tags, openlibrary subjects).
    Rules: strip whitespace, take the last "/" segment ("Fiction / Thriller"
    -> "Thriller"), keep <=12 chars, skip anything equal to the title or an
    author name. Returns "" when nothing usable.
    """
    if not isinstance(candidates, (list, tuple)):
        return ""
    skip = {title.strip()} if title else set()
    skip.update(a.strip() for a in (authors or []))
    for item in candidates:
        if isinstance(item, dict):
            raw = item.get("name") or item.get("title") or ""
        else:
            raw = str(item or "")
        text = raw.strip().split("/")[-1].strip()
        if text and len(text) <= 12 and text not in skip:
            return text
    return ""


def _record(
    *,
    title: str = "",
    authors: list[str] | None = None,
    publisher: str = "",
    publish_date: str = "",
    pages: str = "",
    price: str = "",
    intro: str = "",
    cover_url: str = "",
    subcategory: str = "",
    source: str,
) -> dict[str, Any] | None:
    title = (title or "").strip()
    if not title:
        return None
    return {
        "title": title,
        "authors": authors or [],
        "publisher": publisher,
        "publish_date": publish_date,
        "pages": pages,
        "price": price,
        "intro": intro,
        "cover_url": cover_url,
        "subcategory": subcategory,
        "cover_referer": DOUBAN_COVER_REFERER if source == "douban" else "",
        "sources": [source],
    }


def _merge_into(target: dict[str, Any], incoming: dict[str, Any]) -> None:
    for key, value in incoming.items():
        if value in (None, "", [], {}):
            continue
        if key in ("sources", "authors"):
            current = target.get(key) or []
            for item in value:
                if item and item not in current:
                    current.append(item)
            target[key] = current
        elif not target.get(key):
            target[key] = value


# --------------------------------------------------------------------------
# 1. Douban rexxar - primary source
# --------------------------------------------------------------------------


def _parse_douban(body: Any) -> dict[str, Any] | None:
    if not isinstance(body, dict) or body.get("code") not in (None, 0, "0"):
        return None
    cover = body.get("cover_url") or body.get("image") or ""
    if isinstance(cover, dict):
        cover = cover.get("large") or cover.get("normal") or ""
    return _record(
        title=_text(body.get("title")),
        authors=_authors(body.get("author")),
        publisher=_text(body.get("press") or body.get("publisher")),
        publish_date=_text(body.get("pubdate") or body.get("publish_date")),
        pages=_text(body.get("pages")),
        price=_price(body.get("price")),
        intro=_intro(body.get("intro") or body.get("summary")),
        cover_url=str(cover or ""),
        subcategory=_subcategory(
            body.get("tags"), _text(body.get("title")), _authors(body.get("author"))
        ),
        source="douban",
    )


async def lookup_douban(
    client: httpx.AsyncClient, isbn: str, seconds: float
) -> tuple[dict[str, Any] | None, bool]:
    try:
        resp = await client.get(
            f"https://m.douban.com/rexxar/api/v2/book/isbn/{isbn}",
            headers=DOUBAN_BOOK_HEADERS,
            timeout=timeout_for(seconds),
        )
    except Exception:
        return None, False
    if resp.status_code == 404:
        return None, True
    if resp.status_code != 200:
        return None, False
    try:
        return _parse_douban(resp.json()), False
    except Exception:
        return None, False


async def fetch_douban_subject(
    client: httpx.AsyncClient, subject_id: str, seconds: float
) -> tuple[dict[str, Any] | None, bool]:
    if not subject_id or not subject_id.isdigit():
        return None, True
    try:
        resp = await client.get(
            f"https://m.douban.com/rexxar/api/v2/book/{subject_id}",
            headers=DOUBAN_BOOK_HEADERS,
            timeout=timeout_for(seconds),
        )
    except Exception:
        return None, False
    if resp.status_code == 404:
        return None, True
    if resp.status_code != 200:
        return None, False
    try:
        return _parse_douban(resp.json()), False
    except Exception:
        return None, False


async def search_douban(
    client: httpx.AsyncClient, query: str, limit: int, seconds: float
) -> list[dict[str, str]]:
    try:
        resp = await client.get(
            "https://m.douban.com/rexxar/api/v2/search",
            params={"q": query, "type": "book"},
            headers=DOUBAN_BOOK_HEADERS,
            timeout=timeout_for(seconds),
        )
    except Exception:
        return []
    if resp.status_code != 200:
        return []
    try:
        items = (resp.json().get("subjects") or {}).get("items") or []
    except Exception:
        return []
    out: list[dict[str, str]] = []
    for item in items:
        # type=book still mixes in films/TV shows; target_type is authoritative.
        if item.get("target_type") != "book":
            continue
        target = item.get("target") or {}
        subject_id = str(target.get("id") or "")
        if not subject_id:
            continue
        out.append(
            {
                "subject_id": subject_id,
                "title": str(target.get("title") or ""),
                "subtitle": str(target.get("card_subtitle") or ""),
                "cover_url": str(target.get("cover_url") or ""),
            }
        )
        if len(out) >= limit:
            break
    return out


# --------------------------------------------------------------------------
# 2. ShowAPI 1626-1
# --------------------------------------------------------------------------


async def lookup_showapi(
    client: httpx.AsyncClient,
    isbn: str,
    appid: str,
    secret: str,
    seconds: float,
) -> tuple[dict[str, Any] | None, bool]:
    if not appid or not secret:
        return None, False
    sign = hashlib.md5(f"{appid}{secret}{isbn}".encode("utf-8")).hexdigest()
    try:
        resp = await client.get(
            "https://route.showapi.com/1626-1",
            params={"showapi_appid": appid, "showapi_sign": sign, "isbn": isbn},
            timeout=timeout_for(seconds),
        )
    except Exception:
        return None, False
    if resp.status_code != 200:
        return None, False
    try:
        body = resp.json()
    except Exception:
        return None, False
    if body.get("showapi_res_code") != 0:
        return None, False
    root = body.get("showapi_res_body") or {}
    for key in ("book", "bookInfo", "data", "bookDetail"):
        if isinstance(root.get(key), dict):
            root = root[key]
            break
    if not isinstance(root, dict):
        return None, False
    cover = root.get("cover") or root.get("image") or root.get("pic") or root.get("pictures") or ""
    if isinstance(cover, list):
        cover = cover[0] if cover else ""
    record = _record(
        title=_text(root.get("title") or root.get("bookName")),
        authors=_authors(root.get("author") or root.get("authors")),
        publisher=_text(root.get("press") or root.get("publisher")),
        publish_date=_text(root.get("pubdate") or root.get("pressDate") or root.get("pubDate")),
        pages=_text(root.get("pages") or root.get("page")),
        price=_price(root.get("price")),
        intro=_intro(root.get("intro") or root.get("summary") or root.get("bookDesc")),
        cover_url=str(cover or ""),
        source="showapi",
    )
    return record, record is None


# --------------------------------------------------------------------------
# 3. isbn.work
# --------------------------------------------------------------------------


async def lookup_isbnwork(
    client: httpx.AsyncClient, isbn: str, key: str, seconds: float
) -> tuple[dict[str, Any] | None, bool]:
    if not key:
        return None, False
    try:
        resp = await client.get(
            "https://data.isbn.work/openApi/getInfoByIsbn",
            params={"isbn": isbn, "appKey": key},
            timeout=timeout_for(seconds),
        )
    except Exception:
        return None, False
    if resp.status_code != 200:
        return None, False
    try:
        body = resp.json()
    except Exception:
        return None, False
    if body.get("code") != 0:
        return None, False
    data = body.get("data") or {}
    if not isinstance(data, dict):
        return None, False
    pictures = data.get("pictures")
    cover = pictures[0] if isinstance(pictures, list) and pictures else ""
    raw_price = data.get("price")
    price = f"{int(raw_price) / 100:.2f}" if isinstance(raw_price, int) else _price(raw_price)
    record = _record(
        title=_text(data.get("bookName") or data.get("title")),
        authors=_authors(data.get("author")),
        publisher=_text(data.get("press")),
        publish_date=_text(data.get("pressDate")),
        pages=_text(data.get("page") or data.get("pages")),
        price=price,
        intro=_intro(data.get("bookDesc") or data.get("intro")),
        cover_url=str(cover or ""),
        source="isbnwork",
    )
    return record, record is None


# --------------------------------------------------------------------------
# 4. Juhe 726
# --------------------------------------------------------------------------


async def lookup_juhe(
    client: httpx.AsyncClient, isbn: str, key: str, seconds: float
) -> tuple[dict[str, Any] | None, bool]:
    if not key:
        return None, False
    try:
        resp = await client.get(
            "https://apis.juhe.cn/isbn/query",
            params={"key": key, "isbn": isbn},
            timeout=timeout_for(seconds),
        )
    except Exception:
        return None, False
    if resp.status_code != 200:
        return None, False
    try:
        body = resp.json()
    except Exception:
        return None, False
    # resultcode is a legacy string; only error_code is authoritative.
    code = body.get("error_code")
    if code == 272602:  # no such book
        return None, True
    if code in (272604, 10012):  # quota exhausted -> this step has no result
        return None, False
    if code != 0:
        return None, False
    data = ((body.get("result") or {}).get("data")) or {}
    if not isinstance(data, dict):
        return None, False
    record = _record(
        title=_text(data.get("title")),
        authors=_authors(data.get("author")),
        publisher=_text(data.get("publisher")),
        publish_date=_text(data.get("pubDate")),
        pages=_text(data.get("page")),
        price=_price(data.get("price")),
        intro=_intro(data.get("gist") or data.get("bookCatalog")),
        cover_url=str(data.get("img") or data.get("smallImg") or ""),
        source="juhe",
    )
    return record, record is None


# --------------------------------------------------------------------------
# 5. Google Books (a key is mandatory: keyless requests always return 429)
# --------------------------------------------------------------------------


async def lookup_google(
    client: httpx.AsyncClient, isbn: str, key: str, seconds: float
) -> tuple[dict[str, Any] | None, bool]:
    if not key:
        return None, False
    try:
        resp = await client.get(
            "https://www.googleapis.com/books/v1/volumes",
            params={"q": f"isbn:{isbn}", "key": key},
            timeout=timeout_for(seconds),
        )
    except Exception:
        return None, False
    if resp.status_code != 200:
        return None, False
    try:
        items = resp.json().get("items") or []
    except Exception:
        return None, False
    if not items:
        return None, True
    info = (items[0].get("volumeInfo") or {})
    links = info.get("imageLinks") or {}
    cover = links.get("large") or links.get("medium") or links.get("thumbnail") or ""
    cover = str(cover).replace("http://", "https://")
    page_count = info.get("pageCount")
    record = _record(
        title=_text(info.get("title")),
        authors=_authors(info.get("authors")),
        publisher=_text(info.get("publisher")),
        publish_date=_text(info.get("publishedDate")),
        pages=str(page_count) if page_count else "",
        price="",
        intro=_intro(info.get("description")),
        cover_url=cover,
        subcategory=_subcategory(
            info.get("categories"), _text(info.get("title")), _authors(info.get("authors"))
        ),
        source="google",
    )
    return record, record is None


# --------------------------------------------------------------------------
# 6. Open Library - jscmd=data first, /isbn/{isbn}.json as fallback
# --------------------------------------------------------------------------


async def lookup_openlibrary(
    client: httpx.AsyncClient, isbn: str, seconds: float
) -> tuple[dict[str, Any] | None, bool]:
    headers = {"User-Agent": OL_UA}
    entry: dict[str, Any] = {}
    try:
        resp = await client.get(
            "https://openlibrary.org/api/books",
            params={"bibkeys": f"ISBN:{isbn}", "jscmd": "data", "format": "json"},
            headers=headers,
            timeout=timeout_for(seconds),
        )
        if resp.status_code == 429 or resp.status_code >= 500:
            # v1.14.0 S3：上游限流/故障不是「查无此书」，不得写进 24h 负缓存
            return None, False
        if resp.status_code == 200:
            entry = (resp.json() or {}).get(f"ISBN:{isbn}") or {}
    except Exception:
        entry = {}

    if not entry:
        try:
            resp = await client.get(
                f"https://openlibrary.org/isbn/{isbn}.json",
                headers=headers,
                timeout=timeout_for(seconds),
            )
            if resp.status_code == 429 or resp.status_code >= 500:
                # v1.14.0 S3：回退接口限流/故障时提前返回 definite=False
                return None, False
            if resp.status_code == 200:
                raw = resp.json() or {}
                authors = []
                for ref in (raw.get("authors") or [])[:2]:
                    key = ref.get("key") if isinstance(ref, dict) else ""
                    # v1.14.0 S3：只允许 /authors/OL<数字+大写字母>，防路径穿越/任意主机拼接
                    if not isinstance(key, str) or not re.fullmatch(r"/authors/OL[0-9A-Z]+", key):
                        continue
                    try:
                        author_resp = await client.get(
                            f"https://openlibrary.org{key}.json",
                            headers=headers,
                            timeout=timeout_for(seconds / 2),
                        )
                        if author_resp.status_code == 200:
                            authors.append(str(author_resp.json().get("name") or ""))
                    except Exception:
                        pass
                publishers = raw.get("publishers") or []
                entry = {
                    "title": raw.get("title") or "",
                    "authors": [{"name": name} for name in authors if name],
                    "publishers": [{"name": str(p)} for p in publishers],
                    "publish_date": raw.get("publish_date") or "",
                    "number_of_pages": raw.get("number_of_pages") or "",
                    "subjects": raw.get("subjects") or [],
                }
        except Exception:
            return None, False
    elif not isinstance(entry, dict):
        return None, False

    authors = [
        str(a.get("name") or "") for a in (entry.get("authors") or []) if isinstance(a, dict)
    ]
    publishers = [
        str(p.get("name") or "") for p in (entry.get("publishers") or []) if isinstance(p, dict)
    ]
    cover_obj = entry.get("cover") or {}
    cover = (
        cover_obj.get("large")
        or cover_obj.get("medium")
        or cover_obj.get("small")
        or f"https://covers.openlibrary.org/b/isbn/{isbn}-L.jpg"
    )
    record = _record(
        title=_text(entry.get("title")),
        authors=[a for a in authors if a],
        publisher=publishers[0] if publishers else "",
        publish_date=_text(entry.get("publish_date")),
        pages=_text(entry.get("number_of_pages") or entry.get("pages")),
        intro=_intro(entry.get("notes") or entry.get("description")),
        cover_url=str(cover),
        subcategory=_subcategory(
            entry.get("subjects"), _text(entry.get("title")), [a for a in authors if a]
        ),
        source="openlibrary",
    )
    return record, record is None
