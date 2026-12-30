# -*- coding: utf-8 -*-
"""v1.13.11 第 6 项（M-11）：备份导入语义收口（z57）。

覆盖：
- 备份包 manifest.schema_version 高于服务端备份格式版本 → 400「备份版本过新」；
  缺字段 / 非数字不拦（兼容旧包），等于当前版本放行。
- 同名字典（分类/二级分类/标签/属性）换 id 后导入：按**自然键**复用库里现存行，
  不再撞 name 唯一约束整包 500；物品与 item_attributes 的引用列被改写到复用后的
  真实 id（不留悬空引用）。
- 复用行**不覆盖**库里现值（描述/排序保持库里原值）。
- 正常 v5 包同 id 回导回归：全 reuse、created 全 0。
"""
import json
import uuid

from tests.collab_helpers import client, make_user, new_house, new_space

UNIQ = uuid.uuid4().hex[:8]


def _export(h: dict) -> dict:
    r = client.get("/api/export", headers=h)
    assert r.status_code == 200, r.text
    return json.loads(r.content)


def _remap_all_ids(manifest: dict) -> dict:
    """所有 id 换新 UUID：模拟「备份恢复到一台没有这些 id 的机器」。"""
    src = json.dumps(manifest, ensure_ascii=False)
    id_map = {}
    for table in manifest["tables"]:
        for row in manifest["tables"][table]:
            if row.get("id"):
                id_map[row["id"]] = uuid.uuid4().hex
    for old, new in id_map.items():
        src = src.replace(old, new)
    out = json.loads(src)
    # 通知是全局 dump，导入会污染其他用例 → 往返不验通知表
    out["tables"].pop("app_notifications", None)
    return out


def _post_import(h: dict, manifest: dict, dry_run: bool = False):
    body = (
        "z57.json",
        json.dumps(manifest, ensure_ascii=False).encode(),
        "application/json",
    )
    return client.post(
        f"/api/import?dry_run={'true' if dry_run else 'false'}",
        files={"file": body},
        headers=h,
    )


def _setup_dict_house() -> dict:
    """owner 名下：家庭/空间/物品 + 四个字典行（分类、二级分类、标签、属性）。

    物品挂分类 + 二级分类 + 一个属性值，保证导出包里有全部引用列。
    """
    s = uuid.uuid4().hex[:8]  # 分类/标签/属性 name 全局唯一，同后缀会撞「已存在」
    h, uid = make_user(f"z57_owner_{s}")
    house_id = new_house(h, f"字典家_{s}")
    space_id = new_space(h, house_id, "工具间")
    cat_name = f"工具_{s}"

    r = client.post(
        "/api/categories",
        json={"name": cat_name, "description": "库里描述", "sort_order": 7},
        headers=h,
    )
    assert r.status_code == 201, r.text
    cat_id = r.json()["id"]

    r = client.post(
        "/api/subcategories", json={"category_id": cat_id, "name": "电钻"}, headers=h
    )
    assert r.status_code == 201, r.text
    sub_id = r.json()["id"]

    r = client.post("/api/tags", json={"name": f"标签_{s}"}, headers=h)
    assert r.status_code == 201, r.text
    tag_id = r.json()["id"]

    r = client.post("/api/attributes", json={"name": f"品牌_{s}", "type": "text"}, headers=h)
    assert r.status_code == 201, r.text
    attr_id = r.json()["id"]

    # 属性绑到分类（category_attributes 复合主键，同样要吃重映射）
    r = client.put(
        f"/api/attributes/bind/{cat_id}",
        json={"category_id": cat_id, "attribute_ids": [attr_id]},
        headers=h,
    )
    assert r.status_code in (200, 204), r.text

    item_name = f"电钻物品_{s}"
    r = client.post(
        "/api/items",
        json={
            "house_id": house_id,
            "space_id": space_id,
            "name": item_name,
            "quantity": 2,
            "tracking_mode": "qty",
            "category_id": cat_id,
            "subcategory_id": sub_id,
        },
        headers=h,
    )
    assert r.status_code in (200, 201), r.text
    item_id = r.json()["id"]

    r = client.put(
        f"/api/items/{item_id}/attributes",
        json={"attributes": [{"attribute_id": attr_id, "value": "博世"}]},
        headers=h,
    )
    assert r.status_code == 200, r.text

    return {
        "h": h,
        "s": s,
        "cat_name": cat_name,
        "house_id": house_id,
        "space_id": space_id,
        "cat_id": cat_id,
        "sub_id": sub_id,
        "tag_id": tag_id,
        "attr_id": attr_id,
        "item_id": item_id,
        "item_name": item_name,
    }


def test_01_manifest_version_gate():
    """备份包格式版本高于服务端 → 400；缺字段/非数字放行（兼容旧包）。"""
    h, _ = make_user(f"z57_ver_{UNIQ}")

    # 过新：直接拒，不做任何行处理
    r = _post_import(h, {"schema_version": 6, "tables": {}})
    assert r.status_code == 400, r.text
    assert "备份版本过新" in r.json()["detail"], r.text

    # 等于当前版本 → 放行
    r = _post_import(h, {"schema_version": 5, "tables": {}}, dry_run=True)
    assert r.status_code == 200, r.text

    # 缺 schema_version（v1/v2 老包）→ 放行
    r = _post_import(h, {"tables": {}}, dry_run=True)
    assert r.status_code == 200, r.text

    # 非数字 → 不当作版本闸（交由后面的行级校验）
    r = _post_import(h, {"schema_version": "abc", "tables": {}}, dry_run=True)
    assert r.status_code == 200, r.text


def test_02_same_name_dicts_reused_and_refs_remapped():
    """换 id 后导入：同名字典复用库里行，物品/属性引用列改写到真实 id。"""
    d = _setup_dict_house()
    m = _remap_all_ids(_export(d["h"]))

    r = _post_import(d["h"], m)
    assert r.status_code == 200, r.text
    rep = r.json()

    # 包内字典名全部已在库 → 一条都不新建（旧实现在此撞 name 唯一约束整包 500）
    for t in ("categories", "tags", "attributes"):
        assert rep["created"][t] == 0, (t, rep["created"], rep)
        assert rep["reused"][t] == len(m["tables"][t]), (t, rep["reused"], rep)
    # 二级分类靠 (category_id, name) 自然键复用
    assert rep["created"]["subcategories"] == 0, rep["created"]
    assert rep["created"]["category_attributes"] == 0, rep["created"]

    # 新导入的物品：引用列必须指向库里现存字典行（不是包内那个已丢弃的 id）
    from app import models
    from app.database import SessionLocal

    pkg_items = [x for x in m["tables"]["items"] if x.get("name") == d["item_name"]]
    assert len(pkg_items) == 1, pkg_items
    new_item_id = pkg_items[0]["id"]
    with SessionLocal() as db:
        item = db.get(models.Item, new_item_id)
        assert item is not None, "物品未导入"
        assert item.category_id == d["cat_id"], (item.category_id, d["cat_id"])
        assert item.subcategory_id == d["sub_id"], (item.subcategory_id, d["sub_id"])
        attrs = (
            db.query(models.ItemAttribute)
            .filter(models.ItemAttribute.item_id == new_item_id)
            .all()
        )
        assert len(attrs) == 1, attrs
        assert attrs[0].attribute_id == d["attr_id"], (attrs[0].attribute_id, d["attr_id"])
        assert attrs[0].value == "博世", attrs[0].value
        # 字典表没有多出同名的第二行
        assert (
            db.query(models.Category)
            .filter(models.Category.name == d["cat_name"])
            .count()
            == 1
        )
        assert (
            db.query(models.Subcategory)
            .filter(
                models.Subcategory.category_id == d["cat_id"],
                models.Subcategory.name == "电钻",
            )
            .count()
            == 1
        )


def test_03_reused_dict_row_not_overwritten():
    """自然键命中只复用，不用包内值覆盖库里现值。"""
    d = _setup_dict_house()
    m = _remap_all_ids(_export(d["h"]))
    # 把包内分类行改成「另一台机器上的不同描述」
    for row in m["tables"]["categories"]:
        if row.get("name") == d["cat_name"]:
            row["description"] = "包内覆盖"
            row["sort_order"] = 99
    r = _post_import(d["h"], m)
    assert r.status_code == 200, r.text

    from app import models
    from app.database import SessionLocal

    with SessionLocal() as db:
        cat = db.get(models.Category, d["cat_id"])
        assert cat is not None
        assert cat.description == "库里描述", cat.description
        assert cat.sort_order == 7, cat.sort_order


def test_04_v5_package_reimport_all_reuse():
    """正常 v5 包同 id 回导：幂等，created 全 0、reused 等于包内行数。"""
    d = _setup_dict_house()
    m = _export(d["h"])
    m["tables"].pop("app_notifications", None)
    r = _post_import(d["h"], m)
    assert r.status_code == 200, r.text
    rep = r.json()
    for name in rep["created"]:
        assert rep["created"][name] == 0, (name, rep["created"][name], rep)
        assert rep["reused"][name] == rep["totals"][name], (
            name,
            rep["reused"][name],
            rep["totals"][name],
        )
