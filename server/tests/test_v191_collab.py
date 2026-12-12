"""v1.9.1 协作三 P3 服务端测试。

覆盖：自助退出（成员名单消失/token 失效/动态快照）/ owner 转移密码二次确认（含无部分写入）/
成员自助改显示名（权限放宽）/ 两条动态摘要 / 跨家庭隔离。
会话内共享一个库，用户名加随机后缀避免冲突。
"""
import uuid

from fastapi.testclient import TestClient

from app import models
from app.database import SessionLocal
from app.main import app

client = TestClient(app)
client.__enter__()

_uniq = uuid.uuid4().hex[:8]


def _uname(base: str) -> str:
    return f"v191_{base}_{_uniq}"


def _user(username: str, password: str = "pass-123456", nickname: str | None = None):
    """幂等建用户（/register 仅系统首个用户可用，其余直接入库），返回 (token, uid)。"""
    from app.auth import hash_password
    with SessionLocal() as db:
        u = db.query(models.User).filter(models.User.username == username).first()
        if not u:
            u = models.User(username=username, hashed_password=hash_password(password), nickname=nickname)
            db.add(u)
            db.commit()
            db.refresh(u)
        uid = u.id
    token = _login(username, password)
    return token, uid


def _login(username: str, password: str) -> str:
    r = client.post("/api/auth/login", data={"username": username, "password": password})
    assert r.status_code == 200, r.text
    return r.json()["access_token"]


def _h(token: str) -> dict:
    return {"Authorization": f"Bearer {token}"}


def _create_house(token: str, name: str) -> str:
    r = client.post("/api/houses", json={"name": name}, headers=_h(token))
    assert r.status_code == 201, r.text
    return r.json()["id"]


def _uid(username: str) -> str:
    with SessionLocal() as db:
        return db.query(models.User).filter(models.User.username == username).first().id


def _add_member(house_id: str, uid: str, role: str = "editor", display_name: str | None = None) -> str:
    """直接插 membership（用户须已由 _user 建立；绕过邀请码，专注端点测试）。"""
    with SessionLocal() as db:
        db.add(models.HouseMembership(
            house_id=house_id, user_id=uid, role=role, display_name=display_name,
        ))
        db.commit()
    return uid


def _members(house_id: str, token: str) -> list:
    r = client.get(f"/api/houses/{house_id}/members", headers=_h(token))
    assert r.status_code == 200, r.text
    return r.json()


def _activity(house_id: str, token: str) -> list:
    r = client.get(f"/api/houses/{house_id}/activity", headers=_h(token))
    assert r.status_code == 200, r.text
    return r.json()


# ---------- 1. 自助退出 ----------

def test_01_member_leave_success_and_token_invalid():
    owner_t, _ = _user(_uname("owner1"))
    hid = _create_house(owner_t, "退出测试家庭")
    member_name = _uname("leaver1")
    member_t, member_uid = _user(member_name)
    _add_member(hid, member_uid, role="editor", display_name="小梅")

    r = client.post(f"/api/houses/{hid}/leave", headers=_h(member_t))
    assert r.status_code == 204, r.text
    # 成员名单消失
    assert member_name not in [m["username"] for m in _members(hid, owner_t)]
    # 本人旧 token 立即失效
    assert client.get(f"/api/houses/{hid}/members", headers=_h(member_t)).status_code == 401
    # 动态留痕：家庭显示名快照，不是 username
    acts = _activity(hid, owner_t)
    leave = [a for a in acts if a["action"] == "member_leave"]
    assert leave, acts
    assert "小梅" in leave[0]["summary"], leave[0]["summary"]
    assert leave[0]["target_name"] == "小梅"


def test_02_owner_cannot_leave():
    owner_t, _ = _user(_uname("owner2"))
    hid = _create_house(owner_t, "屋主不可退")
    r = client.post(f"/api/houses/{hid}/leave", headers=_h(owner_t))
    assert r.status_code == 400, r.text
    assert "转移屋主" in r.json()["detail"]


# ---------- 2. owner 转移密码确认 ----------

def test_03_transfer_wrong_password_no_partial_write():
    owner_name = _uname("owner3")
    owner_t, owner_uid = _user(owner_name, "right-password")
    hid = _create_house(owner_t, "错误密码转移")
    new_name = _uname("newowner3")
    _, new_uid = _user(new_name)
    _add_member(hid, new_uid, role="editor")

    r = client.post(
        f"/api/houses/{hid}/transfer-owner",
        json={"user_id": new_uid, "password": "wrong-password"},
        headers=_h(owner_t),
    )
    assert r.status_code == 403, r.text
    assert "密码错误" in r.json()["detail"]
    # 角色未变、token 未 bump、无动态
    members = {m["user_id"]: m for m in _members(hid, owner_t)}
    assert members[new_uid]["role"] == "editor"
    assert client.get(f"/api/houses/{hid}/members", headers=_h(owner_t)).status_code == 200
    assert not [a for a in _activity(hid, owner_t) if a["action"] == "owner_transfer"]


def test_04_transfer_empty_password_rejected():
    owner_t, _ = _user(_uname("owner4"), "pw4")
    hid = _create_house(owner_t, "空密码转移")
    new_name = _uname("newowner4")
    _, new_uid = _user(new_name)
    _add_member(hid, new_uid, role="editor")
    r = client.post(
        f"/api/houses/{hid}/transfer-owner",
        json={"user_id": new_uid, "password": ""},
        headers=_h(owner_t),
    )
    assert r.status_code == 403, r.text


def test_05_transfer_success_roles_and_double_token_bump():
    owner_name = _uname("owner5")
    owner_t, owner_uid = _user(owner_name, "pw-owner5")
    hid = _create_house(owner_t, "成功转移")
    new_name = _uname("newowner5")
    new_t, new_uid = _user(new_name, "pw-new5")
    _add_member(hid, new_uid, role="editor", display_name="新屋主")

    r = client.post(
        f"/api/houses/{hid}/transfer-owner",
        json={"user_id": new_uid, "password": "pw-owner5"},
        headers=_h(owner_t),
    )
    assert r.status_code == 200, r.text
    assert r.json()["role"] == "owner"
    # 双方旧 token 均失效（含操作者本人）
    assert client.get(f"/api/houses/{hid}/members", headers=_h(owner_t)).status_code == 401
    assert client.get(f"/api/houses/{hid}/members", headers=_h(new_t)).status_code == 401
    # 重新登录新屋主验证角色
    new_t2 = _login(new_name, "pw-new5")
    members = {m["user_id"]: m for m in _members(hid, new_t2)}
    assert members[new_uid]["role"] == "owner"
    assert members[owner_uid]["role"] == "editor"
    # 新屋主可邀请，旧屋主不可
    assert client.post(
        f"/api/houses/{hid}/invites",
        json={"role": "editor"}, headers=_h(new_t2),
    ).status_code == 201
    assert client.post(
        f"/api/houses/{hid}/invites",
        json={"role": "editor"}, headers=_h(owner_t),
    ).status_code == 401
    # 动态摘要
    acts = _activity(hid, new_t2)
    tr = [a for a in acts if a["action"] == "owner_transfer"]
    assert tr and "屋主由" in tr[0]["summary"] and "新屋主" in tr[0]["summary"], acts


def test_06_non_owner_cannot_transfer():
    owner_t, _ = _user(_uname("owner6"), "pw6")
    hid = _create_house(owner_t, "非屋主转移")
    editor_name = _uname("editor6")
    editor_t, editor_uid = _user(editor_name, "pw6e")
    _add_member(hid, editor_uid, role="editor")
    _, target_uid = _user(_uname("target6"))
    _add_member(hid, target_uid, role="editor")
    r = client.post(
        f"/api/houses/{hid}/transfer-owner",
        json={"user_id": target_uid, "password": "whatever"},
        headers=_h(editor_t),
    )
    assert r.status_code == 403, r.text
    assert "只有屋主" in r.json()["detail"]


# ---------- 3. 自助改显示名 ----------

def test_07_member_can_rename_self_owner_only_others():
    owner_t, owner_uid = _user(_uname("owner7"))
    hid = _create_house(owner_t, "显示名测试")
    member_name = _uname("member7")
    member_t, member_uid = _user(member_name)
    _add_member(hid, member_uid, role="editor")
    # 本人改自己显示名 → 200，且 token 不失效
    r = client.patch(
        f"/api/houses/{hid}/members/{member_uid}",
        json={"display_name": "妈妈"},
        headers=_h(member_t),
    )
    assert r.status_code == 200, r.text
    assert r.json()["display_name"] == "妈妈"
    assert client.get(f"/api/houses/{hid}/members", headers=_h(member_t)).status_code == 200
    # 改他人显示名 → 403
    r = client.patch(
        f"/api/houses/{hid}/members/{owner_uid}",
        json={"display_name": "越权"},
        headers=_h(member_t),
    )
    assert r.status_code == 403, r.text
    # 改自己角色仍被拒（self_rename 仅 display_name 分支）
    r = client.patch(
        f"/api/houses/{hid}/members/{member_uid}",
        json={"role": "viewer"},
        headers=_h(member_t),
    )
    assert r.status_code == 403, r.text
    # owner 改他人显示名 → 200
    r = client.patch(
        f"/api/houses/{hid}/members/{member_uid}",
        json={"display_name": "老大"},
        headers=_h(owner_t),
    )
    assert r.status_code == 200, r.text
    assert r.json()["display_name"] == "老大"


# ---------- 4. 跨家庭隔离 ----------

def test_08_cross_house_isolation():
    owner_t, _ = _user(_uname("owner8"), "pw8")
    h1 = _create_house(owner_t, "家庭A")
    h2 = _create_house(owner_t, "家庭B")
    other_name = _uname("other8")
    other_t, other_uid = _user(other_name, "pw8o")
    _add_member(h2, other_uid, role="editor")
    # 在 A 家庭 endpoint 上操作 B 家庭的 member → 404（目标不属于 A）
    r = client.patch(
        f"/api/houses/{h1}/members/{other_uid}",
        json={"display_name": "串门"},
        headers=_h(owner_t),
    )
    assert r.status_code == 404, r.text
    # 非 A 成员在 A 上退出 → membership 不存在 → 404
    r = client.post(f"/api/houses/{h1}/leave", headers=_h(other_t))
    assert r.status_code == 404, r.text
