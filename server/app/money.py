"""v1.15.0 M4：金额换算——对外「元」浮点 <-> 库内整数「分」。

库内 items.price 一律存整数分（防浮点误差，§10.1-1），
对外 API / 导出 / 导入仍以「元」浮点表示，只在边界显式换算。
"""
from __future__ import annotations


def to_cents(yuan) -> int | None:
    """元（float/int/str/None）-> 分（int）；None 原样返回。"""
    if yuan is None:
        return None
    return int(round(float(yuan) * 100))


def to_yuan(cents) -> float | None:
    """分（int/None）-> 元（float，两位小数）；None 原样返回。"""
    if cents is None:
        return None
    return round(int(cents) / 100, 2)
