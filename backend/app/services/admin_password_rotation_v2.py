"""Short transaction for a password-only edit; no SSH or unrelated identity rotation."""
from __future__ import annotations

import json

from fastapi import HTTPException

from ..models import ProtocolCredential
from ..subscription_enforcement import queue_subscription_enforcement

SHARED_PROTOCOLS = frozenset({"cisco", "l2tp", "naive", "shadowtls"})
ROTATION_REASON = "admin_password_rotation_v2"


def rotate_delivery_item(item, protocol, password):
    """Update only the shared password, preserving aliases, TLS and inner keys."""
    item = dict(item)
    if protocol in {"cisco", "l2tp"}:
        item["password"] = password
        return item
    outbound_type = "socks" if protocol == "socks5" else protocol
    if "password" in item:
        item["password"] = password
    outbound = item.get("outbound")
    if not isinstance(outbound, dict) or outbound.get("type") != outbound_type:
        raise ValueError("missing shared-password outbound")
    item["outbound"] = {**outbound, "password": password}
    config = json.loads(item["config"])
    matches = [row for row in config["outbounds"] if row.get("type") == outbound_type]
    if len(matches) != 1:
        raise ValueError("ambiguous shared-password outbound")
    matches[0]["password"] = password
    item["config"] = json.dumps(config, ensure_ascii=False, indent=2)
    return item


def persist_password_rotation(db, sub, protocols, node_ids, password):
    from ..routers import account_delivery as ad

    if len(password) < 4 or len(password) > 128 or any(ch.isspace() for ch in password):
        raise HTTPException(status_code=422, detail="رمز عبور باید بین ۴ تا ۱۲۸ کاراکتر و بدون فاصله باشد")
    old_password = str(sub.account_password_encrypted or "")
    old_username = str(sub.account_username or "")
    rows = db.query(ProtocolCredential).filter(
        ProtocolCredential.subscription_id == int(sub.id),
        ProtocolCredential.protocol.in_(sorted(set(protocols) & (SHARED_PROTOCOLS | {"socks5"}))),
    ).all()
    commands = 0
    targets = set(node_ids)
    sub.account_password_encrypted = password
    for credential in rows:
        protocol = str(credential.protocol)
        secret = ad._dec(credential.secret_encrypted)
        # Legacy SOCKS5 can have independent credentials; do not rotate them.
        if protocol == "socks5" and not (
            isinstance(secret, dict)
            and secret.get("username") == old_username
            and secret.get("password") == old_password
        ):
            continue
        items = ad._dec(credential.config_text_encrypted)
        if not isinstance(secret, dict) or not isinstance(items, list):
            raise HTTPException(status_code=409, detail="اطلاعات اتصال ذخیره‌شده ناقص است؛ تغییر رمز ثبت نشد")
        updated = []
        active_nodes = set()
        try:
            for item in items:
                if not isinstance(item, dict):
                    raise ValueError("invalid item")
                updated.append(rotate_delivery_item(item, protocol, password))
                node_id = int(item.get("node_id") or 0)
                if node_id in targets:
                    active_nodes.add(node_id)
        except (ValueError, TypeError, KeyError, AttributeError):
            raise HTTPException(status_code=409, detail="کانفیگ ذخیره‌شده قابل بروزرسانی نیست؛ تغییر رمز ثبت نشد") from None
        credential.secret_encrypted = ad._enc({**secret, "password": password})
        credential.config_text_encrypted = ad._enc(updated)
        # Only queue already-issued active identities. The existing worker
        # checks current entitlement before restoring, including suspension.
        if credential.is_active and active_nodes:
            db.flush()
            result = queue_subscription_enforcement(
                db, sub, command_type="restore_subscription",
                reason=ROTATION_REASON, protocols=[protocol],
                node_ids=sorted(active_nodes),
            )
            count = int(result.get("commands_created") or 0)
            if count != len(active_nodes):
                raise HTTPException(status_code=503, detail="ثبت صف همگام‌سازی رمز انجام نشد")
            commands += count
    return commands
