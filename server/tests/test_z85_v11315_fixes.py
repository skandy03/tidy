# -*- coding: utf-8 -*-
"""v1.13.15 批次 1：服务端防御与脚本守卫（G1 extend_loan 空值防御）。"""
import os
import re
import shutil
import subprocess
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


def _backup_script_path():
    return os.path.normpath(
        os.path.join(
            os.path.dirname(__file__), "..", "..", "scripts", "backup.sh"
        )
    )


def test_g2_backup_script_structure_guard():
    with open(_backup_script_path(), encoding="utf-8") as f:
        src = f.read().replace("\r\n", "\n")
    stop_idx = src.index('docker stop "$CONTAINER"')
    for token in ['case "$KEEP" in', 'if [ "$KEEP" -lt 1 ]', "exit 1"]:
        assert src.index(token) < stop_idx, f"{token} 必须早于 docker stop"
    assert "umask 077" in src
    assert 'tar czf "$OUT_TMP"' in src and 'mv -f "$OUT_TMP" "$OUT"' in src


@pytest.mark.skipif(shutil.which("sh") is None, reason="no POSIX sh")
def test_g2_backup_script_rejects_bad_keep_without_stopping(tmp_path):
    sh = shutil.which("sh")
    # Windows 下转为 LF 落盘避免 CRLF 影响 shell 解析；权限位断言仅 POSIX 执行
    script = tmp_path / "backup.sh"
    with open(_backup_script_path(), encoding="utf-8") as f:
        body = f.read().replace("\r\n", "\n")
    script.write_text(body, encoding="utf-8", newline="\n")

    fakebin = tmp_path / "bin"
    fakebin.mkdir()
    docker_log = tmp_path / "docker_calls.log"
    fake_docker = fakebin / "docker"
    def _posix(s):
        t = str(s).replace(chr(92), "/")
        if len(t) >= 2 and t[1] == ":":
            t = "/" + t[0].lower() + t[2:]
        return t

    fake_docker.write_text(
        "#!/bin/sh\necho \"$@\" >> \"" + _posix(docker_log) + "\"\nexit 0\n",
        encoding="utf-8",
    )
    os.chmod(fake_docker, 0o755)

    data_dir = tmp_path / "data"
    data_dir.mkdir()
    (data_dir / "tidy.db").write_text("fake", encoding="utf-8")

    wrapper = 'export PATH="$1:$PATH"; shift; exec sh "$@"'
    base_cmd =     base_cmd = [sh, "-c", wrapper, "v11315-sh", _posix(fakebin), _posix(script), _posix(data_dir)]

    for bad in ("0", "-1", "abc", "1.5"):
        r = subprocess.run(
            base_cmd + [bad, "tidy-fake"],
            capture_output=True, text=True, timeout=30,
        )
        assert r.returncode != 0, f"KEEP={bad!r} 不应成功"
        assert not docker_log.exists(), f"KEEP={bad!r} 不应调用 docker"

    # 合法 KEEP=2：真打包、不报错（轮转只留 2 份）
    r = subprocess.run(
        base_cmd + ["2", "tidy-fake"],
        capture_output=True, text=True, timeout=60,
    )
    assert r.returncode == 0, r.stderr + r.stdout
    assert (data_dir.parent / "tidy-backups").is_dir()
    assert docker_log.exists(), "合法 KEEP 应正常调用 docker"
    if os.name != "nt":
        mode = (data_dir.parent / "tidy-backups").stat().st_mode & 0o777
        assert mode == 0o700, oct(mode)
