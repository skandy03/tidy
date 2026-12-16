# -*- coding: utf-8 -*-
"""v8 家庭协作（A+B）测试共享基建。

- 用户：系统注册是单次初始化（首个用户后关闭），故测试用户**直插 User 表**并
  用 create_access_token 造 JWT（token_version=0 与直插行一致，get_current_user 通过）。
- 成员加入：直插 HouseMembership（邀请流程非本批重点；角色矩阵按 role 字段裁决）。
- 家庭/空间/物品：走真实 API（house_id 带 FK，必须指向真实行）。
"""
from fastapi.testclient import TestClient

from app.auth import create_access_token, decode_token, hash_password
from app.database import SessionLocal
from app.main import app
from app import models

client = TestClient(app)
client.__enter__()

PWD = "pass-123456"


def make_user(username: str):
    """创建/复用测试用户，返回 (headers, user_id)。注册关闭后直插 User。"""
    with SessionLocal() as db:
        u = db.query(models.User).filter(models.User.username == username).first()
        if not u:
            u = models.User(
                username=username, hashed_password=hash_password(PWD), nickname=username
            )
            db.add(u)
            db.flush()
            db.commit()
        user_id = u.id
    tok = create_access_token(user_id, 0)
    return {"Authorization": f"Bearer {tok}"}, user_id


def add_member(house_id: str, user_id: str, role: str, display_name: str | None = None):
    """直插成员资格（owner/editor/viewer）。house 创建者默认 owner。"""
    with SessionLocal() as db:
        db.add(
            models.HouseMembership(
                house_id=house_id, user_id=user_id, role=role, display_name=display_name
            )
        )
        db.commit()


def new_house(owner_h: dict, name: str = "协作家庭") -> str:
    r = client.post("/api/houses", json={"name": name}, headers=owner_h)
    assert r.status_code in (200, 201), r.text
    return r.json()["id"]


def new_space(owner_h: dict, house_id: str, name: str, type: str = "room") -> str:
    r = client.post(
        "/api/spaces", json={"house_id": house_id, "name": name, "type": type}, headers=owner_h
    )
    assert r.status_code in (200, 201), r.text
    return r.json()["id"]


def new_item(owner_h: dict, house_id: str, space_id: str, name: str, quantity: int = 5,
             tracking_mode: str = "qty") -> str:
    r = client.post(
        "/api/items",
        json={
            "house_id": house_id, "space_id": space_id, "name": name,
            "quantity": quantity, "tracking_mode": tracking_mode,
        },
        headers=owner_h,
    )
    assert r.status_code in (200, 201), r.text
    return r.json()["id"]
