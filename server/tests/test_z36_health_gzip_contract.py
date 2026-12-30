# -*- coding: utf-8 -*-
"""v1.13.8 第 6 项：GZip 生效、/api/health 版本契约与 HEAD 支持、TIDY_DOCS_ENABLED 默认关闭。"""
import uuid

from tests.collab_helpers import client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z36-{prefix}-{uuid.uuid4().hex[:8]}"


def test_01_health_version_and_head():
    r = client.get("/api/health")
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["status"] == "ok"
    assert body["version"] == "1.15.0"
    assert body["schema_version"] == 12  # v1.15.0：schema v12
    assert body["min_client_version"] == "1.15.0"  # v1.15.0：M4 price 整数化引导升级（不加 426 硬拒）
    assert client.head("/api/health").status_code == 200


def test_02_gzip_and_docs_disabled():
    assert client.get("/docs").status_code == 404
    h, _ = make_user(_tag("owner"))
    house = new_house(h, _tag("h"))
    space = new_space(h, house, _tag("s"))
    for i in range(60):
        new_item(h, house, space, _tag(f"item{i}") + "x" * 80)
    r = client.get(f"/api/items?house_id={house}", headers={**h, "Accept-Encoding": "gzip"})
    assert r.status_code == 200, r.text
    assert r.headers.get("content-encoding") == "gzip"
