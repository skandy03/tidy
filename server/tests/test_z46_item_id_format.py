# -*- coding: utf-8 -*-
"""v1.13.10 第 3 项（F1）：物品 id 只接受合法 UUID。

客户端本地 `Uuid().v4()` 会随 `Item.toJson()` 上送 id（不能拒绝带 id），
但任意字符串此前也能当主键（实测 predictable-1 创建成功、可抢注他人 id）。
"""
import uuid

import pytest
from sqlalchemy.exc import IntegrityError

from tests.collab_helpers import client, make_user, new_house, new_space


def _tag(prefix: str) -> str:
    return f"z46-{prefix}-{uuid.uuid4().hex[:8]}"


def _setup(tag: str):
    owner_h, _ = make_user(_tag(tag))
    house = new_house(owner_h, _tag("h"))
    space = new_space(owner_h, house, _tag("s"))
    return owner_h, house, space


def _body(house: str, space: str, name: str, item_id=None) -> dict:
    body = {"house_id": house, "space_id": space, "name": name}
    if item_id is not None:
        body["id"] = item_id
    return body


def test_01_non_uuid_id_rejected():
    owner_h, house, space = _setup("bad")
    for bad in ("predictable-1", "   ", "abc", "../../etc/passwd", "1" * 36):
        r = client.post(
            "/api/items", json=_body(house, space, _tag("n"), bad), headers=owner_h
        )
        assert r.status_code == 400, (bad, r.text)
        assert r.json()["detail"] == "物品 id 非法", (bad, r.json())


def test_02_valid_uuid_and_server_generated_id():
    owner_h, house, space = _setup("ok")
    # 客户端自带合法 UUID：原样落库（离线建物品→联网上送的兼容路径）
    mine = str(uuid.uuid4())
    r = client.post("/api/items", json=_body(house, space, _tag("n"), mine), headers=owner_h)
    assert r.status_code == 201, r.text
    assert r.json()["id"] == mine
    # 不传 id：服务端生成，且仍是合法 UUID
    r = client.post("/api/items", json=_body(house, space, _tag("n")), headers=owner_h)
    assert r.status_code == 201, r.text
    uuid.UUID(r.json()["id"])  # 不抛即合法


def test_03_cross_house_id_squat_not_reachable():
    a_h, a_house, a_space = _setup("a")
    victim_id = str(uuid.uuid4())
    r = client.post(
        "/api/items", json=_body(a_house, a_space, _tag("n"), victim_id), headers=a_h
    )
    assert r.status_code == 201, r.text

    b_h, b_house, b_space = _setup("b")
    # 既有唯一约束路径（本项不改语义）：PK 冲突未被捕获 → 线上 500（TestClient 直接抛出）。
    # 存在性预言机（500 与 201 的差异）留待 F1/M-6 合并设计，见计划 §2.3。
    with pytest.raises(IntegrityError):
        client.post(
            "/api/items", json=_body(b_house, b_space, _tag("n"), victim_id), headers=b_h
        )
    # 抢注失败后原物品仍属原家庭，B 读不到（家庭闸 404）
    r = client.get(f"/api/items/{victim_id}", headers=b_h)
    assert r.status_code == 404, r.text
    r = client.get(f"/api/items/{victim_id}", headers=a_h)
    assert r.status_code == 200 and r.json()["house_id"] == a_house, r.text
