"""ISBN normalisation and ISBN-13 validation (mod-10)."""

from __future__ import annotations

import re

_CLEAN_RE = re.compile(r"[^0-9Xx]")
_ISBN13_RE = re.compile(r"^97[89][0-9]{10}$")


def check_digit_13(body12: str) -> str:
    total = sum(int(ch) * (1 if i % 2 == 0 else 3) for i, ch in enumerate(body12))
    return str((10 - total % 10) % 10)


def normalize_isbn(raw: str) -> str:
    """Strip spaces/hyphens, uppercase, and convert a valid ISBN-10 to ISBN-13."""
    code = _CLEAN_RE.sub("", (raw or "").strip()).upper()
    if len(code) == 10 and code[:9].isdigit() and (code[9].isdigit() or code[9] == "X"):
        body = "978" + code[:9]
        return body + check_digit_13(body)
    return code


def is_valid_isbn13(code: str) -> bool:
    if not _ISBN13_RE.fullmatch(code or ""):
        return False
    return code[12] == check_digit_13(code[:12])
