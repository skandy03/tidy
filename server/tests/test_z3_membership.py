"""v6 家庭共享协作测试（计划 4.6 十一组断言）。

覆盖：join 全流程 / 并发占码 / 权限矩阵 / list_houses 过滤 / token_version 撤销 /
4 位码限速（可注入 clock）/ 家庭动态与清理 / 游标分页 / 日志失败不阻断 /
复原闭环（CAS）/ v5→v6 迁移回放。
"""
import json
import os
import sqlite3
import tempfile
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine

from app import models
from app.database import SessionLocal
from app.main import app
from app.rate_limit import invite_limiter

client = TestClient(app)
client.__enter__()

# 会话内共享一个库：每个用例的用户名必须全局唯一
_uniq = uuid.uuid4().hex[:8]


@pytest.fixture(autouse=True)
def _reset_limiter():
    """限速器按测试隔离（IP 是共享的 testclient，不隔离会互相误伤）。"""
    invite_limiter.reset()
    yield
    invite_limiter.reset()


def _now():
    return datetime.now(timezone.utc).replace(tzinfo=None)


def _admin_headers() -> dict:
    r = client.post("/api/auth/register", json={"username": "admin", "password": "pass-123456"})
    if r.status_code != 201:
        r = client.post("/api/auth/login", data={"username": "admin", "password": "pass-123456"})
    assert r.status_code in (200, 201), r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def _admin_id() -> str:
    with SessionLocal() as db:
        return db.query(models.User).filter(models.User.username == "admin").first().id


def _make_invite(house_id: str, role: str = "editor", hours: float = 72, max_uses: int = 1,
                 revoked: bool = False, code: str | None = None) -> str:
    import secrets
    from app.routers.codes import CODE_ALPHABET
    with SessionLocal() as db:
        inv = models.HouseInvite(
            code=code or "".join(secrets.choice(CODE_ALPHABET) for _ in range(4)),
            house_id=house_id,
            role=role,
            expires_at=_now() + timedelta(hours=hours),
            max_uses=max_uses,
            created_by=_admin_id(),
            revoked=revoked,
        )
        db.add(inv)
        db.commit()
        return inv.code


def _join_with(code: str, username: str, password: str = "pass-123456", nickname: str | None = None):
    return client.post(
        "/api/auth/join",
        json={"invite_code": code, "username": username, "password": password,
              "nickname": nickname},
    )


# ---------- 1. status 判定 + join 注册全流程 ----------

def test_01_status_and_join_full_flow():
    _admin_headers()  # 确保系统已初始化（单独运行本用例时库是空的）
    r = client.get("/api/auth/status")
    assert r.status_code == 200
    assert r.json()["initialized"] is True

    h = _admin_headers()
    house = client.post("/api/houses", json={"name": "共享之家"}, headers=h).json()

    # 有效码：注册即登录
    code = _make_invite(house["id"], role="editor")
    r = _join_with(code, f"member1_{_uniq}", nickname="妈妈")
    assert r.status_code == 201, r.text
    mh = {"Authorization": f"Bearer {r.json()['access_token']}"}

    # 加入后即可见家庭，角色 editor，成员数 2
    houses = client.get("/api/houses", headers=mh).json()
    target = [x for x in houses if x["id"] == house["id"]]
    assert len(target) == 1
    assert target[0]["my_role"] == "editor"
    assert target[0]["member_count"] == 2
    assert len(target[0]["member_avatars"]) == 2

    # 用户名冲突
    code2 = _make_invite(house["id"])
    r = _join_with(code2, "admin")  # 故意冲突
    assert r.status_code == 400
    assert "用户名" in r.json()["detail"]

    # 过期码 / 撤销码 / 用完码 → 统一失败文案（v1.13.12 第 1 项：不再区分原因，消除存在性预言机）
    from app.services.invites import INVITE_FAIL_DETAIL
    r = _join_with(_make_invite(house["id"], hours=-1), f"ghost1_{_uniq}")
    assert r.status_code == 400 and r.json()["detail"] == INVITE_FAIL_DETAIL
    r = _join_with(_make_invite(house["id"], revoked=True), f"ghost2_{_uniq}")
    assert r.status_code == 400 and r.json()["detail"] == INVITE_FAIL_DETAIL
    used_code = _make_invite(house["id"])
    assert _join_with(used_code, f"ghost3_{_uniq}").status_code == 201
    r = _join_with(used_code, f"ghost4_{_uniq}")
    assert r.status_code == 400 and r.json()["detail"] == INVITE_FAIL_DETAIL

    # 已登录用户凭码加入（验收 14）：不新建账号——member1 凭码加入屋主的第二个家庭
    house2 = client.post("/api/houses", json={"name": "第二家庭"}, headers=h).json()
    code3 = _make_invite(house2["id"], role="viewer")
    r = client.post("/api/houses/join", json={"invite_code": code3}, headers=mh)
    assert r.status_code == 200, r.text
    assert r.json()["my_role"] == "viewer"
    # 同一家庭重复加入 → 明确报错
    code4 = _make_invite(house2["id"])
    r = client.post("/api/houses/join", json={"invite_code": code4}, headers=mh)
    assert r.status_code == 400 and "已经" in r.json()["detail"]

    # 已有账号走 join 注册（而非凭码加入）→ 指路 houses/join
    code5 = _make_invite(house["id"])
    r = _join_with(code5, f"member1_{_uniq}")
    assert r.status_code == 400 and "凭码加入" in r.json()["detail"]


def test_02_concurrent_join_single_use_code():
    """max_uses=1 的码只能成功一次（顺序双击 + 条件 UPDATE 原子性）。"""
    h = _admin_headers()
    house = client.post("/api/houses", json={"name": "并发之家"}, headers=h).json()
    code = _make_invite(house["id"], max_uses=1)
    assert _join_with(code, f"cuser1_{_uniq}").status_code == 201
    r = _join_with(code, f"cuser2_{_uniq}")
    from app.services.invites import INVITE_FAIL_DETAIL
    assert r.status_code == 400 and r.json()["detail"] == INVITE_FAIL_DETAIL


# ---------- 2. 权限矩阵 ----------

def _setup_family():
    import uuid as _u
    tag = _u.uuid4().hex[:8]
    h = _admin_headers()
    house = client.post("/api/houses", json={"name": "权限之家" + tag}, headers=h).json()
    room = client.post(
        "/api/spaces", json={"house_id": house["id"], "name": "厨房", "type": "room"},
        headers=h,
    ).json()
    editor_code = _make_invite(house["id"], role="editor")
    viewer_code = _make_invite(house["id"], role="viewer")
    r = _join_with(editor_code, f"editor_user_{tag}", nickname="妈妈")
    eh = {"Authorization": f"Bearer {r.json()['access_token']}"}
    r = _join_with(viewer_code, f"viewer_user_{tag}", nickname="妹妹")
    vh = {"Authorization": f"Bearer {r.json()['access_token']}"}
    return h, eh, vh, house, room


def test_03_permission_matrix():
    h, eh, vh, house, room = _setup_family()
    hid = house["id"]

    # viewer 读 → 200
    assert client.get(f"/api/items?house_id={hid}", headers=vh).status_code == 200
    assert client.get(f"/api/spaces?house_id={hid}", headers=vh).status_code == 200
    assert client.get(f"/api/houses/{hid}/members", headers=vh).status_code == 200
    assert client.get(f"/api/houses/{hid}/activity", headers=vh).status_code == 200
    # viewer 写 → 403
    assert client.post(
        "/api/items", json={"house_id": hid, "space_id": room["id"], "name": "偷写"},
        headers=vh,
    ).status_code == 403
    assert client.post(
        f"/api/spaces", json={"house_id": hid, "name": "偷建", "type": "room"}, headers=vh,
    ).status_code == 403
    # viewer 导出/维护 → 403（决策 4 破口收口）
    assert client.get("/api/export", headers=vh).status_code == 403
    assert client.post("/api/import?dry_run=true", files={"file": ("e.json", b"{}", "application/json")},
                       headers=vh).status_code == 403
    assert client.get("/api/maintenance/image-gc/preview", headers=vh).status_code == 403
    # viewer 管理成员/生成邀请 → 403
    assert client.get(f"/api/houses/{hid}/invites", headers=vh).status_code == 403
    assert client.post(
        f"/api/houses/{hid}/invites", json={"role": "viewer"}, headers=vh,
    ).status_code == 403
    # editor 写 → 200；管理成员/删家庭 → 403
    assert client.post(
        "/api/items", json={"house_id": hid, "space_id": room["id"], "name": "正常品"},
        headers=eh,
    ).status_code == 201
    assert client.get(f"/api/houses/{hid}/invites", headers=eh).status_code == 403
    assert client.patch(
        f"/api/houses/{hid}/members/{_admin_id()}", json={"role": "viewer"}, headers=eh,
    ).status_code == 403
    assert client.delete(f"/api/houses/{hid}", headers=eh).status_code == 403
    assert client.put(f"/api/houses/{hid}", json={"name": "改名"}, headers=eh).status_code == 403

    # 非成员读 house → 404（不透露存在性）
    r = client.get("/api/houses", headers=vh).json()
    other = client.post("/api/houses", json={"name": "别人家"}, headers=h).json()
    assert client.get(f"/api/houses/{other['id']}", headers=vh).status_code == 404
    assert client.get(f"/api/items?house_id={other['id']}", headers=vh).status_code == 404


def test_04_list_houses_membership_scoped_and_create_house_visible():
    """list_houses 只见自己的家庭；create_house 即插 owner membership（防隐形家庭）。"""
    h = _admin_headers()
    hid1 = client.post("/api/houses", json={"name": "A的家"}, headers=h).json()["id"]
    hid2 = client.post("/api/houses", json={"name": "A的第二个家"}, headers=h).json()["id"]

    code = _make_invite(hid1, role="editor")
    r = _join_with(code, "scoped_user")
    sh = {"Authorization": f"Bearer {r.json()['access_token']}"}

    names = [x["name"] for x in client.get("/api/houses", headers=sh).json()]
    assert "A的家" in names and "A的第二个家" not in names

    # 成员自建家庭 → 自己是屋主且立即可见（验收 13）
    r = client.post("/api/houses", json={"name": "成员自己的家"}, headers=sh)
    assert r.status_code == 201
    assert r.json()["my_role"] == "owner"
    assert r.json()["member_count"] == 1
    names = [x["name"] for x in client.get("/api/houses", headers=sh).json()]
    assert "成员自己的家" in names


# ---------- 3. token_version 撤销 ----------

def test_05_token_invalidation_on_role_change_and_removal():
    h = _admin_headers()
    house = client.post("/api/houses", json={"name": "撤销之家"}, headers=h).json()
    hid = house["id"]

    code = _make_invite(hid, role="editor")
    r = _join_with(code, f"victim1_{_uniq}")
    tok1 = r.json()["access_token"]
    th = {"Authorization": f"Bearer {tok1}"}
    assert client.get("/api/auth/me", headers=th).status_code == 200

    # 降级 → 旧 token 立即 401"权限已变更"（决策 4-A）
    uid = client.get(f"/api/houses/{hid}/members", headers=h).json()
    victim_uid = next(m["user_id"] for m in uid if m["username"].startswith("victim1_"))
    r = client.patch(f"/api/houses/{hid}/members/{victim_uid}", json={"role": "viewer"}, headers=h)
    assert r.status_code == 200
    r = client.get("/api/auth/me", headers=th)
    assert r.status_code == 401 and "权限已变更" in r.json()["detail"]

    # 重新登录 → 新 token 可用
    r = client.post("/api/auth/login", data={"username": f"victim1_{_uniq}", "password": "pass-123456"})
    tok2 = r.json()["access_token"]
    assert client.get("/api/auth/me", headers={"Authorization": f"Bearer {tok2}"}).status_code == 200

    # 移除 → 新 token 也立即 401
    r = client.delete(f"/api/houses/{hid}/members/{victim_uid}", headers=h)
    assert r.status_code == 204
    r = client.get("/api/auth/me", headers={"Authorization": f"Bearer {tok2}"})
    assert r.status_code == 401 and "权限已变更" in r.json()["detail"]
    # 被移除者看不到家庭了
    r = client.post("/api/auth/login", data={"username": f"victim1_{_uniq}", "password": "pass-123456"})
    th2 = {"Authorization": f"Bearer {r.json()['access_token']}"}
    assert client.get(f"/api/houses/{hid}", headers=th2).status_code == 404

    # owner 不能降级/移除自己
    admin_uid = _admin_id()
    assert client.patch(
        f"/api/houses/{hid}/members/{admin_uid}", json={"role": "viewer"}, headers=h,
    ).status_code == 400
    assert client.delete(f"/api/houses/{hid}/members/{admin_uid}", headers=h).status_code == 400


# ---------- 4. 4 位码生成查重与限速 ----------

def test_06_invite_code_rules():
    h = _admin_headers()
    house = client.post("/api/houses", json={"name": "发码之家"}, headers=h).json()
    hid = house["id"]

    # 生成：INVITE_CODE_LEN 位合法字符集 + 72h 默认（v1.13.12 第 1 项：邀请码独立 6 位）
    r = client.post(f"/api/houses/{hid}/invites", json={"role": "editor"}, headers=h)
    assert r.status_code == 201, r.text
    inv = r.json()
    from app.services.invites import INVITE_CODE_LEN
    assert len(inv["code"]) == INVITE_CODE_LEN
    from app.routers.codes import CODE_ALPHABET
    assert all(c in CODE_ALPHABET for c in inv["code"])

    # 撤销后列表可见（回执字段存在）
    r = client.get(f"/api/houses/{hid}/invites", headers=h)
    assert r.status_code == 200
    assert any(i["code"] == inv["code"] for i in r.json())
    assert client.delete(f"/api/houses/{hid}/invites/{inv['code']}", headers=h).status_code == 204

    # 生成查重：与未撤销未过期存量码不撞车（连发 20 个）
    codes = set()
    for _ in range(20):
        c = client.post(f"/api/houses/{hid}/invites", json={"role": "viewer"}, headers=h).json()["code"]
        assert c not in codes
        codes.add(c)


def test_07_rate_limit_429():
    """错 5 次 → 429（不依赖 sleep：失败计数是即时的）。"""
    h = _admin_headers()
    house = client.post("/api/houses", json={"name": "限速之家"}, headers=h).json()
    for _ in range(5):
        r = _join_with("ZZZZ", f"ratelimit_user_{_uniq}")
        assert r.status_code == 400
    r = _join_with("ZZZZ", f"ratelimit_user_{_uniq}")
    assert r.status_code == 429, r.text
    assert "5 分钟" in r.json()["detail"]

    # v1.13.12 第 1 项：锁定期间**命中正确码仍放行**（防锁死合法加入），并清零失败计数
    code = _make_invite(house["id"])
    r = _join_with(code, f"ratelimit_ok_user_{_uniq}")
    assert r.status_code == 201, r.text
    # 成功清零后，再错一次应是 400 而非 429
    r = _join_with("ZZZZ", f"ratelimit_after_clear_{_uniq}")
    assert r.status_code == 400, r.text


# ---------- 5. 家庭动态：留痕 / 摘要 / 清理 / 分页 ----------

def _activity(h, hid, **params):
    return client.get(f"/api/houses/{hid}/activity", params=params, headers=h).json()


def test_08_activity_logging_summaries():
    h, eh, vh, house, room = _setup_family()
    hid = house["id"]

    # 新增
    r = client.post(
        "/api/items", json={"house_id": hid, "space_id": room["id"], "name": "电饭煲", "quantity": 1},
        headers=eh,
    )
    item = r.json()
    logs = _activity(h, hid)
    assert logs[0]["action"] == "item_add"
    assert "添加了「电饭煲」" in logs[0]["summary"]
    assert logs[0]["target_name"] == "电饭煲" and logs[0]["target_id"]

    # 编辑数量（quantity 端点）→ qty_change 摘要
    client.post(f"/api/items/{item['id']}/quantity", json={"delta": 4}, headers=eh)
    logs = _activity(h, hid)
    assert logs[0]["action"] == "qty_change"
    assert "数量 1 → 5" in logs[0]["summary"]

    # 移库 → item_move + meta{from,to}
    spaces = client.get(f"/api/spaces?house_id={hid}", headers=h).json()
    trash = next(s for s in spaces if s["type"] == "trash")
    recycle = next(s for s in spaces if s["type"] == "recycle")
    client.post(f"/api/items/{item['id']}/move", json={"space_id": trash["id"]}, headers=eh)
    logs = _activity(h, hid)
    assert logs[0]["action"] == "item_move"
    assert logs[0]["meta"] and json.loads(logs[0]["meta"])["to_space_id"] == trash["id"]

    # 进回收站（软删）→ item_trash，摘要含原位置
    client.post(f"/api/items/{item['id']}/move", json={"space_id": recycle["id"]}, headers=eh)
    logs = _activity(h, hid)
    assert logs[0]["action"] == "item_trash"
    assert "删除了「电饭煲」（原在" in logs[0]["summary"]

    # 恢复 → item_restore
    client.post(f"/api/items/{item['id']}/move", json={"space_id": room["id"]}, headers=eh)
    logs = _activity(h, hid)
    assert logs[0]["action"] == "item_restore"

    # 删除后动态条目仍在（名字快照）：彻底删除由 owner 执行
    client.delete(f"/api/items/{item['id']}?permanent=true", headers=h)
    logs = _activity(h, hid)
    assert logs[0]["action"] == "item_delete"
    names = [l["target_name"] for l in logs]
    assert "电饭煲" in names  # 历史条目不随物品消失


def test_09_activity_cursor_pagination():
    h = _admin_headers()
    house = client.post("/api/houses", json={"name": "翻页之家"}, headers=h).json()
    hid = house["id"]
    with SessionLocal() as db:
        for i in range(50):
            db.add(
                models.HouseActivityLog(
                    house_id=hid, user_id=_admin_id(), action="item_add", target_type="item",
                    target_name=f"物{i}", summary=f"添加了「物{i}」",
                    created_at=_now() + timedelta(seconds=i),
                )
            )
        db.commit()

    page1 = _activity(h, hid, limit=20)
    assert len(page1) == 20
    page2 = _activity(h, hid, limit=20, before=page1[-1]["id"])
    page3 = _activity(h, hid, limit=20, before=page2[-1]["id"])
    ids = [l["id"] for l in page1 + page2 + page3]
    assert len(ids) == len(set(ids)) == 50  # 不重不漏
    assert ids == sorted(ids, reverse=True)  # 倒序


def test_10_activity_retention_and_log_failure_tolerance():
    h = _admin_headers()
    house = client.post("/api/houses", json={"name": "清理之家"}, headers=h).json()
    hid = house["id"]
    from app.services import activity as act

    # 90 天清理
    with SessionLocal() as db:
        db.add(
            models.HouseActivityLog(
                house_id=hid, user_id=_admin_id(), action="item_add", target_type="item",
                target_name="旧物", summary="旧的",
                created_at=_now() - timedelta(days=91),
            )
        )
        db.commit()
    act.log_activity(hid, _admin_id(), "item_add", "item", "新物", "新的")  # 走 log_activity 触发清理
    with SessionLocal() as db:
        remaining = [
            l.summary for l in db.query(models.HouseActivityLog)
            .filter(models.HouseActivityLog.house_id == hid).all()
        ]
    assert "旧的" not in remaining and "新的" in remaining

    # 上限清理：monkeypatch 上限为 5，插入第 6 条后最旧被删
    orig_max = act.RETENTION_MAX_ROWS
    act.RETENTION_MAX_ROWS = 5
    try:
        with SessionLocal() as db:
            for i in range(5):
                db.add(models.HouseActivityLog(
                    house_id=hid, user_id=_admin_id(), action="item_add", target_type="item",
                    target_name=f"m{i}", summary=f"m{i}",
                ))
            db.commit()
        act.log_activity(hid, _admin_id(), "item_add", "item", "m-latest", "m-latest")  # 触发上限清理
        with SessionLocal() as db:
            names = [
                l.target_name for l in db.query(models.HouseActivityLog)
                .filter(models.HouseActivityLog.house_id == hid).all()
            ]
        assert len([n for n in names if n.startswith("m")]) <= 5
        assert "m-latest" in names
    finally:
        act.RETENTION_MAX_ROWS = orig_max

    # 日志失败不阻断主操作（best-effort）：注入必炸的 _enforce_retention
    orig_enforce = act._enforce_retention

    def _boom(db, house_id):
        raise RuntimeError("injected failure")

    act._enforce_retention = _boom
    try:
        room = client.post(
            "/api/spaces", json={"house_id": hid, "name": "客厅", "type": "room"}, headers=h,
        ).json()
        r = client.post(
            "/api/items", json={"house_id": hid, "space_id": room["id"], "name": "失败容错品"},
            headers=h,
        )
        assert r.status_code == 201, r.text  # 主操作不受日志失败影响
    finally:
        act._enforce_retention = orig_enforce


# ---------- 6. 复原闭环：CAS / 彻底删除权限 ----------

def test_11_restore_loop_cas_and_owner_only_permanent():
    h, eh, vh, house, room = _setup_family()
    hid = house["id"]

    item = client.post(
        "/api/items", json={"house_id": hid, "space_id": room["id"], "name": "梯子", "quantity": 2},
        headers=eh,
    ).json()

    # CAS：expected_updated_at 不一致 → 409
    stale = "2000-01-01T00:00:00"
    r = client.put(
        f"/api/items/{item['id']}?expected_updated_at={stale}",
        json={"house_id": hid, "space_id": room["id"], "name": "梯子改", "quantity": 2},
        headers=eh,
    )
    assert r.status_code == 409, r.text
    assert "已被他人修改" in r.json()["detail"]

    # 正确 expected → 200；undo 日志 is_undo=true 且不再显示撤销
    fresh = client.get(f"/api/items/{item['id']}", headers=eh).json()
    r = client.put(
        f"/api/items/{item['id']}?expected_updated_at={fresh['updated_at']}&is_undo=true",
        json={"house_id": hid, "space_id": room["id"], "name": "梯子", "quantity": 2},
        headers=eh,
    )
    assert r.status_code == 200
    logs = _activity(h, hid)
    assert logs[0]["action"] == "item_update" and logs[0]["is_undo"] is True
    assert "撤销了「梯子」" in logs[0]["summary"]

    # 移库撤销：meta 反向移动
    spaces = client.get(f"/api/spaces?house_id={hid}", headers=h).json()
    other_room = client.post(
        "/api/spaces", json={"house_id": hid, "name": "工具间", "type": "room"}, headers=h,
    ).json()
    fresh = client.get(f"/api/items/{item['id']}", headers=eh).json()
    client.post(
        f"/api/items/{item['id']}/move?expected_updated_at={fresh['updated_at']}",
        json={"space_id": other_room["id"]}, headers=eh,
    )
    logs = _activity(h, hid)
    assert logs[0]["action"] == "item_move"
    meta = json.loads(logs[0]["meta"])
    assert meta["from_space_id"] == room["id"]

    # 成员彻底删除 → 403；owner → 200（决策 3 两级删除）
    r = client.delete(f"/api/items/{item['id']}?permanent=true", headers=eh)
    assert r.status_code == 403
    assert "屋主" in r.json()["detail"]
    r = client.delete(f"/api/items/{item['id']}?permanent=true", headers=h)
    assert r.status_code == 204


# ---------- 7. v5→v6 迁移回放 ----------

def test_12_migration_v5_to_v6_replay_and_idempotent(monkeypatch):
    """合成 v5 库 → run_migrations → v6：三表存在 / token_version 列 /
    owner membership 回填 / 断言 / 幂等重放 / 一致性备份可恢复。"""
    from app import database as dbmod
    from app import migrations as mig

    tmp = tempfile.mkdtemp(prefix="tidy-mig-")
    db_path = os.path.join(tmp, "tidy.db")

    # 手工建一个 v5 形态的库（v5 版本号、无 v6 表/列、有 houses/users 数据）
    conn = sqlite3.connect(db_path)
    conn.executescript(
        """
        CREATE TABLE users (
            id VARCHAR(36) PRIMARY KEY, username VARCHAR(50) UNIQUE, email VARCHAR(255),
            hashed_password VARCHAR(255), nickname VARCHAR(50), created_at DATETIME
        );
        CREATE TABLE houses (
            id VARCHAR(36) PRIMARY KEY, name VARCHAR(100), is_default BOOLEAN,
            owner_id VARCHAR(36), created_at DATETIME, updated_at DATETIME
        );
        CREATE TABLE spaces (
            id VARCHAR(36) PRIMARY KEY, house_id VARCHAR(36), name VARCHAR(100),
            icon VARCHAR(50), image_file VARCHAR(200), parent_id VARCHAR(36),
            type VARCHAR(20), position VARCHAR(200), default_category_id VARCHAR(36),
            owner_id VARCHAR(36), created_at DATETIME, updated_at DATETIME
        );
        CREATE TABLE items (
            id VARCHAR(36) PRIMARY KEY, house_id VARCHAR(36), space_id VARCHAR(36),
            name VARCHAR(200), quantity INTEGER, unit VARCHAR(20), price FLOAT,
            production_date DATETIME, shelf_life INTEGER, expire_date DATETIME,
            category VARCHAR(100), category_id VARCHAR(36), subcategory_id VARCHAR(36),
            tags TEXT, image_file VARCHAR(200), note TEXT, custom_attributes TEXT,
            barcode VARCHAR(50), brand VARCHAR(100), color VARCHAR(50), min_stock INTEGER,
            storage_method VARCHAR(200), opened_date DATETIME, purchase_date DATETIME,
            warranty_months INTEGER, creator_id VARCHAR(36), modifier_id VARCHAR(36),
            owner_id VARCHAR(36), created_at DATETIME, updated_at DATETIME
        );
        INSERT INTO users VALUES ('u1', 'legacy', NULL, 'x', '老屋主', '2026-01-01');
        INSERT INTO houses VALUES ('h1', '老家庭', 1, 'u1', '2026-01-01', '2026-01-01');
        INSERT INTO houses VALUES ('h2', '老家庭2', 0, NULL, '2026-01-01', '2026-01-01');
        PRAGMA user_version = 5;
        """
    )
    conn.commit()
    conn.close()

    engine = create_engine(f"sqlite:///{db_path}")
    monkeypatch.setattr(mig, "DB_PATH", db_path)
    monkeypatch.setattr(mig, "engine", engine)

    logs = mig.run_migrations()

    conn = sqlite3.connect(db_path)
    try:
        # 版本号 + 三张新表 + token_version 列（v1.13.0 起 SCHEMA_VERSION=11）
        assert conn.execute("PRAGMA user_version").fetchone()[0] == mig.SCHEMA_VERSION
        tables = {
            r[0] for r in conn.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            ).fetchall()
        }
        assert {"house_memberships", "house_invites", "house_activity_logs"} <= tables
        cols = {r[1] for r in conn.execute("PRAGMA table_info(users)").fetchall()}
        assert "token_version" in cols
        # v7：头像列 + AI 配置表
        assert "avatar_file" in cols
        assert "house_ai_config" in tables

        # 回填：owner_id 优先；无 owner_id 的取唯一用户；每 house 至少一条 owner membership
        rows = conn.execute(
            "SELECT house_id, user_id FROM house_memberships WHERE role='owner'"
        ).fetchall()
        assert ("h1", "u1") in rows
        assert ("h2", "u1") in rows
        orphan = conn.execute(
            "SELECT count(*) FROM houses h WHERE NOT EXISTS ("
            "SELECT 1 FROM house_memberships m WHERE m.house_id=h.id AND m.role='owner')"
        ).fetchone()[0]
        assert orphan == 0

        # 一致性备份已生成且可打开（backup API）
        baks = [f for f in os.listdir(tmp) if f.endswith(".bak")]
        assert len(baks) == 1
        bak = sqlite3.connect(os.path.join(tmp, baks[0]))
        assert bak.execute("SELECT count(*) FROM houses").fetchone()[0] == 2
        bak.close()
    finally:
        conn.close()

    # 幂等重放：再跑一遍不报错、不加行、版本号不变
    mig.run_migrations()
    conn = sqlite3.connect(db_path)
    try:
        assert conn.execute("PRAGMA user_version").fetchone()[0] == mig.SCHEMA_VERSION
        assert conn.execute("SELECT count(*) FROM house_memberships").fetchone()[0] == 2
    finally:
        conn.close()
    engine.dispose()


# ---------- v1.8.1 补充：限速埋点一致性（S2） ----------

def test_13_join_success_clears_failure_count():
    """houses.py /join 成功后清零失败计数（对齐 auth.py）：
    全程用 /api/houses/join（已登录凭码路径）制造失败，排除 auth.py 清零的干扰。"""
    h = _admin_headers()
    house_a = client.post("/api/houses", json={"name": "清零之家A"}, headers=h).json()
    house_b = client.post("/api/houses", json={"name": "清零之家B"}, headers=h).json()
    # 先注册一个成员（auth/join 成功会清零，从这里开始计数才纯净）
    r = _join_with(_make_invite(house_a["id"]), f"clear_member_{_uniq}")
    assert r.status_code == 201, r.text
    mh = {"Authorization": f"Bearer {r.json()['access_token']}"}
    # 4 次错码（失败计数=4）
    for _ in range(4):
        r = client.post("/api/houses/join", json={"invite_code": "ZZZZ"}, headers=mh)
        assert r.status_code == 400
    # 凭正确码加入家庭 B：成功 → 若不清零，下一步第一次错码就会 429
    r = client.post(
        "/api/houses/join", json={"invite_code": _make_invite(house_b["id"])}, headers=mh
    )
    assert r.status_code in (200, 201), r.text
    r = client.post("/api/houses/join", json={"invite_code": "ZZZZ"}, headers=mh)
    assert r.status_code == 400, f"成功后应清零失败计数: {r.status_code}"
    # 再错 4 次，第 5 次触发锁定
    for _ in range(4):
        r = client.post("/api/houses/join", json={"invite_code": "ZZZZ"}, headers=mh)
        assert r.status_code == 400
    r = client.post("/api/houses/join", json={"invite_code": "ZZZZ"}, headers=mh)
    assert r.status_code == 429


def test_14_join_claim_failure_counts_toward_limit(monkeypatch):
    """占码失败（并发抢码落败）同样计入限速失败（houses.py 与 auth.py 对齐）。"""
    import app.routers.houses as houses_router
    monkeypatch.setattr(houses_router, "claim_invite", lambda db, invite: False)
    h = _admin_headers()
    house_a = client.post("/api/houses", json={"name": "占码之家A"}, headers=h).json()
    house_b = client.post("/api/houses", json={"name": "占码之家B"}, headers=h).json()
    code = _make_invite(house_a["id"])
    member = _join_with(code, f"claim_user_{_uniq}")
    assert member.status_code == 201, member.text
    mh = {"Authorization": f"Bearer {member.json()['access_token']}"}
    # 目标家庭必须是成员尚未加入的 B，否则在 claim 前就被"已经是成员"挡住
    code2 = _make_invite(house_b["id"])
    for _ in range(5):
        r = client.post("/api/houses/join", json={"invite_code": code2}, headers=mh)
        assert r.status_code == 400
    r = client.post("/api/houses/join", json={"invite_code": code2}, headers=mh)
    assert r.status_code == 429


# ---------- v1.8.1 补充：邀请码删除（F3） ----------

def test_15_invite_purge_delete():
    """purge 删除：已撤销/已用完可物理删除；有效码拒删；非 owner 403。"""
    h = _admin_headers()
    house = client.post("/api/houses", json={"name": "删码之家"}, headers=h).json()
    hid = house["id"]

    def codes():
        return {
            x["code"] for x in client.get(f"/api/houses/{hid}/invites", headers=h).json()
        }

    # 1) 已撤销 → 可删
    c1 = _make_invite(hid)
    client.delete(f"/api/houses/{hid}/invites/{c1}", headers=h)  # 撤销
    r = client.delete(f"/api/houses/{hid}/invites/{c1}?purge=true", headers=h)
    assert r.status_code == 204, r.text
    assert c1 not in codes()

    # 2) 有效码 → 拒删（400），撤销后才能删
    c2 = _make_invite(hid)
    r = client.delete(f"/api/houses/{hid}/invites/{c2}?purge=true", headers=h)
    assert r.status_code == 400, r.text
    assert "先撤销" in r.json()["detail"]
    assert c2 in codes()

    # 3) 已用完（used_count >= max_uses）→ 可删
    c3 = _make_invite(hid, max_uses=1)
    r = _join_with(c3, f"purge_user_{_uniq}")
    assert r.status_code == 201, r.text
    r = client.delete(f"/api/houses/{hid}/invites/{c3}?purge=true", headers=h)
    assert r.status_code == 204, r.text
    assert c3 not in codes()

    # 4) 已过期 → 可删
    c4 = _make_invite(hid, hours=-1)
    r = client.delete(f"/api/houses/{hid}/invites/{c4}?purge=true", headers=h)
    assert r.status_code == 204, r.text
    assert c4 not in codes()

    # 5) 非 owner（editor）→ 403
    c5 = _make_invite(hid)
    member = _join_with(c5, f"purge_editor_{_uniq}")
    assert member.status_code == 201
    eh = {"Authorization": f"Bearer {member.json()['access_token']}"}
    c6 = _make_invite(hid)
    r = client.delete(f"/api/houses/{hid}/invites/{c6}?purge=true", headers=eh)
    assert r.status_code == 403
    r = client.delete(f"/api/houses/{hid}/invites/{c6}", headers=eh)
    assert r.status_code == 403
