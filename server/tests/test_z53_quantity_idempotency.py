# -*- coding: utf-8 -*-
"""v1.13.11 第 2 项（M-2 剩余）：数量增减幂等键。

口径：可选 `Idempotency-Key`（≤64 位可见 ASCII）；同 (用户, 端点, key) 重放返回首次响应，
不重复增减；不传 header 行为与旧版一致；不同用户/不同物品同 key 互不影响。
"""
import uuid

from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z53-{prefix}-{uuid.uuid4().hex[:8]}"


def _setup(tag: str):
    owner_h, owner_id = make_user(_tag(tag))
    house = new_house(owner_h, _tag("h"))
    room = new_space(owner_h, house, _tag("room"))
    return owner_h, owner_id, house, room


def _qty(item_id: str, headers: dict, delta: int, key: str | None = None):
    h = dict(headers)
    if key is not None:
        h["Idempotency-Key"] = key
    return client.post(f"/api/items/{item_id}/quantity", json={"delta": delta}, headers=h)


def test_01_same_key_replays_first_response():
    owner_h, _, house, room = _setup("replay")
    item = new_item(owner_h, house, room, _tag("i"), quantity=5)
    key = _tag("k")

    r1 = _qty(item, owner_h, 1, key)
    assert r1.status_code == 200 and r1.json()["quantity"] == 6, r1.text

    # 重放：返回首次响应（after=6），库存不再 +1
    r2 = _qty(item, owner_h, 1, key)
    assert r2.status_code == 200, r2.text
    assert r2.json()["quantity"] == 6, r2.json()
    assert client.get(f"/api/items/{item}", headers=owner_h).json()["quantity"] == 6

    # 流水只有一条（重放不写流水）
    logs = client.get(f"/api/items/{item}/quantity-logs", headers=owner_h).json()
    assert len(logs) == 1, logs


def test_02_no_key_keeps_old_behavior():
    owner_h, _, house, room = _setup("nokey")
    item = new_item(owner_h, house, room, _tag("i"), quantity=5)

    for _ in range(2):
        r = _qty(item, owner_h, 1)
        assert r.status_code == 200, r.text
    assert client.get(f"/api/items/{item}", headers=owner_h).json()["quantity"] == 7
    logs = client.get(f"/api/items/{item}/quantity-logs", headers=owner_h).json()
    assert len(logs) == 2, logs


def test_03_different_users_same_key_independent():
    owner_h, owner_id, house, room = _setup("users")
    editor_h, editor_id = make_user(_tag("editor"))
    add_member(house, editor_id, "editor")
    item = new_item(owner_h, house, room, _tag("i"), quantity=5)
    key = _tag("k")

    r = _qty(item, owner_h, 1, key)
    assert r.status_code == 200 and r.json()["quantity"] == 6, r.text
    # 另一个用户用同一个 key 仍然独立生效
    r = _qty(item, editor_h, 1, key)
    assert r.status_code == 200 and r.json()["quantity"] == 7, r.text
    # 各自重放回各自首次结果
    assert _qty(item, owner_h, 1, key).json()["quantity"] == 6
    assert _qty(item, editor_h, 1, key).json()["quantity"] == 7


def test_04_same_key_on_different_items_independent():
    owner_h, _, house, room = _setup("items")
    a = new_item(owner_h, house, room, _tag("a"), quantity=5)
    b = new_item(owner_h, house, room, _tag("b"), quantity=5)
    key = _tag("k")

    assert _qty(a, owner_h, 1, key).json()["quantity"] == 6
    # 同 key 换物品：幂等域含物品 id，正常生效不串响应
    r = _qty(b, owner_h, 1, key)
    assert r.status_code == 200 and r.json()["quantity"] == 6, r.text


def test_05_invalid_key_rejected():
    owner_h, _, house, room = _setup("bad")
    item = new_item(owner_h, house, room, _tag("i"), quantity=5)

    r = _qty(item, owner_h, 1, "x" * 65)
    assert r.status_code == 400 and "幂等键非法" in r.json()["detail"], r.text
    r = _qty(item, owner_h, 1, "has space")
    assert r.status_code == 400, r.text
    # 被拒的请求不得改动库存
    assert client.get(f"/api/items/{item}", headers=owner_h).json()["quantity"] == 5


def test_06_key_is_trimmed_and_blank_ignored():
    owner_h, _, house, room = _setup("trim")
    item = new_item(owner_h, house, room, _tag("i"), quantity=5)

    # 首尾空白被 strip 后等价
    assert _qty(item, owner_h, 1, "  " + "abc-123" + "  ").json()["quantity"] == 6
    assert _qty(item, owner_h, 1, "abc-123").json()["quantity"] == 6
    # 纯空白视为不传 key（不启用幂等）
    r = _qty(item, owner_h, 1, "   ")
    assert r.status_code == 200 and r.json()["quantity"] == 7, r.text
