# -*- coding: utf-8 -*-
"""v1.13.10 第 12 项（v1137 §6.1 遗留）：分类历史数据批量修复端点。

`POST /api/items/fix-missing-categories`：单事务批量补 category_id，
家庭作用域 + editor+；他家/不存在 id 统一 403，分类不存在 400。
"""
import uuid

from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z32-{prefix}-{uuid.uuid4().hex[:8]}"


def _setup(tag: str):
    owner_h, owner_id = make_user(_tag(tag))
    house = new_house(owner_h, _tag("h"))
    space = new_space(owner_h, house, _tag("s"))
    cat = client.post("/api/categories", json={"name": _tag("cat")}, headers=owner_h)
    assert cat.status_code in (200, 201), cat.text
    return owner_h, owner_id, house, space, cat.json()["id"]


def _fix(h, rows):
    return client.post("/api/items/fix-missing-categories", json=rows, headers=h)


def test_01_batch_fix_all_items():
    owner_h, owner_id, house, space, cat_id = _setup("ok")
    items = [new_item(owner_h, house, space, _tag("i")) for _ in range(3)]
    r = _fix(owner_h, [{"item_id": i, "category_id": cat_id} for i in items])
    assert r.status_code == 200, r.text
    assert r.json()["fixed"] == 3, r.json()
    for i in items:
        got = client.get(f"/api/items/{i}", headers=owner_h).json()
        assert got["category_id"] == cat_id, got
    # 幂等：再提一次不重复计数
    r = _fix(owner_h, [{"item_id": i, "category_id": cat_id} for i in items])
    assert r.status_code == 200 and r.json()["fixed"] == 0, r.json()
    # 空数组直接返回 0
    r = _fix(owner_h, [])
    assert r.status_code == 200 and r.json()["fixed"] == 0, r.json()


def test_02_cross_house_item_rejected():
    a_h, a_uid, a_house, a_space, cat_id = _setup("a")
    b_h, b_uid, b_house, b_space, _ = _setup("b")
    a_item = new_item(a_h, a_house, a_space, _tag("ai"))
    b_item = new_item(b_h, b_house, b_space, _tag("bi"))
    # 混入他家物品：整体 403（不透露是哪个 id 有问题）
    r = _fix(a_h, [
        {"item_id": a_item, "category_id": cat_id},
        {"item_id": b_item, "category_id": cat_id},
    ])
    assert r.status_code == 403, r.text
    # 纯他家物品：403（同一家庭闸）或 404（非成员家庭走 membership 闸），都不放行
    r = _fix(a_h, [{"item_id": b_item, "category_id": cat_id}])
    assert r.status_code in (403, 404), r.text
    # 不存在的 id 也是 403（不区分不存在与无权）
    r = _fix(a_h, [{"item_id": str(uuid.uuid4()), "category_id": cat_id}])
    assert r.status_code == 403, r.text


def test_03_viewer_forbidden_and_bad_category():
    owner_h, owner_id, house, space, cat_id = _setup("viewer")
    item = new_item(owner_h, house, space, _tag("i"))
    viewer_h, viewer_id = make_user(_tag("v"))
    add_member(house, viewer_id, "viewer")

    r = _fix(viewer_h, [{"item_id": item, "category_id": cat_id}])
    assert r.status_code == 403, r.text
    assert r.json()["detail"] == "没有编辑权限", r.json()

    # 分类不存在 → 400（防悬空引用）
    r = _fix(owner_h, [{"item_id": item, "category_id": str(uuid.uuid4())}])
    assert r.status_code == 400, r.text
    assert r.json()["detail"] == "分类不存在", r.json()
