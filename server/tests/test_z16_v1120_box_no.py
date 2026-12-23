# -*- coding: utf-8 -*-
"""v1.12.0 批次 D-2：POST /api/spaces/{id}/box-no 搬家箱号生成端点。

覆盖：幂等、格式（BX-XXXX）、editor 可生成、viewer 403、非成员 404、
未标记 is_box=false 400、同家庭 20 个不重复、跨家庭同名箱号允许（无唯一索引）。
"""
from app import models
from app.database import SessionLocal
from app.routers.codes import CODE_ALPHABET
from tests.collab_helpers import add_member, client, make_user, new_house, new_space


def _mark_box(h, space_id, *, house_id, name="箱"):
    r = client.put(
        f"/api/spaces/{space_id}",
        json={
            "house_id": house_id, "name": name, "type": "container",
            "is_box": True,
        },
        headers=h,
    )
    assert r.status_code == 200, r.text


def test_box_no_generate_idempotent_and_format():
    """生成 BX-XXXX（复用 Crockford 字母表），再次调用原样返回。"""
    h, _uid = make_user("v1120_boxno_owner")
    house_id = new_house(h, "箱号幂等")
    space_id = new_space(h, house_id, "搬家箱1", type="container")
    _mark_box(h, space_id, house_id=house_id)

    r = client.post(f"/api/spaces/{space_id}/box-no", json={}, headers=h)
    assert r.status_code == 200, r.text
    code = r.json()["box_no"]
    assert code.startswith("BX-") and len(code) == 7
    assert all(c in CODE_ALPHABET for c in code[3:])

    r2 = client.post(f"/api/spaces/{space_id}/box-no", json={}, headers=h)
    assert r2.status_code == 200, r2.text
    assert r2.json()["box_no"] == code

    spaces = client.get("/api/spaces?house_id=" + house_id, headers=h).json()
    row = next(s for s in spaces if s["id"] == space_id)
    assert row["is_box"] is True and row["box_no"] == code


def test_box_no_permission_and_guard():
    """is_box=false 400；viewer 403；非成员 404；editor 200。"""
    h_owner, owner_id = make_user("v1120_boxno_gate_owner")
    h_viewer, viewer_id = make_user("v1120_boxno_gate_viewer")
    h_editor, editor_id = make_user("v1120_boxno_gate_editor")
    h_other, _ = make_user("v1120_boxno_gate_other")

    house_id = new_house(h_owner, "权限箱号")
    space_id = new_space(h_owner, house_id, "待标箱", type="container")
    add_member(house_id, viewer_id, "viewer", "只读")
    add_member(house_id, editor_id, "editor", "编辑")

    # 未标记搬家箱 → 400
    r = client.post(f"/api/spaces/{space_id}/box-no", json={}, headers=h_owner)
    assert r.status_code == 400, r.text

    _mark_box(h_owner, space_id, house_id=house_id)

    assert client.post(f"/api/spaces/{space_id}/box-no", json={}, headers=h_viewer).status_code == 403
    assert client.post(f"/api/spaces/{space_id}/box-no", json={}, headers=h_other).status_code == 404
    r2 = client.post(f"/api/spaces/{space_id}/box-no", json={}, headers=h_editor)
    assert r2.status_code == 200, r2.text
    assert r2.json()["box_no"].startswith("BX-")


def test_box_no_unique_within_house_and_tolerates_cross_house():
    """同家庭连造 20 个箱号互不重复；跨家庭硬设同号不报错（无唯一索引）。"""
    h, _uid = make_user("v1120_boxno_many")
    house_id = new_house(h, "20箱")
    codes = []
    for i in range(20):
        sid = new_space(h, house_id, f"箱{i}", type="container")
        _mark_box(h, sid, house_id=house_id, name=f"箱{i}")
        r = client.post(f"/api/spaces/{sid}/box-no", json={}, headers=h)
        assert r.status_code == 200, r.text
        codes.append(r.json()["box_no"])
    assert len(set(codes)) == 20, codes

    # 跨家庭相同 box_no：软避让、不建唯一约束，PUT 直接成功
    house_b = new_house(h, "另一家")
    sid_b = new_space(h, house_b, "他家箱", type="container")
    r = client.put(
        f"/api/spaces/{sid_b}",
        json={
            "house_id": house_b, "name": "他家箱", "type": "container",
            "is_box": True, "box_no": codes[0],
        },
        headers=h,
    )
    assert r.status_code == 200, r.text
    with SessionLocal() as db:
        assert db.get(models.Space, sid_b).box_no == codes[0]
