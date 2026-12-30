# -*- coding: utf-8 -*-
"""v1.15.1 E-2：Python 依赖 hash lock 与基础镜像 pin digest 契约。"""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LOCK = ROOT / "server/requirements.lock.txt"
DOCKERFILE = ROOT / "Dockerfile"


def test_01_lock_every_package_has_sha256():
    text = LOCK.read_text(encoding="utf-8")
    lines = [l for l in text.splitlines() if l.strip() and not l.startswith("#")]
    pkgs = {}
    cur = None
    for l in lines:
        s = l.strip()
        m = re.match(r"^([A-Za-z0-9][A-Za-z0-9._-]*)==([0-9][A-Za-z0-9._-]*) \\$", s)
        if m:
            cur = m.group(1).lower().replace("_", "-")
            assert cur not in pkgs, f"duplicate {cur}"
            pkgs[cur] = []
            continue
        m2 = re.match(r"^--hash=sha256:([0-9a-f]{64})( \\)?$", s)
        assert m2 and cur, f"bad hash line: {l}"
        pkgs[cur].append(m2.group(1))
    assert len(pkgs) >= 25
    assert all(hashes for hashes in pkgs.values())
    # 多架构（linux/amd64 + linux/arm64）回归守卫：仅 amd64 时总哈希为 35
    assert sum(len(v) for v in pkgs.values()) >= 45
    assert len(pkgs["uvloop"]) >= 2
    for must in ("fastapi", "uvicorn", "sqlalchemy", "bcrypt", "pillow", "httpx", "pyjwt", "uvloop"):
        assert must in pkgs, must
    assert ">=" not in "\n".join(lines)


def test_02_dockerfile_pins_digest_and_require_hashes():
    df = DOCKERFILE.read_text(encoding="utf-8")
    assert re.search(r"^FROM python:3\.12-slim@sha256:[0-9a-f]{64}$", df, re.M)
    assert "pip install --no-cache-dir --require-hashes -r requirements.lock.txt" in df
    assert "COPY server/requirements.lock.txt ." in df
    assert "-r requirements.txt" not in df
