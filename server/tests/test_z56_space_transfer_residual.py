# -*- coding: utf-8 -*-
"""v1.13.11 第 5 项（M-4）：空间跨家庭转移残留。

定稿口径（计划 §五.3）：根空间 `parent_id` 转移后置空；历史流水/借单事件**不迁移**
（保留源家庭历史真实性，目标家庭统计从转移时点起算）。
"""
import uuid

from app import models
from app.database import SessionLocal
from tests.collab_helpers import client, make_user, new_house, new_item


def _tag(prefix: str) -> str:
    return f"z56-{prefix}-{uuid.uuid4().hex[:8]}"


def _new_space(headers, house_id, name, parent_id=None, type_="container"):
    body = {"house_id": house_id, "name": name, "type": type_}
    if parent_id:
        body["parent_id"] = parent_id
    r = client.post("/api/spaces", json=body, headers=headers)
    assert r.status_code in (200, 201), r.text
    return r.json()["id"]


def _space(headers, house_id):
    r = client.get(f"/api/spaces?house_id={house_id}", headers=headers)
    assert r.status_code == 200, r.text
    return {s["id"]: s for s in r.json()}


def test_01_transfer_clears_root_parent_and_moves_subtree():
    h, _ = make_user(_tag("owner"))
    house_a = new_house(h, _tag("ha"))
    house_b = new_house(h, _tag("hb"))
    parent = _new_space(h, house_a, _tag("p"))
    root = _new_space(h, house_a, _tag("root"), parent_id=parent)
    child = _new_space(h, house_a, _tag("child"), parent_id=root)
    item = new_item(h, house_a, child, _tag("i"), quantity=3)

    r = client.post(f"/api/spaces/{root}/move-house", json={"house_id": house_b}, headers=h)
    assert r.status_code == 200, r.text
    assert r.json()["spaces"] == 2 and r.json()["items"] == 1, r.json()

    b_spaces = _space(h, house_b)
    assert root in b_spaces and child in b_spaces
    # 根空间不得仍指向源家庭父节点
    assert b_spaces[root]["parent_id"] is None, b_spaces[root]
    # 子树内部层级保留
    assert b_spaces[child]["parent_id"] == root, b_spaces[child]
    # 源家庭父空间留在原处
    assert parent in _space(h, house_a)
    # 物品随空间搬
    assert client.get(f"/api/items/{item}", headers=h).json()["house_id"] == house_b


def test_02_transfer_keeps_history_rows_in_source_house():
    h, _ = make_user(_tag("hist"))
    house_a = new_house(h, _tag("ha"))
    house_b = new_house(h, _tag("hb"))
    root = _new_space(h, house_a, _tag("root"))
    item = new_item(h, house_a, root, _tag("i"), quantity=5)

    # 先在源家庭留下一条数量流水
    r = client.post(f"/api/items/{item}/quantity", json={"delta": 2}, headers=h)
    assert r.status_code == 200, r.text

    r = client.post(f"/api/spaces/{root}/move-house", json={"house_id": house_b}, headers=h)
    assert r.status_code == 200, r.text

    with SessionLocal() as db:
        logs = db.query(models.QuantityLog).filter(models.QuantityLog.item_id == item).all()
        assert len(logs) == 1
        # 定稿：历史行不迁移，仍归源家庭
        assert logs[0].house_id == house_a, logs[0].house_id
        assert db.get(models.Item, item).house_id == house_b
