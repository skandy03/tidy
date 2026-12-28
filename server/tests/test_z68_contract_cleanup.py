# -*- coding: utf-8 -*-
"""v1.13.12 第 13 项：契约清理（§三-D.2/3/4）。

- 三类 type 白名单：space.type / attribute.type / notification.type 非法值一律 422；
  特殊空间类型仍由路由以 400「不能手动创建特殊空间」拒绝（语义不变）。
- 兼容端点契约不回归：对账后无删除型死端点，历史 / 内部端点保持原 method+path。
- 家庭动态删除端点（v1.13.6）可用：屋主 all=true 全清返回 deleted 计数。
"""
import uuid
import warnings

from app import models, schemas
from app.main import app
from tests.collab_helpers import add_member, client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z68-{prefix}-{uuid.uuid4().hex[:8]}"


def _setup(tag: str):
    owner_h, _owner_id = make_user(_tag(tag + "-o"))
    house = new_house(owner_h, _tag("H"))
    return owner_h, house


def test_01_space_type_whitelist():
    h, house = _setup("space")
    # 合法：三种常规类型
    for t in ("room", "container", "sub_container"):
        r = client.post(
            "/api/spaces", json={"house_id": house, "name": _tag(t), "type": t}, headers=h
        )
        assert r.status_code == 201, (t, r.text)
        assert r.json()["type"] == t
    # 缺省仍是 container
    r = client.post("/api/spaces", json={"house_id": house, "name": _tag("d")}, headers=h)
    assert r.status_code == 201, r.text
    assert r.json()["type"] == "container"
    # 非法：422（白名单在 Pydantic 层）
    r = client.post(
        "/api/spaces", json={"house_id": house, "name": _tag("bad"), "type": "spaceship"}, headers=h
    )
    assert r.status_code == 422, r.text
    # 特殊类型：仍走 400 业务文案（不是 422）
    r = client.post(
        "/api/spaces", json={"house_id": house, "name": _tag("sp"), "type": "trash"}, headers=h
    )
    assert r.status_code == 400, r.text
    assert r.json()["detail"] == "不能手动创建特殊空间"
    # PUT 同样白名单
    room = client.post(
        "/api/spaces", json={"house_id": house, "name": _tag("r"), "type": "room"}, headers=h
    ).json()["id"]
    r = client.put(
        f"/api/spaces/{room}", json={"house_id": house, "name": "x", "type": "box"}, headers=h
    )
    assert r.status_code == 422, r.text


def test_02_attribute_type_whitelist():
    h, _house = _setup("attr")
    for t in ("text", "number", "date", "select", "multi_select", "duration", "link"):
        r = client.post("/api/attributes", json={"name": _tag(t), "type": t}, headers=h)
        assert r.status_code == 201, (t, r.text)
        assert r.json()["type"] == t
    # 缺省 text
    r = client.post("/api/attributes", json={"name": _tag("d")}, headers=h)
    assert r.status_code == 201, r.text
    assert r.json()["type"] == "text"
    # 非法 422
    r = client.post("/api/attributes", json={"name": _tag("bad"), "type": "widget"}, headers=h)
    assert r.status_code == 422, r.text
    # PUT 同样白名单
    aid = client.post("/api/attributes", json={"name": _tag("up")}, headers=h).json()["id"]
    r = client.put(f"/api/attributes/{aid}", json={"name": _tag("up"), "type": "widget"}, headers=h)
    assert r.status_code == 422, r.text


def test_03_notification_type_whitelist():
    h, house = _setup("notif")
    room = new_space(h, house, _tag("r"))
    item = new_item(h, house, room, _tag("i"))
    for t in ("expire", "low_stock", "update", "loan_due"):
        r = client.post(
            "/api/notifications",
            json={"title": _tag("t"), "body": "b", "type": t, "item_id": item},
            headers=h,
        )
        assert r.status_code == 201, (t, r.text)
    r = client.post(
        "/api/notifications", json={"title": _tag("t"), "body": "b", "type": "hack"}, headers=h
    )
    assert r.status_code == 422, r.text


def test_04_type_whitelists_match_models():
    # 白名单与模型常量互为镜像，避免两处漂移
    assert set(schemas.SpaceType.__args__) == set(models.Space.REGULAR_TYPES) | set(
        models.Space.SPECIAL_TYPES
    )
    assert set(schemas.AttributeType.__args__) == {
        "text",
        "number",
        "date",
        "select",
        "multi_select",
        "duration",
        "link",
    }
    assert set(schemas.NotificationType.__args__) == {
        "expire",
        "low_stock",
        "update",
        "loan_due",
        # v1.13.14 第 9 项：保修 / 周期维护到期提醒（客户端排程，服务端只收白名单）
        "warranty_due",
        "maintenance_due",
    }


def test_05_compat_routes_kept():
    # 全量对账后无删除型死端点；以下历史 / 内部端点保持原 method+path，不回归。
    # 新版 FastAPI 的 app.routes 存的是 _IncludedRouter（无 path/methods），故走 OpenAPI 路径表。
    with warnings.catch_warnings():
        # FastAPI 生成 OpenAPI 时对 /api/health 的 GET/HEAD 重复 operationId 会告警，忽略
        warnings.simplefilter("ignore")
        paths = app.openapi()["paths"]
    expected = [
        ("post", "/api/houses/join"),
        ("post", "/api/houses/{house_id}/leave"),
        ("delete", "/api/houses/{house_id}/activity"),
        ("get", "/api/books/search"),
        ("get", "/api/images/original/{filename}"),
        ("post", "/api/items/{item_id}/quantity"),
        ("put", "/api/items/{item_id}/attributes"),
    ]
    for method, path in expected:
        assert method in paths.get(path, {}), (method, path)
    # 文档已按实现订正：join / leave 不再带 house_id 路径参数
    assert "/api/houses/{house_id}/join" not in paths


def test_06_house_activity_delete_endpoint():
    h, house = _setup("act")
    room = new_space(h, house, _tag("r"))
    new_item(h, house, room, _tag("i"))
    logs = client.get(f"/api/houses/{house}/activity", headers=h).json()
    assert logs, "新建物品应留痕家庭动态"
    r = client.request(
        "DELETE", f"/api/houses/{house}/activity", json={"ids": [logs[0]["id"]]}, headers=h
    )
    assert r.status_code == 200, r.text
    assert r.json()["deleted"] == 1
    r = client.request(
        "DELETE", f"/api/houses/{house}/activity", json={"all": True}, headers=h
    )
    assert r.status_code == 200, r.text
    assert r.json()["deleted"] >= 1
    assert client.get(f"/api/houses/{house}/activity", headers=h).json() == []
    # 既不给 all 也不给 ids → 400
    r = client.request("DELETE", f"/api/houses/{house}/activity", json={}, headers=h)
    assert r.status_code == 400, r.text
    # 非屋主 → 403
    editor_h, editor_id = make_user(_tag("ed"))
    add_member(house, editor_id, "editor")
    r = client.request(
        "DELETE", f"/api/houses/{house}/activity", json={"all": True}, headers=editor_h
    )
    assert r.status_code == 403, r.text
    assert r.json()["detail"] == "只有屋主可以删除家庭动态"
