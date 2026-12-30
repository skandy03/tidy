# -*- coding: utf-8 -*-
"""v1.13.13 第 1 项：CAS 写端点补全（change_quantity / replace_attributes / delete_item）。

断言口径：
- 三端点带过期基准均 409「已被他人修改」、正确基准成功、非法格式 400、缺省参数向后兼容；
- replace_attributes 成功会 bump 父物品 updated_at / modifier_id（否则 CAS 感知不到属性变更）；
- change_quantity 的 CAS 在幂等重放之后校验（同 key 重试带旧基准不误报 409）。
"""
from tests.collab_helpers import client, make_user, new_house, new_item, new_space

STALE = "2000-01-01T00:00:00"


def _setup(tag: str):
    h, uid = make_user(f"cas_owner_{tag}")
    house = new_house(h, f"CAS家庭_{tag}")
    space = new_space(h, house, "客厅")
    return h, uid, house, space


def _fresh(h: dict, item_id: str) -> dict:
    r = client.get(f"/api/items/{item_id}", headers=h)
    assert r.status_code == 200, r.text
    return r.json()


def _qurl(item_id: str, expected: str | None) -> str:
    base = f"/api/items/{item_id}/quantity"
    return base if expected is None else f"{base}?expected_updated_at={expected}"


# ---------- 1. change_quantity ----------

def test_01_change_quantity_cas():
    h, _, house, space = _setup("t01")
    iid = new_item(h, house, space, "洗衣液", quantity=5)

    # 过期基准 → 409
    r = client.post(_qurl(iid, STALE), json={"delta": 1}, headers=h)
    assert r.status_code == 409, r.text
    assert "已被他人修改" in r.json()["detail"]
    assert _fresh(h, iid)["quantity"] == 5

    # 非法格式 → 400
    r = client.post(_qurl(iid, "not-a-date"), json={"delta": 1}, headers=h)
    assert r.status_code == 400, r.text
    assert "格式非法" in r.json()["detail"]

    # 缺省参数 → 向后兼容
    r = client.post(_qurl(iid, None), json={"delta": 1}, headers=h)
    assert r.status_code == 200, r.text
    assert r.json()["quantity"] == 6

    # 正确基准 → 200
    cur = _fresh(h, iid)
    r = client.post(_qurl(iid, cur["updated_at"]), json={"delta": 1}, headers=h)
    assert r.status_code == 200, r.text
    assert r.json()["quantity"] == 7

    # 用过一次后基准即失效（原子增减会 bump updated_at）
    r = client.post(_qurl(iid, cur["updated_at"]), json={"delta": 1}, headers=h)
    assert r.status_code == 409, r.text


def test_02_change_quantity_idempotent_replay_before_cas():
    """幂等重放优先于 CAS：同 key 重试携带旧基准仍返回首次结果，不重复增减。"""
    h, _, house, space = _setup("t02")
    iid = new_item(h, house, space, "抽纸", quantity=3)
    cur = _fresh(h, iid)
    headers = {**h, "Idempotency-Key": "cas-idem-0001"}

    r1 = client.post(_qurl(iid, cur["updated_at"]), json={"delta": 1}, headers=headers)
    assert r1.status_code == 200, r1.text
    assert r1.json()["quantity"] == 4

    # 同 key 重放：携带同一（已过期）基准 → 仍 200 且数量不二次增加
    r2 = client.post(_qurl(iid, cur["updated_at"]), json={"delta": 1}, headers=headers)
    assert r2.status_code == 200, r2.text
    assert r2.json()["quantity"] == 4
    assert _fresh(h, iid)["quantity"] == 4


# ---------- 2. replace_attributes ----------

def test_03_replace_attributes_cas_and_bump():
    h, uid, house, space = _setup("t03")
    iid = new_item(h, house, space, "雨伞", quantity=2)
    body = {"attributes": [{"attribute_id": "attr-brand", "value": "天堂"}]}

    # 过期基准 → 409
    r = client.put(f"/api/items/{iid}/attributes?expected_updated_at={STALE}", json=body, headers=h)
    assert r.status_code == 409, r.text
    assert "已被他人修改" in r.json()["detail"]
    assert client.get(f"/api/items/{iid}/attributes", headers=h).json() == []

    # 非法格式 → 400
    r = client.put(f"/api/items/{iid}/attributes?expected_updated_at=bad", json=body, headers=h)
    assert r.status_code == 400, r.text

    # 缺省参数 → 向后兼容
    r = client.put(f"/api/items/{iid}/attributes", json=body, headers=h)
    assert r.status_code == 200, r.text
    assert r.json()[0]["value"] == "天堂"
    after_first = _fresh(h, iid)
    assert after_first["updated_at"] != "2000-01-01T00:00:00"

    # 正确基准 → 200，且父物品 updated_at 前进、modifier_id 落库
    before = after_first
    r = client.put(
        f"/api/items/{iid}/attributes?expected_updated_at={before['updated_at']}",
        json={"attributes": [{"attribute_id": "attr-brand", "value": "天堂伞"}]},
        headers=h,
    )
    assert r.status_code == 200, r.text
    assert r.json()[0]["value"] == "天堂伞"
    after = _fresh(h, iid)
    assert after["updated_at"] != before["updated_at"]
    assert after["modifier_id"] == uid

    # 属性变更后，用旧 updated_at 做普通编辑 → 409（CAS 能感知属性写）
    r = client.put(
        f"/api/items/{iid}?expected_updated_at={before['updated_at']}",
        json={"house_id": house, "space_id": space, "name": "雨伞改", "quantity": 2},
        headers=h,
    )
    assert r.status_code == 409, r.text

    # 空属性列表不 bump 版本
    cur = _fresh(h, iid)
    r = client.put(
        f"/api/items/{iid}/attributes?expected_updated_at={cur['updated_at']}",
        json={"attributes": []},
        headers=h,
    )
    assert r.status_code == 200, r.text
    assert _fresh(h, iid)["updated_at"] == cur["updated_at"]


# ---------- 3. delete_item ----------

def test_04_delete_item_cas_soft_and_permanent():
    h, _, house, space = _setup("t04")
    iid = new_item(h, house, space, "拖把", quantity=1)

    # 过期基准（软删）→ 409，物品仍在原位
    r = client.delete(f"/api/items/{iid}?expected_updated_at={STALE}", headers=h)
    assert r.status_code == 409, r.text
    assert "已被他人修改" in r.json()["detail"]
    assert _fresh(h, iid)["space_id"] == space

    # 非法格式 → 400
    r = client.delete(f"/api/items/{iid}?expected_updated_at=bad", headers=h)
    assert r.status_code == 400, r.text

    # 正确基准 → 204 且移入回收站
    cur = _fresh(h, iid)
    r = client.delete(f"/api/items/{iid}?expected_updated_at={cur['updated_at']}", headers=h)
    assert r.status_code == 204, r.text
    spaces = client.get(f"/api/spaces?house_id={house}", headers=h).json()
    recycle = next(s for s in spaces if s["type"] == "recycle")
    assert _fresh(h, iid)["space_id"] == recycle["id"]

    # 缺省参数 → 向后兼容（软删）
    iid2 = new_item(h, house, space, "簸箕", quantity=1)
    r = client.delete(f"/api/items/{iid2}", headers=h)
    assert r.status_code == 204, r.text

    # 物理删除：过期基准 409，正确基准 204
    iid3 = new_item(h, house, space, "水桶", quantity=1)
    r = client.delete(f"/api/items/{iid3}?permanent=true&expected_updated_at={STALE}", headers=h)
    assert r.status_code == 409, r.text
    assert _fresh(h, iid3)["id"] == iid3
    cur3 = _fresh(h, iid3)
    r = client.delete(
        f"/api/items/{iid3}?permanent=true&expected_updated_at={cur3['updated_at']}", headers=h
    )
    assert r.status_code == 204, r.text
    assert client.get(f"/api/items/{iid3}", headers=h).status_code == 404
