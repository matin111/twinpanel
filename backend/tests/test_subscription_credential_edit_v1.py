"""Regression checks for admin credential edits without contacting production nodes."""
import ast
import asyncio
from pathlib import Path
from typing import Any
from unittest.mock import AsyncMock

import pytest

ROOT = Path(__file__).resolve().parents[1] / "app" / "routers"
FAST = ROOT / "subscription_admin_edit_fast_v1.py"
LIFECYCLE = ROOT / "subscription_protocol_lifecycle_v3.py"


class HTTPException(Exception):
    def __init__(self, status_code, detail):
        self.status_code = status_code
        self.detail = detail


def run_credential_edit(result):
    lifecycle = AsyncMock(return_value=result)
    tree = ast.parse(FAST.read_text(encoding="utf-8"))
    function = next(node for node in tree.body if isinstance(node, ast.AsyncFunctionDef)
                    and node.name == "_apply_credential_edit")
    namespace = {"Any": Any, "Session": object, "HTTPException": HTTPException,
                 "admin_edit_subscription_protocol_lifecycle_v3": lifecycle}
    exec(compile(ast.Module(body=[function], type_ignores=[]), str(FAST), "exec"), namespace)
    session = object()
    payload = {"account_password": "test-only-password"}
    async def run():
        try:
            return await namespace["_apply_credential_edit"](123, payload, session)
        finally:
            lifecycle.assert_awaited_once_with(subscription_id=123, payload=payload, db=session)
    return asyncio.run(run())


def test_success_only_after_lifecycle_confirms():
    result = run_credential_edit({"ok": True, "subscription_id": 123})
    assert result == {"ok": True, "subscription_id": 123, "queued": False, "credential_change": True}


def test_partial_failure_is_not_reported_as_success():
    with pytest.raises(HTTPException) as error:
        run_credential_edit({"ok": False, "provision_errors": [{"error": "test failure"}]})
    assert error.value.status_code == 502


def test_fast_route_awaits_rotation_not_background():
    code = FAST.read_text(encoding="utf-8")
    assert "return await _apply_credential_edit(" in code
    assert "_legacy_edit_background" not in code
    assert 'background_tasks.add_task(_reconcile_snapshot_background' in code


def test_lifecycle_handles_manual_and_shared_login_retry():
    code = LIFECYCLE.read_text(encoding="utf-8")
    assert "if plan is None and sub.plan_id is not None:" in code
    assert "set(ALL_PROTOCOL_KEYS)" in code
    assert "not (same_plan and node_id in old_target_node_ids)" in code
    assert 'shared_login_changed = username_changed or password_changed or "account_password" in payload' in code
    assert "if shared_login_changed and protocol in SUBSCRIPTION_BOUND_SINGBOX_PROTOCOLS:" in code


def test_password_only_rotation_has_durable_queue_and_no_ssh():
    path = ROOT.parent / "services" / "admin_password_rotation_v2.py"
    code = path.read_text(encoding="utf-8")
    ast.parse(code)
    assert 'command_type="restore_subscription"' in code
    assert "sub.account_password_encrypted = password" in code
    assert "ssh_connect" not in code
    assert "persist_password_rotation(" in FAST.read_text(encoding="utf-8")


def test_rotation_preserves_unrelated_shadowtls_inner_password():
    import json
    path = ROOT.parent / "services" / "admin_password_rotation_v2.py"
    tree = ast.parse(path.read_text(encoding="utf-8"))
    fn = next(node for node in tree.body if isinstance(node, ast.FunctionDef)
              and node.name == "rotate_delivery_item")
    ns = {"json": json}
    exec(compile(ast.Module(body=[fn], type_ignores=[]), str(path), "exec"), ns)
    outer = {"type": "shadowtls", "password": "old", "tls": {"enabled": True}}
    inner = {"type": "shadowsocks", "password": "independent"}
    item = {"username": "node-alias", "outbound": outer,
            "config": json.dumps({"outbounds": [inner, outer]})}
    updated = ns["rotate_delivery_item"](item, "shadowtls", "new-password")
    assert updated["username"] == "node-alias"
    assert updated["outbound"]["password"] == "new-password"
    assert updated["outbound"]["tls"] == outer["tls"]
    assert json.loads(updated["config"])["outbounds"][0] == inner
    assert json.loads(updated["config"])["outbounds"][1]["password"] == "new-password"
    assert item["outbound"]["password"] == "old"
    assert ns["rotate_delivery_item"]({"username": "alias", "password": "old"}, "cisco", "new") == {"username": "alias", "password": "new"}
