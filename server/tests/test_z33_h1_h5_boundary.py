# -*- coding: utf-8 -*-
"""v1.13.8 第 3 项：H-1 move_item 目标家庭闸 + H-5 attributes/bind 权限与参数闸，
及 .dockerignore 白名单构建上下文。所有断言按本次精确 id 过滤，不依赖基线快照。
"""
import os
import uuid

from app import models
from app.database import SessionLocal
from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))


def _tag(prefix: str) -> str:
    return f"z33-{prefix}-{uuid.uuid4().hex[:8]}"


def test_01_move_item_target_house_gate():
    owner_h, _ = make_user(_tag("owner1"))
    editor_h, editor_id = make_user(_tag("editor1"))
    other_h, other_id = make_user(_tag("other1"))

    h1 = new_house(owner_h, _tag("h1"))
    h2 = new_house(other_h, _tag("h2"))
    add_member(h1, editor_id, "editor")
    add_member(h2, editor_id, "viewer")  # 在目标家庭仅 viewer

    s1 = new_space(owner_h, h1, _tag("s1"))
    s1_other = new_space(owner_h, h1, _tag("s1b"))
    s2 = new_space(other_h, h2, _tag("s2"))
    item_id = new_item(owner_h, h1, s1, _tag("item"))

    # 同家庭 editor 可正常移动
    r = client.post(f"/api/items/{item_id}/move", json={"space_id": s1_other}, headers=editor_h)
    assert r.status_code == 200, r.text
    assert r.json()["space_id"] == s1_other

    # 目标家庭 viewer 不得跨家庭移入（403）
    r = client.post(f"/api/items/{item_id}/move", json={"space_id": s2}, headers=editor_h)
    assert r.status_code == 403, r.text

    # 目标家庭非成员不得借 move 探测/写入（404）：撤销该用户在 h2 的成员资格
    with SessionLocal() as db:
        db.query(models.HouseMembership).filter(
            models.HouseMembership.house_id == h2,
            models.HouseMembership.user_id == editor_id,
        ).delete()
        db.commit()
    r = client.post(f"/api/items/{item_id}/move", json={"space_id": s2}, headers=editor_h)
    assert r.status_code == 404, r.text

    # 物品仍在源家庭
    with SessionLocal() as db:
        row = db.get(models.Item, item_id)
        assert row.house_id == h1 and row.space_id == s1_other


def test_02_bind_editor_and_attribute_validation():
    owner_h, _ = make_user(_tag("owner2"))
    viewer_h, viewer_id = make_user(_tag("viewer2"))
    editor_h, editor_id = make_user(_tag("editor2"))

    house = new_house(owner_h, _tag("h"))
    add_member(house, viewer_id, "viewer")
    add_member(house, editor_id, "editor")

    cat = client.post("/api/categories", json={"name": _tag("cat")}, headers=owner_h)
    assert cat.status_code in (200, 201), cat.text
    cat_id = cat.json()["id"]

    a1 = client.post("/api/attributes", json={"name": _tag("a1")}, headers=owner_h).json()["id"]
    a2 = client.post("/api/attributes", json={"name": _tag("a2")}, headers=owner_h).json()["id"]
    missing = "z33-missing-" + uuid.uuid4().hex[:8]

    # viewer 不得 bind（空列表同样 403）
    for ids in ([a1], []):
        r = client.put(
            f"/api/attributes/bind/{cat_id}", json={"category_id": cat_id, "attribute_ids": ids},
            headers=viewer_h,
        )
        assert r.status_code == 403, r.text

    # v1.13.9 第 6 项：空列表 = 清空该分类全部绑定 → 204（此前 400 打断客户端保存）
    r = client.put(
        f"/api/attributes/bind/{cat_id}", json={"category_id": cat_id, "attribute_ids": [a1]},
        headers=editor_h,
    )
    assert r.status_code == 204, r.text
    r = client.put(
        f"/api/attributes/bind/{cat_id}", json={"category_id": cat_id, "attribute_ids": []},
        headers=editor_h,
    )
    assert r.status_code == 204, r.text
    with SessionLocal() as db:
        rows = (
            db.query(models.CategoryAttribute)
            .filter(models.CategoryAttribute.category_id == cat_id)
            .all()
        )
        assert rows == [], "空列表未清空绑定"

    # 不存在属性 → 400（不再 500）
    for ids in ([a1, missing], [a1, a1]):
        r = client.put(
            f"/api/attributes/bind/{cat_id}", json={"category_id": cat_id, "attribute_ids": ids},
            headers=editor_h,
        )
        if ids == [a1, missing]:
            assert r.status_code == 400, (ids, r.text)
        else:
            assert r.status_code == 204, r.text  # 重复 id 去重接受

    # 最后一次成功写为 [a1, a1] → 去重后仅 a1
    with SessionLocal() as db:
        rows = (
            db.query(models.CategoryAttribute)
            .filter(models.CategoryAttribute.category_id == cat_id)
            .all()
        )
        assert sorted(x.attribute_id for x in rows) == [a1]

    # editor 正常 bind 两个属性
    r = client.put(
        f"/api/attributes/bind/{cat_id}",
        json={"category_id": cat_id, "attribute_ids": [a1, a2, a1]},
        headers=editor_h,
    )
    assert r.status_code == 204, r.text
    with SessionLocal() as db:
        rows = (
            db.query(models.CategoryAttribute)
            .filter(models.CategoryAttribute.category_id == cat_id)
            .all()
        )
        assert sorted(x.attribute_id for x in rows) == sorted([a1, a2])
        assert sorted(x.sort_order for x in rows) == [0, 1]


def test_03_dockerignore_excludes_data_and_secrets():
    p = os.path.join(ROOT, ".dockerignore")
    assert os.path.isfile(p)
    lines = [l.strip() for l in open(p, encoding="utf-8").read().splitlines() if l.strip()]
    assert "server/data/" in lines
    assert "**/.secret_key" in lines
    assert "!server/" in lines and "!docker-entrypoint.sh" in lines
