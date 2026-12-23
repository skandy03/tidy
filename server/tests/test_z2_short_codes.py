"""v5 扫码短码：bind-code 发码/绑码 + resolve-code 解析（计划 A5）。

覆盖：空 body 服务端发码 / 幂等重绑 / 自定义码冲突 400 / 非法字符集 400 /
跨家庭同码允许 / resolve 命中 space+item / 未绑定返回 type=null /
resolve 按「当前用户成员的家庭」过滤（v1.13.0 A：补第三方家庭负向断言）。
"""
import uuid

from fastapi.testclient import TestClient

from app.main import app
from app.routers.codes import CODE_ALPHABET

client = TestClient(app)
client.__enter__()


def _setup():
    """注册或登录拿 token（test_smoke 可能已注册过 admin）。"""
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post(
            "/api/auth/login",
            data={"username": "admin", "password": "pass-123456"},
        )
        assert r.status_code == 200, r.text
    tok = r.json()["access_token"]
    return {"Authorization": f"Bearer {tok}"}


def _mk_space(h, house_id, name):
    r = client.post(
        "/api/spaces", json={"house_id": house_id, "name": name, "type": "room"}, headers=h
    )
    assert r.status_code == 201, r.text
    return r.json()


def _mk_item(h, house_id, space_id, name):
    r = client.post(
        "/api/items",
        json={"house_id": house_id, "space_id": space_id, "name": name, "quantity": 1},
        headers=h,
    )
    assert r.status_code == 201, r.text
    return r.json()


def test_bind_generates_code_and_resolve_hits():
    h = _setup()
    home = client.post("/api/houses", json={"name": "短码发码家"}, headers=h).json()
    room = _mk_space(h, home["id"], "客厅")

    # 空 body 发码：4 位合法字符集
    r = client.post(f"/api/spaces/{room['id']}/bind-code", headers=h)
    assert r.status_code == 200, r.text
    code = r.json()["code"]
    assert len(code) == 4, code
    assert all(c in CODE_ALPHABET for c in code), code

    # resolve-code 命中空间
    r = client.get(f"/api/resolve-code/{code}", headers=h)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["type"] == "space", body
    assert body["id"] == room["id"], body
    assert body["house_id"] == home["id"], body

    # 幂等重绑（空 body）：返回同一个码，不换新码
    r = client.post(f"/api/spaces/{room['id']}/bind-code", headers=h)
    assert r.status_code == 200
    assert r.json()["code"] == code

    # SpaceOut 暴露 short_code；ItemIn 不接受 short_code（防伪造）
    spaces = {s["id"]: s for s in client.get("/api/spaces", headers=h).json()}
    assert spaces[room["id"]]["short_code"] == code

    # 物品同家庭发码：不与空间码冲突
    item = _mk_item(h, home["id"], room["id"], "遥控器")
    r = client.post(f"/api/items/{item['id']}/bind-code", headers=h)
    assert r.status_code == 200, r.text
    item_code = r.json()["code"]
    assert item_code != code
    r = client.get(f"/api/resolve-code/{item_code}", headers=h)
    assert r.json()["type"] == "item"
    assert r.json()["id"] == item["id"]


def test_bind_custom_code_conflict_and_invalid():
    h = _setup()
    home = client.post("/api/houses", json={"name": "短码冲突家"}, headers=h).json()
    room = _mk_space(h, home["id"], "书房")
    room2 = _mk_space(h, home["id"], "卧室")

    # 自定义码绑定成功
    r = client.post(f"/api/spaces/{room['id']}/bind-code", json={"code": "AB2C"}, headers=h)
    assert r.status_code == 200, r.text
    assert r.json()["code"] == "AB2C"

    # 同家庭其他空间绑同一个码 → 400 已被占用
    r = client.post(f"/api/spaces/{room2['id']}/bind-code", json={"code": "ab2c"}, headers=h)
    assert r.status_code == 400, r.text
    assert "占用" in r.json()["detail"]

    # 非法字符集（0/O/1/I/L/U）与错误长度 → 400
    for bad in ("0O1I", "AB2", "ABCDE"):
        r = client.post(f"/api/spaces/{room2['id']}/bind-code", json={"code": bad}, headers=h)
        assert r.status_code == 400, (bad, r.text)
        assert "非法" in r.json()["detail"]

    # 同空间重绑自己的码 = 幂等；换成新码后旧码释放（resolve 不再命中旧码）
    r = client.post(f"/api/spaces/{room['id']}/bind-code", json={"code": "AB2C"}, headers=h)
    assert r.status_code == 200 and r.json()["code"] == "AB2C"
    r = client.post(f"/api/spaces/{room['id']}/bind-code", json={"code": "VW9X"}, headers=h)
    assert r.status_code == 200 and r.json()["code"] == "VW9X"
    assert client.get("/api/resolve-code/AB2C", headers=h).json()["type"] is None


def test_resolve_unknown_and_cross_house_same_code():
    h = _setup()
    home_a = client.post("/api/houses", json={"name": "短码跨家A"}, headers=h).json()
    home_b = client.post("/api/houses", json={"name": "短码跨家B"}, headers=h).json()
    room_a = _mk_space(h, home_a["id"], "A客厅")
    room_b = _mk_space(h, home_b["id"], "B客厅")

    # 未绑定/格式不对：返回 {"type": null}，不 404
    for probe in ("ZZZZ", "0O1I", "TOOLONG"):
        r = client.get(f"/api/resolve-code/{probe}", headers=h)
        assert r.status_code == 200, (probe, r.text)
        assert r.json()["type"] is None, probe

    # 跨家庭同码允许：两个家庭各自绑 "Q7X3" 都成功
    for room in (room_a, room_b):
        r = client.post(f"/api/spaces/{room['id']}/bind-code", json={"code": "Q7X3"}, headers=h)
        assert r.status_code == 200, (room["name"], r.text)

    r = client.get("/api/resolve-code/Q7X3", headers=h)
    assert r.status_code == 200
    # 命中其一（v6+ 服务端按「当前用户成员的家庭」过滤；此用户两家庭都是成员，故两可）
    assert r.json()["type"] == "space"
    # v1.7.25 D-1：resolve 必须回传命中对象的 house_id，客户端据此与当前家庭比对，
    # 拒绝跨家庭打开详情。过滤生效路径见 test_resolve_excludes_non_member_house。
    assert r.json()["house_id"] in (home_a["id"], home_b["id"]), r.json()


def test_resolve_excludes_non_member_house():
    """v1.13.0 A：resolve 只返回「当前用户成员家庭」的短码对象（codes.py:191-216 过滤）。

    首用户注册制下单管理员拥有全部家庭，故第三方家庭无法由另一 owner 构造；
    负向路径改为：user2 经邀请**只**加入 home_b，home_a 绑 "F4RT" 而 home_b 不绑，
    则 user2 解析 F4RT 必须返回 type=null（home_a 的码不得穿透）。
    """
    h = _setup()
    home_a = client.post("/api/houses", json={"name": "过滤家A"}, headers=h).json()
    home_b = client.post("/api/houses", json={"name": "过滤家B"}, headers=h).json()
    room_a = _mk_space(h, home_a["id"], "A厅")
    r = client.post(f"/api/spaces/{room_a['id']}/bind-code", json={"code": "F4RT"}, headers=h)
    assert r.status_code == 200, r.text

    inv = client.post(f"/api/houses/{home_b['id']}/invites", json={"role": "editor"}, headers=h)
    assert inv.status_code == 201, inv.text
    code = inv.json()["code"]
    u2 = "flt_" + uuid.uuid4().hex[:8]
    j = client.post(
        "/api/auth/join",
        json={"invite_code": code, "username": u2, "password": "pass-123456"},
    )
    assert j.status_code == 201, j.text
    h2h = {"Authorization": f"Bearer {j.json()['access_token']}"}

    # 同码存在性：同一用户解析应命中 home_a（正向对照）
    r = client.get("/api/resolve-code/F4RT", headers=h)
    assert r.json()["house_id"] == home_a["id"], r.json()
    # user2 仅属 home_b：home_a 的码不得穿透
    r = client.get("/api/resolve-code/F4RT", headers=h2h)
    assert r.status_code == 200
    assert r.json()["type"] is None, r.json()


def test_bind_code_object_404():
    h = _setup()
    r = client.post("/api/spaces/no-such-space/bind-code", headers=h)
    assert r.status_code == 404, r.text
    r = client.post("/api/items/no-such-item/bind-code", headers=h)
    assert r.status_code == 404, r.text
