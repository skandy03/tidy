# -*- coding: utf-8 -*-
"""v1.13.14 第 4 项：物品列表 updated_since 增量 + /changes 删除墓碑。

GET /api/items?updated_since=... 仅返回 updated_at 晚于该时刻的物品（客户端写后增量拉取，
替代全量重载）；GET /api/items/changes 返回窗口内被物理删除的物品 id（墓碑），
软删进回收站的物品仍存在于 items 表，不走墓碑。
"""
import time

from tests.collab_helpers import client, make_user, new_house, new_item, new_space

from app import models
from app.database import SessionLocal


def _setup(tag: str):
    h, _ = make_user(f"z81-{tag}")
    house = new_house(h, f"z81-h-{tag}")
    room = new_space(h, house, f"z81-room-{tag}")
    return h, house, room


def _house_created_ts(house_id: str) -> str:
    with SessionLocal() as db:
        ts = db.query(models.House.created_at).filter(models.House.id == house_id).first()[0]
    return ts.isoformat()


def _item_ts(item_id: str) -> str:
    with SessionLocal() as db:
        ts = db.get(models.Item, item_id).updated_at
    return ts.isoformat()


def test_01_full_list_without_since():
    h, house, room = _setup("full")
    i1 = new_item(h, house, room, "z81-全量甲")
    i2 = new_item(h, house, room, "z81-全量乙")
    r = client.get("/api/items", params={"house_id": house}, headers=h)
    assert r.status_code == 200, r.text
    ids = {x["id"] for x in r.json()}
    assert i1 in ids and i2 in ids


def test_02_since_filters_by_updated_at():
    h, house, room = _setup("since")
    i_old = new_item(h, house, room, "z81-旧")
    time.sleep(1.2)  # 保证 updated_at 至少差 1s（naive UTC 秒级）
    i_new = new_item(h, house, room, "z81-新")
    old_ts = _item_ts(i_old)

    r = client.get("/api/items", params={"house_id": house, "updated_since": old_ts}, headers=h)
    assert r.status_code == 200, r.text
    ids = {x["id"] for x in r.json()}
    assert i_new in ids
    assert i_old not in ids


def test_03_since_is_strictly_greater():
    h, house, room = _setup("strict")
    i = new_item(h, house, room, "z81-边界")
    ts = _item_ts(i)
    r = client.get("/api/items", params={"house_id": house, "updated_since": ts}, headers=h)
    assert r.status_code == 200, r.text
    # 严格大于：updated_at == ts 的物品不返回
    assert all(x["id"] != i for x in r.json())


def test_04_since_bad_format_400():
    h, house, _room = _setup("bad")
    r = client.get("/api/items", params={"house_id": house, "updated_since": "not-a-date"}, headers=h)
    assert r.status_code == 400, r.text


def test_05_changes_tombstone_for_permanent_delete():
    h, house, room = _setup("tomb")
    i = new_item(h, house, room, "z81-墓碑")
    time.sleep(1.2)
    rd = client.delete(f"/api/items/{i}?permanent=true", headers=h)
    assert rd.status_code in (200, 204), rd.text
    ts = _house_created_ts(house)
    rc = client.get("/api/items/changes", params={"house_id": house, "updated_since": ts}, headers=h)
    assert rc.status_code == 200, rc.text
    assert i in rc.json()["deleted_ids"]


def test_06_soft_delete_not_tombstone():
    h, house, room = _setup("soft")
    i = new_item(h, house, room, "z81-软删")
    time.sleep(1.2)
    # 软删（移入回收站）：物品仍在 items 表（house 切到 recycle），不算墓碑
    rs = client.delete(f"/api/items/{i}", headers=h)
    assert rs.status_code in (200, 204), rs.text
    ts = _house_created_ts(house)
    rc = client.get("/api/items/changes", params={"house_id": house, "updated_since": ts}, headers=h)
    assert rc.status_code == 200, rc.text
    assert i not in rc.json()["deleted_ids"]


def test_07_changes_house_isolation():
    h, house, room = _setup("iso")
    i = new_item(h, house, room, "z81-家甲")
    time.sleep(1.2)
    client.delete(f"/api/items/{i}?permanent=true", headers=h)
    # 另一家庭的物品删除对本家庭墓碑不可见
    h2, _uid2 = make_user("z81-iso-other")
    other_house = new_house(h2, "z81-iso-他家")
    other_room = new_space(h2, other_house, "z81-iso-other-room")
    j = new_item(h2, other_house, other_room, "z81-他家物")
    client.delete(f"/api/items/{j}?permanent=true", headers=h2)
    ts = _house_created_ts(house)
    rc = client.get("/api/items/changes", params={"house_id": house, "updated_since": ts}, headers=h)
    assert rc.status_code == 200, rc.text
    # 只含本家庭物理删除的物品
    assert i in rc.json()["deleted_ids"]
    assert len(rc.json()["deleted_ids"]) == 1


def test_08_membership_gate():
    h, house, _room = _setup("gate")
    h2, _ = make_user("z81-gate-out")
    rc = client.get(
        "/api/items/changes",
        params={"house_id": house, "updated_since": "2020-01-01T00:00:00"},
        headers=h2,
    )
    assert rc.status_code == 404, rc.text
