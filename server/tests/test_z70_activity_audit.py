# -*- coding: utf-8 -*-
"""v1.13.13 第 2 项：动态日志审计缺口收口。

断言口径：
- key_changes 扩展字段（分类/品牌/计数方式/位置）进动态与摘要；
- PUT 改空间：摘要显示空间名，meta 带 from_space_id/to_space_id 与 actor_id；
- 跨家庭移动：源家庭 item_move_out + 目标家庭 item_move 双家留痕；
- viewer 视图价格脱敏对新增字段仍生效（brand 保留、price 隐藏）。
"""
import json

from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space


def _setup(tag: str):
    h, uid = make_user(f"aud_owner_{tag}")
    house = new_house(h, f"审计家庭_{tag}")
    s1 = new_space(h, house, "客厅")
    s2 = new_space(h, house, "卧室")
    return h, uid, house, s1, s2


def _logs(h: dict, house: str) -> list[dict]:
    r = client.get(f"/api/houses/{house}/activity?limit=50", headers=h)
    assert r.status_code == 200, r.text
    return r.json()


def _meta(log: dict) -> dict:
    raw = log.get("meta")
    return json.loads(raw) if isinstance(raw, str) and raw else (raw or {})


def _put(h: dict, item_id: str, house: str, space: str, name: str, **extra):
    body = {"house_id": house, "space_id": space, "name": name, "quantity": 1, **extra}
    return client.put(f"/api/items/{item_id}", json=body, headers=h)


def test_01_extended_key_fields_recorded():
    h, uid, house, s1, _ = _setup("t01")
    iid = new_item(h, house, s1, "洗发水")
    r = _put(h, iid, house, s1, "洗发水", brand="旧牌", category="个护")
    assert r.status_code == 200, r.text

    r = _put(h, iid, house, s1, "洗发水", brand="新牌", category="洗护",
             tracking_mode="serial")
    assert r.status_code == 200, r.text

    log = _logs(h, house)[0]
    assert log["action"] == "item_update"
    for word in ("品牌", "分类", "计数方式"):
        assert word in log["summary"], log["summary"]
    meta = _meta(log)
    assert "brand" in meta and "category" in meta and "tracking_mode" in meta
    assert meta["brand"] == ["旧牌", "新牌"]
    assert meta["actor_id"] == uid


def test_02_space_change_in_summary_and_meta():
    h, uid, house, s1, s2 = _setup("t02")
    iid = new_item(h, house, s1, "台灯")
    r = _put(h, iid, house, s2, "台灯")
    assert r.status_code == 200, r.text

    log = _logs(h, house)[0]
    assert log["action"] == "item_update"
    assert "位置" in log["summary"]
    assert "客厅" in log["summary"] and "卧室" in log["summary"], log["summary"]
    assert s1 not in log["summary"] and s2 not in log["summary"], "摘要不应出现空间 id"
    meta = _meta(log)
    assert meta["from_space_id"] == s1 and meta["to_space_id"] == s2
    assert meta["space_id"] == [s1, s2]
    assert meta["actor_id"] == uid

    # 未传 space_id（缺省语义=不改位置）不应记成位置变更
    body = {"house_id": house, "space_id": "", "name": "台灯", "quantity": 1}
    r = client.put(f"/api/items/{iid}", json=body, headers=h)
    if r.status_code == 200:
        meta2 = _meta(_logs(h, house)[0])
        assert "space_id" not in meta2


def test_03_cross_house_move_logs_both_sides():
    h, uid, house1, s1, _ = _setup("t03")
    house2 = new_house(h, "审计目标家_t03")
    s2 = new_space(h, house2, "书房")
    iid = new_item(h, house1, s1, "电钻")

    r = client.post(f"/api/items/{iid}/move", json={"space_id": s2}, headers=h)
    assert r.status_code == 200, r.text
    assert r.json()["house_id"] == house2

    src_logs = _logs(h, house1)
    assert src_logs[0]["action"] == "item_move_out"
    assert "移出到" in src_logs[0]["summary"] and "审计目标家_t03" in src_logs[0]["summary"]
    assert "客厅" in src_logs[0]["summary"]
    src_meta = _meta(src_logs[0])
    assert src_meta["from_space_id"] == s1 and src_meta["to_space_id"] == s2
    assert src_meta["to_house_id"] == house2 and src_meta["actor_id"] == uid

    dst_logs = _logs(h, house2)
    assert dst_logs[0]["action"] == "item_move"
    assert "电钻" in dst_logs[0]["summary"]
    assert _meta(dst_logs[0])["actor_id"] == uid

    # 同家庭内移动不应产生 item_move_out
    iid2 = new_item(h, house1, s1, "扳手")
    s3 = new_space(h, house1, "阳台")
    r = client.post(f"/api/items/{iid2}/move", json={"space_id": s3}, headers=h)
    assert r.status_code == 200, r.text
    assert _logs(h, house1)[0]["action"] == "item_move"


def test_04_viewer_price_redaction_with_new_fields():
    h, uid, house, s1, _ = _setup("t04")
    vh, vid = make_user("aud_viewer_t04")
    add_member(house, vid, "viewer")
    iid = new_item(h, house, s1, "咖啡豆")
    assert _put(h, iid, house, s1, "咖啡豆", price=10.0, brand="旧牌").status_code == 200
    assert _put(h, iid, house, s1, "咖啡豆", price=20.0, brand="新牌").status_code == 200

    owner_log = _logs(h, house)[0]
    assert "价格 10.0 → 20.0" in owner_log["summary"]
    assert "price" in _meta(owner_log)
    assert "tracking_mode" not in _meta(owner_log)

    viewer_log = _logs(vh, house)[0]
    assert "价格已隐藏" in viewer_log["summary"], viewer_log["summary"]
    assert "10.0" not in viewer_log["summary"] and "20.0" not in viewer_log["summary"]
    vmeta = _meta(viewer_log)
    assert "price" not in vmeta
    assert vmeta.get("brand") == ["旧牌", "新牌"]
    assert "品牌" in viewer_log["summary"]
