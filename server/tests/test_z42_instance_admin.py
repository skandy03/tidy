# -*- coding: utf-8 -*-
"""v1.13.9 第 2 项：实例管理员闸（GC / 全局字典写）。

口径（2026-12-27 定稿）：TIDY_ADMIN_USERNAMES env 优先；未配置回退「注册时间最早
且当前仍是任一家庭屋主」的用户；`*` 表示不设限（测试/单用户）。
"""
import uuid

from app import models
from app.database import SessionLocal
from app.deps import instance_admin_user_ids
from tests.collab_helpers import client, make_user, new_house


def _tag(prefix: str) -> str:
    return f"z42-{prefix}-{uuid.uuid4().hex[:8]}"


def _earliest_owner_username() -> str | None:
    with SessionLocal() as db:
        row = (
            db.query(models.User.username)
            .join(models.HouseMembership, models.HouseMembership.user_id == models.User.id)
            .filter(models.HouseMembership.role == "owner")
            .order_by(models.User.created_at.asc(), models.User.id.asc())
            .first()
        )
        return row[0] if row else None


def test_01_fallback_earliest_owner_blocks_self_made_owner(monkeypatch):
    """未配置 env：最早注册屋主是实例管理员；自建家庭的新屋主不再解锁 GC/字典写。"""
    monkeypatch.delenv("TIDY_ADMIN_USERNAMES", raising=False)
    admin_name = _earliest_owner_username()
    assert admin_name, "测试库中应至少有一个屋主"
    admin_h, admin_id = make_user(admin_name)
    with SessionLocal() as db:
        assert instance_admin_user_ids(db) == [admin_id]

    other_h, other_id = make_user(_tag("other"))
    new_house(other_h, _tag("h"))  # 自建家庭：旧闸下即刻解锁全部实例特权

    # 非管理员：GC 与全局字典写全部 403
    assert client.get("/api/maintenance/image-gc/preview", headers=other_h).status_code == 403
    assert client.post("/api/categories", json={"name": _tag("c")}, headers=other_h).status_code == 403
    assert client.post("/api/subcategories", json={"category_id": "x", "name": _tag("s")},
                       headers=other_h).status_code in (403, 404)
    assert client.post("/api/tags", json={"name": _tag("t")}, headers=other_h).status_code == 403
    assert client.post("/api/attributes", json={"name": _tag("a")}, headers=other_h).status_code == 403
    assert client.put("/api/attributes/bind/x", json={"category_id": "x", "attribute_ids": []},
                      headers=other_h).status_code in (403, 404)

    # 管理员：GC 与字典写正常
    assert client.get("/api/maintenance/image-gc/preview", headers=admin_h).status_code == 200
    r = client.post("/api/categories", json={"name": _tag("c")}, headers=admin_h)
    assert r.status_code in (200, 201), r.text
    cat_id = r.json()["id"]
    r = client.post("/api/subcategories", json={"category_id": cat_id, "name": _tag("s")},
                    headers=admin_h)
    assert r.status_code in (200, 201), r.text
    r = client.post("/api/tags", json={"name": _tag("t")}, headers=admin_h)
    assert r.status_code in (200, 201), r.text
    r = client.post("/api/attributes", json={"name": _tag("a")}, headers=admin_h)
    assert r.status_code in (200, 201), r.text
    attr_id = r.json()["id"]
    r = client.put(f"/api/attributes/bind/{cat_id}",
                   json={"category_id": cat_id, "attribute_ids": [attr_id]}, headers=admin_h)
    assert r.status_code == 204, r.text


def test_02_env_username_overrides_fallback(monkeypatch):
    """显式配置 env：名单内用户放行，回退管理员反而 403。"""
    env_name = _tag("envadmin")
    env_h, env_id = make_user(env_name)
    new_house(env_h, _tag("h2"))
    monkeypatch.setenv("TIDY_ADMIN_USERNAMES", env_name)
    with SessionLocal() as db:
        assert instance_admin_user_ids(db) == [env_id]

    assert client.post("/api/categories", json={"name": _tag("c2")}, headers=env_h).status_code in (200, 201)

    admin_name = _earliest_owner_username()
    assert admin_name != env_name
    admin_h, _ = make_user(admin_name)
    assert client.post("/api/tags", json={"name": _tag("t2")}, headers=admin_h).status_code == 403


def test_03_wildcard_allows_everyone(monkeypatch):
    monkeypatch.setenv("TIDY_ADMIN_USERNAMES", "*")
    h, _ = make_user(_tag("any"))
    new_house(h, _tag("h3"))
    assert client.post("/api/tags", json={"name": _tag("t3")}, headers=h).status_code in (200, 201)
    assert client.get("/api/maintenance/image-gc/preview", headers=h).status_code == 200
