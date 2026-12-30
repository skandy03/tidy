# -*- coding: utf-8 -*-
"""v1.13.7 第 2 项（b）：默认家庭作用域收窄——只清当前用户所属家庭的 is_default。

覆盖：
1. 账号 A 新建默认家庭不清除账号 B 的默认标记；
2. A 在本人多家庭间切换默认只影响 A 的家庭；
3. 非成员 / 非 owner 设置默认仍 403 或 404。
"""
from tests.collab_helpers import add_member, client, make_user, new_house


def _houses_of(h) -> dict[str, bool]:
    r = client.get("/api/houses", headers=h)
    assert r.status_code == 200, r.text
    return {x["id"]: bool(x["is_default"]) for x in r.json()}


def test_default_house_scope_only_touches_own_houses():
    h_a, id_a = make_user("defscope_a")
    h_b, id_b = make_user("defscope_b")

    # A、B 各自创建默认家庭
    a1 = new_house(h_a, "A家一")
    r = client.put(f"/api/houses/{a1}", json={"name": "A家一", "is_default": True}, headers=h_a)
    assert r.status_code == 200 and r.json()["is_default"] is True
    b1 = new_house(h_b, "B家一")
    r = client.put(f"/api/houses/{b1}", json={"name": "B家一", "is_default": True}, headers=h_b)
    assert r.status_code == 200 and r.json()["is_default"] is True
    assert _houses_of(h_b).get(b1) is True

    # A 新建默认家庭 → 不清除 B 的默认标记
    r = client.post("/api/houses", json={"name": "A家二", "is_default": True}, headers=h_a)
    assert r.status_code == 201, r.text
    a2 = r.json()["id"]
    assert r.json()["is_default"] is True
    ha = _houses_of(h_a)
    assert ha.get(a2) is True and ha.get(a1) is False, ha
    assert _houses_of(h_b).get(b1) is True  # B 未被波及

    # A 在本人多家庭间 PUT 切换默认 → 仅 A 自家受影响
    r = client.put(f"/api/houses/{a1}", json={"name": "A家一", "is_default": True}, headers=h_a)
    assert r.status_code == 200 and r.json()["is_default"] is True
    ha = _houses_of(h_a)
    assert ha.get(a1) is True and ha.get(a2) is False, ha
    assert _houses_of(h_b).get(b1) is True

    # B 新建默认家庭 → 同样不动 A 的默认
    b2 = new_house(h_b, "B家二")
    r = client.put(f"/api/houses/{b2}", json={"name": "B家二", "is_default": True}, headers=h_b)
    assert r.status_code == 200
    hb = _houses_of(h_b)
    assert hb.get(b2) is True and hb.get(b1) is False, hb
    assert _houses_of(h_a).get(a1) is True
    assert id_a and id_b


def test_default_house_scope_non_owner_and_non_member():
    h_a, _ = make_user("defscope_c")
    h_other, id_other = make_user("defscope_d")
    h_viewer, id_viewer = make_user("defscope_e")

    # 非成员对他人家庭 PUT → 404（get_membership 先 404）
    h0 = new_house(h_other, "别人家")
    r = client.put(f"/api/houses/{h0}", json={"name": "偷偷改", "is_default": True}, headers=h_a)
    assert r.status_code == 404, r.text
    assert _houses_of(h_other).get(h0) is False

    # viewer 非 owner → 403
    add_member(h0, id_viewer, "viewer", "看客")
    r = client.put(f"/api/houses/{h0}", json={"name": "看客改", "is_default": True}, headers=h_viewer)
    assert r.status_code == 403, r.text
    assert _houses_of(h_other).get(h0) is False
    assert id_other
