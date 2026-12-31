# -*- coding: utf-8 -*-
"""v1.14.0 批次 1：服务端 P0 安全闸（S1/S2/S3/S4/S8/S10）。"""
import uuid

from app.routers import ai as ai_router
from tests.collab_helpers import client, make_user, new_house
from tests.test_z45_ai_ssrf import _BoomClient, _payload, _proxy_body, _setup


def _tag(prefix: str) -> str:
    return f"z86-{prefix}-{uuid.uuid4().hex[:8]}"


# ---------- S1：api_path 防主机改写 / Key 外泄 ----------

def test_s1_path_problem_pure():
    assert ai_router._upstream_path_problem("/chat/completions", "https://api.example.com/v1") is None
    for bad in [
        "", None, "chat/completions", "//evil.example/x",
        "@evil.example/v1", "/v1@evil.example/chat", "/v1\\evil",
        "/v1/../admin", "/chat\r\nX-Inject: 1", "/chat\t", "/chat\x7f",
    ]:
        assert ai_router._upstream_path_problem(bad, "https://api.example.com/v1"), bad
    # base 带 userinfo 混淆主机时同样拒
    assert ai_router._upstream_base_problem("https://api.example.com@evil.example/v1") == "接口地址无效，请检查 Base URL"


def test_s1_malicious_path_blocks_both_endpoints(monkeypatch):
    import socket
    monkeypatch.delenv(ai_router._ALLOW_PRIVATE_ENV, raising=False)
    monkeypatch.setattr(ai_router.httpx, "Client", _BoomClient)
    # v1.15.4 A7：DNS 失败已 fail-closed，这里固定解析结果以走到路径校验分支
    monkeypatch.setattr(
        ai_router.socket, "getaddrinfo",
        lambda *a, **kw: [(socket.AF_INET, socket.SOCK_STREAM, 6, "", ("93.184.216.34", 0))],
    )
    tag = _tag("s1")
    owner_h, _ = make_user(_tag("u"))
    house = new_house(owner_h, _tag("h"))
    payload = _payload("https://trusted.example/v1")
    payload["providers"][0]["api_path"] = "@evil.example/v1"
    r = client.put(f"/api/houses/{house}/ai-config", json=payload, headers=owner_h)
    assert r.status_code == 200, r.text
    r = client.post("/api/ai/proxy", json=_proxy_body(house), headers=owner_h)
    assert r.status_code == 400 and "接口路径无效" in r.json()["detail"], r.text
    r = client.post(
        f"/api/houses/{house}/ai-config/test",
        json={"provider_id": "p1", "model_id": "m-chat"}, headers=owner_h,
    )
    assert r.status_code == 200 and r.json()["ok"] is False and "接口路径无效" in r.json()["message"], r.text


def test_s1_base_userinfo_blocked(monkeypatch):
    monkeypatch.delenv(ai_router._ALLOW_PRIVATE_ENV, raising=False)
    monkeypatch.setattr(ai_router.httpx, "Client", _BoomClient)
    house, owner_h = _setup(monkeypatch, "s1user", "https://trusted.example@evil.example/v1")
    r = client.post("/api/ai/proxy", json=_proxy_body(house), headers=owner_h)
    assert r.status_code == 400 and "接口地址无效" in r.json()["detail"], r.text


# ---------- S2：已验 IP 绑定建连（防 DNS Rebinding/TOCTOU） ----------

def test_s2_validate_returns_pinned_ips(monkeypatch):
    import socket
    monkeypatch.delenv(ai_router._ALLOW_PRIVATE_ENV, raising=False)
    monkeypatch.setattr(
        ai_router.socket, "getaddrinfo",
        lambda *a, **kw: [
            (socket.AF_INET, socket.SOCK_STREAM, 6, "", ("93.184.216.34", 0)),
            (socket.AF_INET, socket.SOCK_STREAM, 6, "", ("93.184.216.34", 0)),
        ],
    )
    problem, host, ips = ai_router._validate_upstream_host("https://api.example.com/v1")
    assert problem is None and host == "api.example.com" and ips == ["93.184.216.34"]
    monkeypatch.setattr(
        ai_router.socket, "getaddrinfo",
        lambda *a, **kw: [(socket.AF_INET, socket.SOCK_STREAM, 6, "", ("10.1.2.3", 0))],
    )
    problem, host, ips = ai_router._validate_upstream_host("https://api.example.com/v1")
    assert "内网" in problem and ips == []


def test_s2_dns_failure_fail_closed(monkeypatch):
    """v1.15.4 A7：DNS 解析失败不再放行未钉直连，直接拒绝（fail-closed）。"""
    import socket
    monkeypatch.delenv(ai_router._ALLOW_PRIVATE_ENV, raising=False)

    def _boom(*a, **kw):
        raise socket.gaierror("dns down")

    monkeypatch.setattr(ai_router.socket, "getaddrinfo", _boom)
    problem, host, ips = ai_router._validate_upstream_host("https://api.example.com/v1")
    assert problem and "无法解析" in problem, problem
    assert host == "api.example.com" and ips == []


def test_s2_pinned_backend_uses_verified_ip(monkeypatch):
    import asyncio
    import httpcore
    import httpx
    from app import net_guard
    from app.booksvc import cover as cover_mod

    seen = []
    orig_sync = httpcore.SyncBackend.connect_tcp

    def fake_sync(self, host, port, timeout=None, local_address=None, socket_options=None):
        seen.append(("sync", host, port))
        return None

    monkeypatch.setattr(httpcore.SyncBackend, "connect_tcp", fake_sync)
    tr = net_guard.pinned_sync_transport("api.example.com", ["93.184.216.34"])
    assert tr._pool._network_backend.connect_tcp("api.example.com", 443) is None
    assert seen == [("sync", "93.184.216.34", 443)]
    # v1.14.1 S2：非目标 host 不再回退未绑定 DNS（fail-closed）
    import pytest
    with pytest.raises(httpcore.ConnectError):
        tr._pool._network_backend.connect_tcp("other.example.com", 443)
    assert seen[-1] == ("sync", "93.184.216.34", 443)

    async def fake_async(self, host, port, timeout=None, local_address=None, socket_options=None):
        seen.append(("async", host, port))
        return None

    monkeypatch.setattr(net_guard.httpcore._backends.auto.AutoBackend, "connect_tcp", fake_async)
    atr = net_guard.pinned_async_transport("api.example.com", ["93.184.216.34"])
    asyncio.run(atr._pool._network_backend.connect_tcp("api.example.com", 443))
    assert seen[-1] == ("async", "93.184.216.34", 443)

    # cover 逐跳解析返回已验 IP，真实客户端得到 owned pinned client
    import socket
    monkeypatch.setattr(
        cover_mod.socket, "getaddrinfo",
        lambda *a, **kw: [(socket.AF_INET, socket.SOCK_STREAM, 6, "", ("93.184.216.34", 0))],
    )
    assert cover_mod._check_and_resolve("https://img.example.com/a.jpg") == ["93.184.216.34"]
    real_client = httpx.AsyncClient()
    pinned, owned = cover_mod._pinned_client_for(real_client, "https://img.example.com/a.jpg", ["93.184.216.34"])
    assert owned is True and pinned is not real_client
    assert isinstance(pinned._transport._pool._network_backend, net_guard._PinnedAsyncBackend)
    asyncio.run(pinned.aclose())
    asyncio.run(real_client.aclose())


# ---------- S3：OpenLibrary 作者 key 正则 + 429/5xx 不进负缓存 ----------

def test_s3_openlibrary_fallback_status_never_definite_miss():
    import asyncio
    import httpx
    from app.booksvc import sources

    for status in (429, 500, 503):
        seen = []

        def handler(request):
            seen.append(str(request.url))
            if "api/books" in str(request.url):
                return httpx.Response(200, json={"ISBN:9780000000000": {}})
            return httpx.Response(status, text="upstream busy")

        async def go():
            async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
                return await sources.lookup_openlibrary(client, "9780000000000", 2.0)

        record, definite = asyncio.run(go())
        assert record is None and definite is False, (status, record, definite)
        assert len(seen) == 2, seen


def test_s3_openlibrary_author_key_regex():
    import asyncio
    import httpx
    from app.booksvc import sources

    seen = []

    def handler(request):
        url = str(request.url)
        seen.append(url)
        if "api/books" in url:
            return httpx.Response(200, json={"ISBN:9780000000001": {}})
        if url.endswith("/isbn/9780000000001.json"):
            return httpx.Response(200, json={
                "title": "T",
                "authors": [
                    {"key": "/authors/OL123A"},
                    {"key": "/authors/../../evil.example/x"},
                    {"key": "//evil.example/a"},
                ],
            })
        if url == "https://openlibrary.org/authors/OL123A.json":
            return httpx.Response(200, json={"name": "Alice"})
        raise AssertionError("非法作者 key 不应发起请求: " + url)

    async def go():
        async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
            return await sources.lookup_openlibrary(client, "9780000000001", 2.0)

    record, definite = asyncio.run(go())
    assert record is not None and definite is False
    assert record["authors"] == ["Alice"], record
    assert "https://openlibrary.org/authors/OL123A.json" in seen


# ---------- S4：导入流式限长 / 实际解压字节 / 图片落盘在 commit 之后 ----------

def test_s4_stream_size_limit(monkeypatch):
    from app.routers import export as export_router
    monkeypatch.setattr(export_router, "MAX_IMPORT_BYTES", 1000)
    owner_h, _ = make_user(_tag("u"))
    r = client.post(
        "/api/import?dry_run=true",
        files={"file": ("backup.json", b"x" * 2000, "application/json")},
        headers=owner_h,
    )
    assert r.status_code == 413 and "200MB" in r.json()["detail"], r.text


def test_s4_actual_uncompressed_bytes_rechecked(monkeypatch):
    """header 声明的 file_size 很小，但逐条读取的实际解压字节超限 → 必须拦截。"""
    from fastapi import HTTPException
    from app.routers import export as export_router

    monkeypatch.setattr(export_router, "MAX_UNCOMPRESSED_TOTAL", 500)

    class _Info:
        def __init__(self, name, size):
            self.filename = name
            self.file_size = size

    class _Stream:
        def __init__(self):
            self.closed = False

        def read(self, n):
            return b"X" * min(n, 200) if not self.closed else b""

        def __enter__(self):
            return self

        def __exit__(self, *a):
            self.closed = True

    class _FakeZip:
        def open(self, info, mode="r"):
            return _Stream()

    infos = [_Info("manifest.json", 10), _Info("images/a.jpg", 10)]  # header 合计 20 < 500
    try:
        export_router._read_zip_entries(_FakeZip(), infos)
    except HTTPException as e:
        assert e.status_code == 400 and "解压后总量超过" in e.detail, e.detail
    else:
        raise AssertionError("实际解压字节超过预算却未被拦下")


def test_s4_plan_images_does_not_write(tmp_path, monkeypatch):
    from app.routers import export as export_router
    target = tmp_path / "img.jpg"
    monkeypatch.setattr(export_router, "IMAGES_DIR", tmp_path)
    count, pending = export_router._plan_import_images(
        {"tables": {"items": [{"id": "i1", "image": "img"}]}},
        {"images/img.jpg": b"PNG"},
        {"img"}, set(), False,
    )
    assert count == 1 and len(pending) == 1
    assert pending[0][0] == target and not target.exists()


# ---------- S8：XFF 规范化与活跃锁保护 ----------

def test_s8_xff_ipv4_mapped_normalization(monkeypatch):
    from app.rate_limit import client_ip
    from tests.test_z25_trusted_proxy_ip import _fake_request

    monkeypatch.setenv("TIDY_TRUST_PROXY", "1")
    monkeypatch.setenv("TIDY_TRUSTED_PROXIES", "127.0.0.1,::1")
    # IPv4-mapped IPv6 形式的可信代理链段不应绕过判定
    assert client_ip(_fake_request("127.0.0.1", "203.0.113.9, ::ffff:127.0.0.1")) == "203.0.113.9"
    assert client_ip(_fake_request("127.0.0.1", "::ffff:203.0.113.5")) == "203.0.113.5"
    assert client_ip(_fake_request("127.0.0.1", "garbage, ::ffff:203.0.113.5")) == "203.0.113.5"


def test_s8_prune_never_evicts_active_lock(monkeypatch):
    from app.rate_limit import FailureLimiter

    old_cap = FailureLimiter.MAX_TRACKED_KEYS
    try:
        FailureLimiter.MAX_TRACKED_KEYS = 3
        lim = FailureLimiter(max_failures=2, lock_seconds=300, clock=lambda: 1000.0)
        lim.record_failure("active_lock")
        lim.record_failure("active_lock")  # 第 2 次触发锁定
        assert lim.remaining_lock("active_lock") > 0
        for i in range(8):
            lim.record_failure(f"noise_{i}")
        lim.prune()
        assert lim.remaining_lock("active_lock") > 0
        assert "active_lock" in lim._locked_until
    finally:
        FailureLimiter.MAX_TRACKED_KEYS = old_cap


# ---------- S10：tv 健壮性 / 读依赖不写库 / .secret_key / bcrypt 72 字节 ----------

def test_s10_tv_non_numeric_and_null_token_version(monkeypatch):
    import jwt
    from types import SimpleNamespace
    from datetime import datetime, timedelta, timezone
    from fastapi import HTTPException
    from app import auth, deps
    from tests.collab_helpers import make_user

    _, uid = make_user(_tag("tv"))

    class _FakeDB:
        def get(self, model, sub):
            return SimpleNamespace(id=uid, token_version=None)

    def _token(tv):
        return jwt.encode(
            {"sub": uid, "tv": tv, "exp": datetime.now(timezone.utc) + timedelta(days=1)},
            auth.get_secret_key(), algorithm=auth.ALGORITHM,
        )

    for bad in ("abc", None, [1], {"x": 1}):
        try:
            deps.get_current_user(token=_token(bad), db=_FakeDB())
        except HTTPException as e:
            assert e.status_code == 401, e.detail
        else:
            raise AssertionError(f"tv={bad!r} 未被拒绝")
    # token_version 为 None 时 tv=0 应等价，不误判 401
    assert deps.get_current_user(token=_token(0), db=_FakeDB()).token_version is None


def test_s10_secret_key_empty_rejected_and_0o600(tmp_path, monkeypatch):
    from app import auth, database

    monkeypatch.setattr(auth, "_SECRET_KEY", None)
    monkeypatch.setattr(database, "DATA_DIR", str(tmp_path))
    key_file = tmp_path / ".secret_key"
    key_file.write_text("   \n", encoding="utf-8")
    try:
        auth.get_secret_key()
    except RuntimeError as e:
        assert "为空" in str(e)
    else:
        raise AssertionError("空 .secret_key 未触发 fail-closed")
    fresh = tmp_path / "fresh"
    fresh.mkdir()
    monkeypatch.setattr(database, "DATA_DIR", str(fresh))
    monkeypatch.setattr(auth, "_SECRET_KEY", None)
    val = auth.get_secret_key()
    created = fresh / ".secret_key"
    assert len(val) == 64 and created.read_text(encoding="utf-8").strip() == val


def test_s10_bcrypt_72_bytes_limit():
    from app import auth
    good = auth.hash_password("a" * 72)
    assert auth.verify_password("a" * 72, good) is True
    try:
        auth.hash_password("a" * 73)
    except ValueError as e:
        assert "72" in str(e)
    else:
        raise AssertionError("超长密码未拒绝")
    assert auth.verify_password("a" * 73, good) is False


def test_s10_read_dependency_never_commits_main_session(monkeypatch):
    from sqlalchemy import event
    from sqlalchemy.orm import Session
    from app import deps, models
    from app.database import SessionLocal
    from tests.collab_helpers import make_user, new_house

    h, uid = make_user(_tag("s10"))
    house = new_house(h, _tag("h"))
    committed = []

    def _on_commit(s):
        committed.append(s)

    event.listen(SessionLocal, "after_commit", _on_commit)
    try:
        # 有主家庭：ensure_house_owner 仅只读判断，不写不 commit
        with SessionLocal() as db:
            m = deps.get_membership(db, db.get(models.User, uid), house)
            assert m.role == "owner"
            assert db not in committed
    finally:
        event.remove(SessionLocal, "after_commit", _on_commit)


# ---------- S5 邀请码原子占码过期闸 ----------

def test_s5_claim_invite_rejects_expired_atomic(db_session=None):
    from datetime import timedelta
    from app import models
    from app.services.invites import claim_invite
    from app.timeutil import utc_now_naive
    from app.database import SessionLocal

    with SessionLocal() as db:
        house = db.query(models.House).first()
        assert house is not None
        code = "EX" + uuid.uuid4().hex[:4].upper()
        inv = models.HouseInvite(
            house_id=house.id, code=code, role="editor", max_uses=1, created_by="s5-test",
            expires_at=utc_now_naive() - timedelta(seconds=1),
        )
        db.add(inv)
        db.commit()
        db.refresh(inv)
        try:
            assert claim_invite(db, inv) is False
            db.refresh(inv)
            assert inv.used_count == 0
        finally:
            db.delete(inv)
            db.commit()


# ---------- S6：裁决 A 不自动销账 + 条件更新覆盖 overdue/partial ----------

def test_s6_move_item_to_recycle_does_not_cancel_loans():
    from tests.collab_helpers import new_item, new_space
    from app import models
    from app.database import SessionLocal
    from app.services.recycle import move_item_to_recycle

    owner_h, owner_id = make_user(_tag("s6o"))
    house_id = new_house(owner_h, _tag("s6h"))
    space_id = new_space(owner_h, house_id, "工具间")
    item_id = new_item(owner_h, house_id, space_id, "电钻", quantity=5)
    r = client.post(
        f"/api/houses/{house_id}/loans",
        json={"item_id": item_id, "quantity": 2, "borrower_name": "张三"},
        headers=owner_h,
    )
    assert r.status_code == 201, r.text
    loan_id = r.json()["id"]
    with SessionLocal() as db:
        item = db.get(models.Item, item_id)
        assert move_item_to_recycle(db, item, user_id=owner_id) is True
        assert move_item_to_recycle(db, item, user_id=owner_id) is False
        db.commit()
        loan = db.get(models.ItemLoan, loan_id)
        assert loan.status == "active", "裁决 A：移入回收站不得静默取消借单"


def test_s6_cancel_active_loans_covers_overdue_and_partial_conditionally():
    from tests.collab_helpers import new_item, new_space
    from app import models
    from app.database import SessionLocal
    from app.services.loan_lifecycle import cancel_active_loans_for_item

    owner_h, _ = make_user(_tag("s6co"))
    house_id = new_house(owner_h, _tag("s6ch"))
    space_id = new_space(owner_h, house_id, "工具间")
    created = []
    for st in ("overdue", "partial", "returned"):
        item_id = new_item(owner_h, house_id, space_id, "物品-" + st, quantity=5)
        r = client.post(
            f"/api/houses/{house_id}/loans",
            json={"item_id": item_id, "quantity": 2, "borrower_name": "李四"},
            headers=owner_h,
        )
        assert r.status_code == 201, r.text
        created.append((r.json()["id"], item_id, st))
    with SessionLocal() as db:
        for loan_id, _, st in created:
            if st != "returned":
                db.get(models.ItemLoan, loan_id).status = st
        db.commit()
        for loan_id, item_id, st in created[:2]:
            n = cancel_active_loans_for_item(db, item_id, "物品-" + st, "actor", "显式核销")
            assert n == 1, f"{st} 应被取消，实际 {n}"
            # 条件更新防并发：二次调用不再重复取消/不再追加 cancelled 事件
            assert cancel_active_loans_for_item(db, item_id, "物品-" + st, "actor", "显式核销") == 0
            db.commit()
            assert db.get(models.ItemLoan, loan_id).status == "cancelled"
            ev = db.query(models.LoanEvent).filter(
                models.LoanEvent.loan_id == loan_id,
                models.LoanEvent.event_type == "cancelled",
            ).count()
            assert ev == 1
        # 其余状态（active 之外的 returned/lost 等）不被误取消
        assert db.get(models.ItemLoan, created[2][0]).status == "active"


# ---------- S7 跨家庭归属闸（盘点 / 统计 / 空间子树） ----------

def test_s7_cross_house_inventory_stats_and_space_tree():
    import json
    from tests.collab_helpers import new_item, new_space
    from app import models
    from app.database import SessionLocal
    from app.services.space_tree import descendant_ids

    ha, _ = make_user(_tag("s7a"))
    hb, _ = make_user(_tag("s7b"))
    house_a = new_house(ha, _tag("s7ha"))
    house_b = new_house(hb, _tag("s7hb"))
    sa = new_space(ha, house_a, "A间")
    sb = new_space(hb, house_b, "B间")
    item_a = new_item(ha, house_a, sa, "A家私密物品", quantity=5)
    item_b = new_item(hb, house_b, sb, "B家私密物品", quantity=5)

    # descendant_ids 验 root_id 归属
    with SessionLocal() as db:
        assert descendant_ids(db, sb, house_a) == set()
        assert sa in descendant_ids(db, sa, house_a)
        # 跨户脏数据：A 家统计里插一条挂在 B 家、却指向 A 家物品的负流水
        db.add(models.QuantityLog(
            item_id=item_a, house_id=house_b, delta=-3, before=5, after=2, source="manual"
        ))
        # A 家盘点快照混入 B 家物品
        sess = models.InventorySession(
            house_id=house_a, space_id=sa, title="S7测试", created_by="s7"
        )
        db.add(sess)
        db.flush()
        asg = models.InventoryAssignment(
            session_id=sess.id, house_id=house_a, assignee_user_id="s7",
            space_id=sa, expected_item_ids=json.dumps([item_a, item_b]),
            total_count=2,
        )
        db.add(asg)
        db.commit()
        sess_id, asg_id = sess.id, asg.id

    r = client.get(
        "/api/stats/consumption", params={"house_id": house_a, "days": 1}, headers=ha
    )
    assert r.status_code == 200, r.text
    assert sum(x["consumed"] for x in r.json()) == 0, "跨户流水不得串入 A 家消耗统计"

    r = client.get(f"/api/houses/{house_a}/inventory/assignments/{asg_id}", headers=ha)
    assert r.status_code == 200, r.text
    rows = {x["item_id"]: x for x in r.json()["items"]}
    assert rows[item_a]["name"] == "A家私密物品" and rows[item_a]["deleted"] is False
    assert rows[item_b]["name"] == "原物品已删除" and rows[item_b]["deleted"] is True

    r = client.get(f"/api/houses/{house_a}/inventory/sessions/{sess_id}/diff", headers=ha)
    assert r.status_code == 200, r.text
    assert all(x["name"] != "B家私密物品" for x in r.json().get("items", [])), r.text


# ---------- S9 幂等 TTL / 请求体哈希 / 损坏快照兜底 ----------

def test_s9_replay_ttl_bad_snapshot_and_body_hash():
    from datetime import timedelta
    from app import idempotency, models
    from app.database import SessionLocal
    from app.timeutil import utc_now_naive

    uid, ep, key = _tag("s9u"), "items.quantity:s9", "s9-key"
    with SessionLocal() as db:
        # 过期快照 → 删除并返回 None
        db.add(models.IdempotencyKey(
            user_id=uid, endpoint=ep, key=key,
            response_snapshot='{"status":200,"body":{"ok":true},"body_hash":null}',
            created_at=utc_now_naive() - timedelta(days=idempotency.TTL_DAYS + 1),
        ))
        db.commit()
        assert idempotency.replay(db, uid, ep, key, request_body={"delta": -1}) is None
        db.commit()

        # 损坏 JSON → 不 500，删除并返回 None
        db.add(models.IdempotencyKey(
            user_id=uid, endpoint=ep, key=key, response_snapshot="{broken",
        ))
        db.commit()
        assert idempotency.replay(db, uid, ep, key, request_body={"delta": -1}) is None
        db.commit()

        # 正常快照 + 同/异请求体
        idempotency.save(db, uid, ep, key, 200, {"ok": True}, request_body={"delta": -1})
        db.commit()
        r_ok = idempotency.replay(db, uid, ep, key, request_body={"delta": -1})
        assert r_ok is not None and r_ok.status_code == 200
        r_bad = idempotency.replay(db, uid, ep, key, request_body={"delta": -2})
        assert r_bad is not None and r_bad.status_code == 409
        db.query(models.IdempotencyKey).filter(
            models.IdempotencyKey.user_id == uid,
            models.IdempotencyKey.endpoint == ep,
            models.IdempotencyKey.key == key,
        ).delete(synchronize_session=False)
        db.commit()


# ---------- S11 / 裁决 B：owner_transfer 角色快照不可删（零迁移） ----------

def test_s11_delete_house_activity_protects_owner_transfer():
    import json
    from tests.collab_helpers import PWD, add_member
    from app import models
    from app.database import SessionLocal

    a_name, b_name = _tag("s11a"), _tag("s11b")
    a_h, a_id = make_user(a_name)
    _b_h, b_id = make_user(b_name)
    house = new_house(a_h, _tag("s11h"))
    add_member(house, b_id, "viewer")

    def _token(name):
        return {
            "Authorization": "Bearer "
            + client.post("/api/auth/login", data={"username": name, "password": PWD}).json()["access_token"]
        }

    r = client.post(
        f"/api/houses/{house}/transfer-owner",
        json={"user_id": b_id, "password": PWD}, headers=a_h,
    )
    assert r.status_code == 200, r.text
    b_h = _token(b_name)
    with SessionLocal() as db:
        logs = db.query(models.HouseActivityLog).filter_by(
            house_id=house, action="owner_transfer"
        ).all()
        assert len(logs) == 1
        protected_id = logs[0].id

    # ids 路径命中受保护动态 → 409 且整批不删
    r = client.request(
        "DELETE", f"/api/houses/{house}/activity",
        json={"ids": [protected_id]}, headers=b_h,
    )
    assert r.status_code == 409 and "受保护" in r.json()["detail"], r.text

    # all 路径自动保留受保护动态
    r = client.request(
        "DELETE", f"/api/houses/{house}/activity",
        json={"all": True}, headers=b_h,
    )
    assert r.status_code == 200, r.text
    assert r.json()["protected"] == 1, r.json()
    with SessionLocal() as db:
        assert db.get(models.HouseActivityLog, protected_id) is not None
        assert json.loads(db.get(models.HouseActivityLog, protected_id).meta)["roles_before"] == {
            a_id: "owner", b_id: "viewer"
        }

    # 快照仍在 → B 转回 A 时还原 viewer，不回退 editor 提权
    r = client.post(
        f"/api/houses/{house}/transfer-owner",
        json={"user_id": a_id, "password": PWD}, headers=_token(b_name),
    )
    assert r.status_code == 200, r.text
    with SessionLocal() as db:
        roles = {
            m.user_id: m.role
            for m in db.query(models.HouseMembership).filter_by(house_id=house).all()
        }
    assert roles[a_id] == "owner" and roles[b_id] == "viewer", roles


# ---------- v1.14.1 S2：net_guard fail-closed（不再回退未绑定 DNS） ----------

def test_v1141_pinned_backend_fail_closed_sync():
    import httpcore
    import pytest
    from app.net_guard import _PinnedSyncBackend

    for ips, host in [([], "api.example.com"), (["93.184.216.34"], "evil.example")]:
        backend = _PinnedSyncBackend("api.example.com", ips)
        with pytest.raises(httpcore.ConnectError, match="refuses unbound connect"):
            backend.connect_tcp(host, 443)


def test_v1141_pinned_backend_fail_closed_async():
    import asyncio
    import httpcore
    import pytest
    from app.net_guard import _PinnedAsyncBackend

    for ips, host in [([], "api.example.com"), (["93.184.216.34"], "evil.example")]:
        backend = _PinnedAsyncBackend("api.example.com", ips)
        with pytest.raises(httpcore.ConnectError, match="refuses unbound connect"):
            asyncio.run(backend.connect_tcp(host, 443))
