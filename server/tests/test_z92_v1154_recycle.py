# -*- coding: utf-8 -*-
"""v1.15.4 A1：回收站保留期清理止血（只扫回收站 + 离开清 deleted_at + 单件失败隔离）。"""
import uuid
from datetime import timedelta

from app import models
from app.database import SessionLocal
from app.services import loan_lifecycle, recycle
from app.timeutil import utc_now_naive
from tests.collab_helpers import client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z92-{prefix}-{uuid.uuid4().hex[:8]}"


def _setup(prefix: str):
    owner_h, _ = make_user(_tag("u"))
    house = new_house(owner_h, _tag("h"))
    r = client.get(f"/api/spaces?house_id={house}", headers=owner_h)
    assert r.status_code == 200, r.text
    by_type = {s["type"]: s["id"] for s in r.json()}
    room = new_space(owner_h, house, "客厅", "room")
    return owner_h, house, by_type["recycle"], by_type["trash"], room


def _age_item(item_id: str, days: int) -> None:
    with SessionLocal() as db:
        it = db.get(models.Item, item_id)
        it.deleted_at = utc_now_naive() - timedelta(days=days)
        db.commit()


def _deleted_at(item_id: str):
    with SessionLocal() as db:
        return db.get(models.Item, item_id).deleted_at


def _exists(item_id: str) -> bool:
    with SessionLocal() as db:
        return db.get(models.Item, item_id) is not None


def _purge(days: int = 30) -> int:
    with SessionLocal() as db:
        return recycle.purge_expired_recycle(db, days)


def _move_to(owner_h, item_id: str, space_id: str):
    r = client.post(f"/api/items/{item_id}/move", json={"space_id": space_id}, headers=owner_h)
    assert r.status_code == 200, r.text
    return r


def test_01_purge_removes_expired_item_in_recycle():
    owner_h, house, recycle_id, _, room = _setup("exp")
    item_id = new_item(owner_h, house, room, _tag("item"))
    _move_to(owner_h, item_id, recycle_id)
    assert _deleted_at(item_id) is not None
    _age_item(item_id, 40)
    assert _purge() == 1
    assert not _exists(item_id)


def test_02_purge_keeps_unexpired_item_in_recycle():
    owner_h, house, recycle_id, _, room = _setup("keep")
    item_id = new_item(owner_h, house, room, _tag("item"))
    _move_to(owner_h, item_id, recycle_id)
    _age_item(item_id, 5)
    assert _purge() == 0
    assert _exists(item_id)


def test_03_purge_never_touches_trash_space():
    """数量归零入垃圾桶同样写 deleted_at，旧实现会把它当过期件删掉。"""
    owner_h, house, _, trash_id, room = _setup("trash")
    item_id = new_item(owner_h, house, room, _tag("item"), quantity=1)
    r = client.post(
        f"/api/items/{item_id}/quantity", json={"delta": -1, "source": "manual"},
        headers=owner_h,
    )
    assert r.status_code == 200, r.text
    assert r.json()["space_id"] == trash_id
    _age_item(item_id, 60)
    assert _purge() == 0
    assert _exists(item_id)


def test_04_move_out_of_recycle_clears_deleted_at():
    owner_h, house, recycle_id, _, room = _setup("mout")
    item_id = new_item(owner_h, house, room, _tag("item"))
    _move_to(owner_h, item_id, recycle_id)
    _age_item(item_id, 40)
    _move_to(owner_h, item_id, room)
    assert _deleted_at(item_id) is None
    assert _purge() == 0
    assert _exists(item_id)


def test_05_put_space_change_clears_deleted_at():
    owner_h, house, recycle_id, _, room = _setup("put")
    item_id = new_item(owner_h, house, room, _tag("item"))
    _move_to(owner_h, item_id, recycle_id)
    _age_item(item_id, 40)
    r = client.put(
        f"/api/items/{item_id}",
        json={"house_id": house, "space_id": room, "name": "改回普通空间", "quantity": 5},
        headers=owner_h,
    )
    assert r.status_code == 200, r.text
    assert _deleted_at(item_id) is None
    assert _purge() == 0
    assert _exists(item_id)


def test_06_move_out_of_trash_clears_deleted_at():
    owner_h, house, _, trash_id, room = _setup("tout")
    item_id = new_item(owner_h, house, room, _tag("item"), quantity=1)
    r = client.post(
        f"/api/items/{item_id}/quantity", json={"delta": -1, "source": "manual"},
        headers=owner_h,
    )
    assert r.status_code == 200 and r.json()["space_id"] == trash_id, r.text
    _age_item(item_id, 60)
    _move_to(owner_h, item_id, room)
    assert _deleted_at(item_id) is None
    assert _purge() == 0
    assert _exists(item_id)


def test_07_single_item_failure_does_not_block_others(monkeypatch):
    owner_h, house, recycle_id, _, room = _setup("iso")
    bad_id = new_item(owner_h, house, room, _tag("bad"))
    good_id = new_item(owner_h, house, room, _tag("good"))
    _move_to(owner_h, bad_id, recycle_id)
    _move_to(owner_h, good_id, recycle_id)
    _age_item(bad_id, 50)
    _age_item(good_id, 50)

    orig = loan_lifecycle.cancel_active_loans_for_item

    def _boom(db, iid, *args, **kwargs):
        if iid == bad_id:
            raise RuntimeError("poison pill")
        return orig(db, iid, *args, **kwargs)

    monkeypatch.setattr(loan_lifecycle, "cancel_active_loans_for_item", _boom)
    assert _purge() == 1
    assert _exists(bad_id)
    assert not _exists(good_id)
