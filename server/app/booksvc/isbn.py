"""ISBN normalisation and ISBN-13 validation (mod-10).

v1.13.11 第 13 项（F2 图书资损）：
- `_CLEAN_RE` 收紧为「仅空白与连字符」。此前 `[^0-9Xx]` 把任意字符都吃掉，
  `"ISBN:978-7-115-54654-8 备注"` 之类的脏串也能被拼成合法 ISBN；
- 补 ISBN-10 的 mod-11 校验位校验：此前只看「9 位数字 + 1 位数字/X」就
  直接按 978 前缀重算 13 位，抄错校验位的 10 位串会被悄悄改写成另一个
  合法 ISBN-13（查错书 / 记错书）。
"""

from __future__ import annotations

import re

_CLEAN_RE = re.compile(r"[\s\-]")
_ISBN13_RE = re.compile(r"^97[89][0-9]{10}$")
_ISBN10_RE = re.compile(r"^[0-9]{9}[0-9X]$")


def check_digit_13(body12: str) -> str:
    total = sum(int(ch) * (1 if i % 2 == 0 else 3) for i, ch in enumerate(body12))
    return str((10 - total % 10) % 10)


def is_valid_isbn10(code: str) -> bool:
    """ISBN-10 校验位（mod-11，加权 10..1，X 记 10）。"""
    if not _ISBN10_RE.fullmatch(code or ""):
        return False
    total = sum((10 - i) * (10 if ch == "X" else int(ch)) for i, ch in enumerate(code))
    return total % 11 == 0


def normalize_isbn(raw: str) -> str:
    """Strip spaces/hyphens, uppercase, and convert a valid ISBN-10 to ISBN-13."""
    code = _CLEAN_RE.sub("", (raw or "").strip()).upper()
    if len(code) == 10 and is_valid_isbn10(code):
        body = "978" + code[:9]
        return body + check_digit_13(body)
    return code


def is_valid_isbn13(code: str) -> bool:
    if not _ISBN13_RE.fullmatch(code or ""):
        return False
    return code[12] == check_digit_13(code[:12])
