# -*- coding: utf-8 -*-
"""v1.13.0 C：物品属性 merge-upsert（P1-1）——并发不同键不互覆盖、空值删键、不传键保留。

旧实现（delete-all + re-insert 整表替换）会在并发下抹掉另一设备写入的动态属性
（如低库存阈值），是 v1.13.0 最高业务风险；改 merge 后：
- 不传的键保留（不再整表替换）；
- `value == ""` 删除该键（客户端删键路径改传空值，§四.1）；
- 写事务（get_db_write）防并发覆盖（B1）。
"""
import threading
from concurrent.futures import ThreadPoolExecutor

from tests.collab_helpers import client, make_user, new_house, new_item, new_space


def _setup(tag):
    owner_h, owner_id = make_user(f"attr_owner_{tag}")
    house_id = new_house(owner_h, f"属性家庭_{tag}")
    space_id = new_space(owner_h, house_id, "客厅")
    item_id = new_item(owner_h, house_id, space_id, f"冰箱_{tag}")
    return owner_h, house_id, item_id


def _attrs_map(h, item):
    rows = client.get(f"/api/items/{item}/attributes", headers=h).json()
    return {r["attribute_id"]: r["value"] for r in rows}


def test_merge_preserves_other_device_keys():
    """两设备并发改不同属性键：merge 语义互不覆盖（旧整表替换会抹掉对方）。"""
    h, house, item = _setup("m01")

    def put_a():
        return client.put(
            f"/api/items/{item}/attributes",
            json={"attributes": [{"attribute_id": "a-color", "value": "红"}]},
            headers=h,
        ).status_code

    def put_b():
        return client.put(
            f"/api/items/{item}/attributes",
            json={"attributes": [{"attribute_id": "b-size", "value": "大"}]},
            headers=h,
        ).status_code

    barrier = threading.Barrier(2)
    out = {}

    def wrap(key, fn):
        barrier.wait()
        out[key] = fn()

    with ThreadPoolExecutor(max_workers=2) as ex:
        ex.submit(wrap, "a", put_a)
        ex.submit(wrap, "b", put_b)
    assert out["a"] == 200 and out["b"] == 200, out

    d = _attrs_map(h, item)
    assert d == {"a-color": "红", "b-size": "大"}, d


def test_merge_empty_value_deletes_key_and_untouched_keys_preserved():
    """value=="" 删该键；不传的键保留（不再整表替换抹动态属性）。"""
    h, house, item = _setup("m02")
    client.put(f"/api/items/{item}/attributes", json={"attributes": [
        {"attribute_id": "a-color", "value": "红"},
        {"attribute_id": "b-size", "value": "大"},
        {"attribute_id": "_low_stock_threshold", "value": "3"},
    ]}, headers=h)

    # 后续保存只发 a-color（不含 b-size / 阈值）→ merge 保留其余键
    client.put(f"/api/items/{item}/attributes", json={"attributes": [
        {"attribute_id": "a-color", "value": "蓝"},
    ]}, headers=h)
    d = _attrs_map(h, item)
    assert d == {"a-color": "蓝", "b-size": "大", "_low_stock_threshold": "3"}, d

    # 空值删键
    client.put(f"/api/items/{item}/attributes", json={"attributes": [
        {"attribute_id": "b-size", "value": ""},
    ]}, headers=h)
    d = _attrs_map(h, item)
    assert d == {"a-color": "蓝", "_low_stock_threshold": "3"}, d
