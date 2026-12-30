# -*- coding: utf-8 -*-
"""v1.15.0 S4：标签删除同事务清洗 items.tags 冗余串 + 属性影响数服务端权威 count。

S4（G1 + R20，裁决 B 定稿①）：
- delete_tag 同事务按逗号拆分精确匹配清洗 items.tags（兑现界面承诺「删除后将从这些
  物品上移除」），子串（如「菜」≠「菜单」）不得误伤。
- 属性影响数：真实属性值在规范化 item_attributes 表（key=attribute_id），
  Item.customAttributes 字段存 NestBack 'warranty' 标记 / 模板 JSON 而非属性值，
  故影响数由服务端聚合（used_count = distinct 物品数），客户端不再用
  `(i.customAttributes??'').contains(name)`（对 key=id 的 JSON 恒为 0）。
"""
import uuid

from app import models
from app.database import SessionLocal
from tests.collab_helpers import client, make_user, new_house, new_item, new_space


def _uniq(prefix: str) -> str:
    return f"s4-{prefix}-{uuid.uuid4().hex[:8]}"


def _set_item_tags(item_id: str, tags_str: str | None) -> None:
    with SessionLocal() as db:
        item = db.get(models.Item, item_id)
        item.tags = tags_str
        db.commit()


def _get_item_tags(item_id: str):
    with SessionLocal() as db:
        return db.get(models.Item, item_id).tags


def _create_tag(admin_h, name: str) -> str:
    r = client.post("/api/tags", json={"name": name}, headers=admin_h)
    assert r.status_code in (200, 201), r.text
    return r.json()["id"]


def _create_attribute(admin_h, name: str) -> str:
    r = client.post("/api/attributes", json={"name": name}, headers=admin_h)
    assert r.status_code in (200, 201), r.text
    return r.json()["id"]


def test_delete_tag_cleans_items_tags_same_tx(monkeypatch):
    """删标签 → 同事务清洗 items.tags：独立项移除、子串项保留（「菜」≠「菜单」）。"""
    monkeypatch.setenv("TIDY_ADMIN_USERNAMES", "*")
    admin_h, _ = make_user(_uniq("u"))
    house_id = new_house(admin_h)
    space_id = new_space(admin_h, house_id, _uniq("sp"))
    item_a = new_item(admin_h, house_id, space_id, _uniq("iA"))
    item_b = new_item(admin_h, house_id, space_id, _uniq("iB"))
    _set_item_tags(item_a, "菜,菜单,标签")
    _set_item_tags(item_b, "菜单")
    tag_id = _create_tag(admin_h, "菜")

    r = client.delete(f"/api/tags/{tag_id}", headers=admin_h)
    assert r.status_code == 204, r.text

    assert _get_item_tags(item_a) == "菜单,标签", "「菜」应被移除，「菜单」应保留"
    assert _get_item_tags(item_b) == "菜单", "纯子串「菜单」不应被误伤"


def test_delete_tag_cleanup_is_atomic_with_tag_row(monkeypatch):
    """清洗与 tag 行删除同事务：删除后 tag 表无该行，且空串清洗置 None。"""
    monkeypatch.setenv("TIDY_ADMIN_USERNAMES", "*")
    admin_h, _ = make_user(_uniq("u2"))
    house_id = new_house(admin_h)
    space_id = new_space(admin_h, house_id, _uniq("sp2"))
    item_a = new_item(admin_h, house_id, space_id, _uniq("iA2"))
    _set_item_tags(item_a, "唯一标签")
    tag_id = _create_tag(admin_h, "唯一标签")

    r = client.delete(f"/api/tags/{tag_id}", headers=admin_h)
    assert r.status_code == 204, r.text

    with SessionLocal() as db:
        assert db.get(models.Tag, tag_id) is None, "tag 行应已删除"
    assert _get_item_tags(item_a) is None, "唯一标签移除后空串应置 None"


def test_attribute_used_count_and_delete(monkeypatch):
    """属性影响数服务端权威 count：item_attributes 表 distinct 物品数；删除后归零。"""
    monkeypatch.setenv("TIDY_ADMIN_USERNAMES", "*")
    admin_h, _ = make_user(_uniq("u3"))
    house_id = new_house(admin_h)
    space_id = new_space(admin_h, house_id, _uniq("sp3"))
    attr_id = _create_attribute(admin_h, _uniq("attr"))
    item_a = new_item(admin_h, house_id, space_id, _uniq("iA3"))
    new_item(admin_h, house_id, space_id, _uniq("iB3"))

    # 直插 ItemAttribute：a 一个值，b 无（验证 distinct 计数 = 1）
    with SessionLocal() as db:
        db.add(models.ItemAttribute(item_id=item_a, attribute_id=attr_id, value="v1"))
        db.commit()

    r = client.get("/api/attributes", headers=admin_h)
    assert r.status_code == 200, r.text
    hit = [x for x in r.json() if x["id"] == attr_id]
    assert hit, f"list_attributes 应包含新建属性 {attr_id}"
    assert hit[0]["used_count"] == 1, f"used_count 应为 1，实际 {hit[0]['used_count']}"

    # 未使用属性 used_count = 0（新建即 0）
    fresh_id = _create_attribute(admin_h, _uniq("attr0"))
    r0 = client.get("/api/attributes", headers=admin_h)
    hit0 = [x for x in r0.json() if x["id"] == fresh_id]
    assert hit0 and hit0[0]["used_count"] == 0, hit0

    # 删除属性 → item_attributes 表该 attribute_id 行清空（影响数归零）
    r = client.delete(f"/api/attributes/{attr_id}", headers=admin_h)
    assert r.status_code == 204, r.text
    with SessionLocal() as db:
        left = (
            db.query(models.ItemAttribute)
            .filter(models.ItemAttribute.attribute_id == attr_id)
            .count()
        )
        assert left == 0, f"删除后 item_attributes 应清空该属性，残留 {left}"
