# -*- coding: utf-8 -*-
"""v1.13.13 第 4 项：账号与家庭生命周期最小收口。

- PUT /api/auth/me 改昵称（去空白后 1~40 字）；
- DELETE /api/auth/me 注销账号：密码二次确认 + 前置条件（无 owner 家庭 / 无未还借单 /
  无未完成盘点分派），通过后旧 token 立即 401、成员资格消失、动态留快照；
- 屋主往返转让还原各自原角色（roles_before 快照，零迁移）；
- 屋主被 DB 直删后的无主家庭由最早加入的 editor 自动认领并留动态。
"""
import json
from datetime import datetime

from app import models
from app.auth import create_access_token
from app.database import SessionLocal
from tests.collab_helpers import PWD, add_member, client, make_user, new_house


def _hdr(uid: str) -> dict:
    """按当前 token_version 重签 token（转让/降级后旧 token 已失效）。"""
    with SessionLocal() as db:
        u = db.get(models.User, uid)
        tv = u.token_version if u else 0
    return {"Authorization": f"Bearer {create_access_token(uid, tv)}"}


def _role(house: str, uid: str) -> str:
    with SessionLocal() as db:
        m = (
            db.query(models.HouseMembership)
            .filter_by(house_id=house, user_id=uid)
            .first()
        )
        return m.role if m else ""


def test_01_update_nickname():
    h, _uid = make_user("z72_nick")
    r = client.put("/api/auth/me", json={"nickname": "  小布  "}, headers=h)
    assert r.status_code == 200, r.text
    assert r.json()["nickname"] == "小布"
    assert client.get("/api/auth/me", headers=h).json()["nickname"] == "小布"

    # 空白/空串/超长 400，40 字整为上限
    assert client.put("/api/auth/me", json={"nickname": "   "}, headers=h).status_code == 400
    assert client.put("/api/auth/me", json={"nickname": ""}, headers=h).status_code == 400
    assert client.put("/api/auth/me", json={"nickname": "长" * 41}, headers=h).status_code == 400
    assert client.put("/api/auth/me", json={"nickname": "长" * 40}, headers=h).status_code == 200
    # 未登录 401
    assert client.put("/api/auth/me", json={"nickname": "x"}).status_code == 401


def test_02_delete_account_preconditions_and_success():
    owner_h, owner_id = make_user("z72_del_owner")
    house = new_house(owner_h, "注销测试家庭")

    # 密码错 403（不泄露任何前置条件）
    r = client.request(
        "DELETE", "/api/auth/me", json={"password": "wrong-pass"}, headers=owner_h
    )
    assert r.status_code == 403 and "密码错误" in r.json()["detail"]
    # 密码对但名下还有 owner 家庭 → 409
    r = client.request("DELETE", "/api/auth/me", json={"password": PWD}, headers=owner_h)
    assert r.status_code == 409 and "家庭" in r.json()["detail"]

    h2, uid2 = make_user("z72_del_editor")
    add_member(house, uid2, "editor")

    # 未还借单 → 409
    with SessionLocal() as db:
        db.add(
            models.ItemLoan(
                house_id=house, item_id="item-x", borrower_user_id=uid2,
                borrower_name_snapshot="借的人", quantity=1, loaned_by=owner_id,
            )
        )
        db.commit()
    r = client.request("DELETE", "/api/auth/me", json={"password": PWD}, headers=h2)
    assert r.status_code == 409 and "借单" in r.json()["detail"]

    # 换成未完成盘点分派 → 409
    with SessionLocal() as db:
        db.query(models.ItemLoan).filter(models.ItemLoan.borrower_user_id == uid2).delete()
        sess = models.InventorySession(
            house_id=house, space_id="space-x", title="盘点", status="active",
            created_by=owner_id,
        )
        db.add(sess)
        db.flush()
        db.add(
            models.InventoryAssignment(
                session_id=sess.id, house_id=house, assignee_user_id=uid2,
                space_id="space-x", expected_item_ids="[]",
            )
        )
        db.commit()
        sess_id = sess.id
    r = client.request("DELETE", "/api/auth/me", json={"password": PWD}, headers=h2)
    assert r.status_code == 409 and "盘点" in r.json()["detail"]

    # 盘点关闭后放行
    with SessionLocal() as db:
        db.query(models.InventorySession).filter(
            models.InventorySession.id == sess_id
        ).update({"status": "closed"}, synchronize_session=False)
        db.commit()
    r = client.request("DELETE", "/api/auth/me", json={"password": PWD}, headers=h2)
    assert r.status_code == 200 and r.json() == {"deleted": True}, r.text

    # 账号已删：旧 token 401；成员资格消失；动态留「注销了账号」快照
    assert client.get("/api/auth/me", headers=h2).status_code == 401
    with SessionLocal() as db:
        assert db.get(models.User, uid2) is None
        assert (
            db.query(models.HouseMembership).filter_by(house_id=house, user_id=uid2).count()
            == 0
        )
        log = (
            db.query(models.HouseActivityLog)
            .filter_by(house_id=house, action="member_leave")
            .order_by(models.HouseActivityLog.id.desc())
            .first()
        )
    assert log is not None and "注销了账号" in log.summary
    meta = json.loads(log.meta)
    assert meta["account_deleted"] is True and meta["role"] == "editor"


def test_03_transfer_owner_restores_roles():
    a_h, a_id = make_user("z72_tr_a")
    _b_h, b_id = make_user("z72_tr_b")
    house = new_house(a_h, "转让还原家庭")
    add_member(house, b_id, "viewer")

    r = client.post(
        f"/api/houses/{house}/transfer-owner",
        json={"user_id": b_id, "password": PWD}, headers=a_h,
    )
    assert r.status_code == 200, r.text
    assert _role(house, b_id) == "owner" and _role(house, a_id) == "editor"

    # B 转回 A：B 应还原成原 viewer，而不是被一律降成 editor
    r = client.post(
        f"/api/houses/{house}/transfer-owner",
        json={"user_id": a_id, "password": PWD}, headers=_hdr(b_id),
    )
    assert r.status_code == 200, r.text
    assert _role(house, a_id) == "owner" and _role(house, b_id) == "viewer"

    with SessionLocal() as db:
        logs = (
            db.query(models.HouseActivityLog)
            .filter_by(house_id=house, action="owner_transfer")
            .order_by(models.HouseActivityLog.id.asc())
            .all()
        )
    assert len(logs) == 2
    m0, m1 = json.loads(logs[0].meta), json.loads(logs[1].meta)
    assert m0["roles_before"] == {a_id: "owner", b_id: "viewer"}
    assert m0["restored_role"] == "editor"  # 原屋主让位仍降 editor
    assert m1["roles_before"] == {b_id: "owner", a_id: "editor"}
    assert m1["restored_role"] == "viewer"  # 回任还原原角色


def test_04_ownerless_house_auto_claim():
    a_h, a_id = make_user("z72_claim_a")
    b_h, b_id = make_user("z72_claim_b")
    c_h, c_id = make_user("z72_claim_c")
    house = new_house(a_h, "无主家庭")
    # 明确加入时间：c 早于 b，避免 joined_at 同秒时按 uuid 随机
    with SessionLocal() as db:
        db.add(models.HouseMembership(
            house_id=house, user_id=c_id, role="editor",
            joined_at=datetime(2020, 1, 1, 8, 0, 0),
        ))
        db.add(models.HouseMembership(
            house_id=house, user_id=b_id, role="editor",
            joined_at=datetime(2020, 1, 2, 8, 0, 0),
        ))
        db.commit()

    # 模拟屋主账号被 DB 直删：成员资格随 FK 级联消失，house.owner_id 悬空
    with SessionLocal() as db:
        db.delete(db.get(models.User, a_id))
        db.commit()
        # 删号后 house.owner_id 被置空（或悬空），且成员表里已无 owner
        assert db.get(models.House, house).owner_id in (None, a_id)
        assert db.query(models.HouseMembership).filter_by(house_id=house, role="owner").count() == 0

    r = client.get(f"/api/houses/{house}", headers=b_h)
    assert r.status_code == 200, r.text
    with SessionLocal() as db:
        assert db.get(models.House, house).owner_id == c_id
        assert (
            db.query(models.HouseMembership).filter_by(house_id=house, user_id=c_id)
            .first().role == "owner"
        )
        assert (
            db.query(models.HouseMembership).filter_by(house_id=house, user_id=b_id)
            .first().role == "editor"
        )
        log = (
            db.query(models.HouseActivityLog)
            .filter_by(house_id=house, action="owner_claim")
            .first()
        )
    assert log is not None and "成为屋主" in log.summary
    assert json.loads(log.meta)["reason"] == "ownerless_auto_claim"
    # 认领后其他人请求仍正常，不再重复认领
    assert client.get(f"/api/houses/{house}", headers=c_h).status_code == 200
