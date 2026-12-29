# -*- coding: utf-8 -*-
"""v1.13.15 批次 1：服务端防御与脚本守卫（G1 extend_loan 空值防御）。"""
import os
import re
import uuid
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

import pytest
from fastapi import HTTPException

from app.routers import loans as loans_router
from tests.collab_helpers import client, make_user, new_house, new_item, new_space


def _tag(prefix: str) -> str:
    return f"z85-{prefix}-{uuid.uuid4().hex[:8]}"


def test_g1_extend_http_invalid_inputs_not_500():
    """HTTP 入口：due_date=null 仍 422；空串/非法日期按既有契约 4xx；均不出现 500。"""
    owner_h, _ = make_user(_tag("owner"))
    house = new_house(owner_h, _tag("house"))
    room = new_space(owner_h, house, _tag("room"))
    item = new_item(owner_h, house, room, _tag("item"))
    r = client.post(
        f"/api/houses/{house}/loans",
        json={"item_id": item, "borrower_name": _tag("b"), "quantity": 1},
        headers=owner_h,
    )
    assert r.status_code == 201, r.text
    loan_id = r.json()["id"]
    url = f"/api/houses/{house}/loans/{loan_id}/extend"

    r_null = client.post(url, json={"due_date": None}, headers=owner_h)
    assert r_null.status_code == 422, r_null.text

    r_empty = client.post(url, json={"due_date": ""}, headers=owner_h)
    assert 400 <= r_empty.status_code < 500, r_empty.text

    r_bad = client.post(url, json={"due_date": "not-a-date"}, headers=owner_h)
    assert 400 <= r_bad.status_code < 500, r_bad.text

    # 防御未误伤正常延期
    ok = client.post(url, json={"due_date": "2027-12-31"}, headers=owner_h)
    assert ok.status_code == 200 and ok.json()["due_date"] == "2027-12-31", ok.text


def test_g1_extend_internal_none_due_date_400():
    """内部直调路由函数时 due_date=None 走 400 分支，而不是 due_date < today TypeError。"""
    fake_loan = SimpleNamespace(status="active")
    body = SimpleNamespace(due_date=None, tz_offset_minutes=0, note=None)
    with patch.object(loans_router, "_get_loan_or_404", return_value=fake_loan):
        with pytest.raises(HTTPException) as ei:
            loans_router.extend_loan(
                loan_id="L1",
                house_id="H1",
                body=body,
                idempotency_key=None,
                db=MagicMock(),
                m=SimpleNamespace(user_id="U1"),
            )
    assert ei.value.status_code == 400


def test_m6_images_load_image_single_definition():
    path = os.path.normpath(
        os.path.join(os.path.dirname(__file__), "..", "app", "routers", "images.py")
    )
    with open(path, encoding="utf-8") as f:
        src = f.read()
    assert len(re.findall(r"^def _load_image\s*\(", src, re.M)) == 1
