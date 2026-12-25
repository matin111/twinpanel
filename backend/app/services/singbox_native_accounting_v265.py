from __future__ import annotations

import asyncio
import hashlib
import base64
import fcntl
import json
import re
import shlex
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

from fastapi import HTTPException
from sqlalchemy import or_

from ..database import SessionLocal
from ..models import Node, NodeType, NodeStatus, Plan, Subscription
from ..modern_protocol_runtime import CONFIG_PATH, SERVICE_NAME, STATE_PATH
from ..modern_protocol_runtime_v2 import TAGS
from ..node_runtime_connection import connect_protocol_runtime
from ..quota_models import QuotaCursor, QuotaSession
from ..subscription_override_models import effective_device_limit
from . import modern_quota_runtime_v257 as canonical
from .quota_node_sync import build_node_devices
from .shadowtls_2022_identity_v1 import NEW_INNER_TAG as SHADOWTLS_IDENTITY_INNER_TAG


# ShadowTLS v3 is authenticated at the outer inbound, but its detour goes
# through a single shared Shadowsocks credential. The sing-box connection API
# records the inner user as empty, so it cannot authenticate which subscriber
# owns a byte or session. NEVER advertise per-subscriber capabilities here.
# Reenable only after a real identity-preserving, end-to-end tested collector.
SINGBOX_UNATTRIBUTABLE_PROTOCOLS = frozenset({"shadowtls"})
SINGBOX_ACCOUNTING_PROTOCOLS = frozenset(
    {"hysteria2", "tuic", "anytls", "naive", "snell", "socks5", "shadowtls"}
)
SHADOWTLS_INNER_TAG = "twinpanel-shadowtls-inner"
SINGBOX_ACCOUNTING_INTERVAL_SECONDS = 5.0
SINGBOX_ACCOUNTING_LOCK = Path("/run/twinpanel-singbox-quota-v265.lock")
SINGBOX_API_TAG = "twinpanel-accounting-api"
SINGBOX_API_LISTEN = "127.0.0.1"
SINGBOX_API_PORT = 19092
SINGBOX_CLOSED_RETENTION_LIMIT = 1000


def activate_singbox_capabilities() -> None:
    """Advertise only capabilities backed by this native collector."""

    canonical.PRESENCE_ACCOUNTING_PROTOCOLS = frozenset(
        set(canonical.PRESENCE_ACCOUNTING_PROTOCOLS) | (set(SINGBOX_ACCOUNTING_PROTOCOLS) - {"shadowtls"})
    )
    canonical.TRAFFIC_ACCOUNTING_PROTOCOLS = frozenset(
        set(canonical.TRAFFIC_ACCOUNTING_PROTOCOLS) | (set(SINGBOX_ACCOUNTING_PROTOCOLS) - {"shadowtls"})
    )


def shadowtls_attribution_diagnostic(snapshot: dict[str, Any]) -> dict[str, Any]:
    """Never equate shared-inner flows with authenticated user sessions."""
    rows = snapshot.get("rows")
    if not isinstance(rows, list):
        raise ValueError("singbox_snapshot_contract_invalid")
    active_inner = [
        row for row in rows
        if isinstance(row, dict)
        and row.get("inbound") == SHADOWTLS_INNER_TAG
        and row.get("inbound_type") == "shadowsocks"
        and not _safe_int(row.get("closed_at_ms"))
    ]
    missing_identity = sum(not str(row.get("user") or "").strip() for row in active_inner)
    return {
        "collector": "shadowtls-attribution-integrity",
        "status": "unattributable_shared_inner" if missing_identity else "no_unattributed_inner_flows",
        "active_inner_connections": len(active_inner),
        "unattributable_connections": missing_identity,
        "per_subscriber_presence_supported": False,
        "per_subscriber_traffic_supported": False,
        "device_limit_verifiable": False,
    }


def _metered_inbound(protocol: str) -> tuple[str, str]:
    """Only the SS2022 multiuser inner has attributable ShadowTLS bytes.

    The original shared AES-GCM inner continues to work, but its blank
    usernames must NEVER count as an account's online session or usage.
    """
    if protocol == "shadowtls":
        return SHADOWTLS_IDENTITY_INNER_TAG, "shadowsocks"
    return str(TAGS.get(protocol) or ""), ("socks" if protocol == "socks5" else protocol)


def singbox_identity_integrity_audit(
    snapshot: dict[str, Any],
    protocol: str,
    devices: list[dict[str, Any]],
) -> dict[str, Any]:
    """Read-only attribution audit; never alter client sessions or counters.

    Connection count is intentionally distinct from unique subscriber count.
    This is telemetry integrity information, NOT an admission decision.
    """
    protocol = str(protocol or "").strip().lower()
    if protocol not in SINGBOX_ACCOUNTING_PROTOCOLS:
        raise ValueError("unsupported_singbox_identity_audit_protocol")
    rows = snapshot.get("rows")
    if not isinstance(rows, list):
        raise ValueError("singbox_snapshot_contract_invalid")
    known = {
        str(d.get("telemetry_identity") or d.get("identity") or "").strip()
        for d in devices
    }
    known.discard("")
    expected_tag, expected_type = _metered_inbound(protocol)
    active = [
        row for row in rows
        if isinstance(row, dict)
        and str(row.get("inbound") or "") == expected_tag
        and str(row.get("inbound_type") or "").lower() == expected_type
        and not _safe_int(row.get("closed_at_ms"))
    ]
    attributed = [
        row for row in active
        if str(row.get("user") or "").strip() in known
    ]
    active_identities = {
        str(row.get("user") or "").strip() for row in attributed
    }
    missing_identity = sum(not str(r.get("user") or "").strip() for r in active)
    unknown_identity = len(active) - len(attributed) - missing_identity
    # Do not log usernames, client IPs or source credentials.
    return {
        "collector": f"singbox-{protocol}-identity-integrity",
        "protocol": protocol,
        "active_connections": len(active),
        "attributed_connections": len(attributed),
        "distinct_online_credentials": len(active_identities),
        "multi_connection_count": max(len(attributed) - len(active_identities), 0),
        "missing_identity": missing_identity,
        "unknown_identity": unknown_identity,
        "canonical_session_count_may_understate_connections": (
            len(attributed) > len(active_identities)
        ),
        "per_device_limit_verified": False,
    }


def _utcnow() -> datetime:
    return datetime.now(timezone.utc)


def _safe_int(value: Any) -> int:
    try:
        return max(int(value or 0), 0)
    except (TypeError, ValueError):
        return 0


async def _run_node_command(
    conn,
    script: str,
    *,
    timeout: float,
) -> tuple[bool, str]:
    try:
        result = await conn.run(
            "bash -lc " + shlex.quote(script),
            check=False,
            timeout=timeout,
        )
    except Exception as exc:
        return False, f"{type(exc).__name__}:{exc}"

    stdout = str(getattr(result, "stdout", "") or "")
    stderr = str(getattr(result, "stderr", "") or "")
    output = stdout + (("\n" + stderr) if stderr else "")
    return int(getattr(result, "exit_status", 1)) == 0, output.strip()


def _api_mutation_script() -> str:
    """Build the idempotent node-local loopback API mutation."""

    return f'''from __future__ import annotations
import json
import os
import secrets

CONFIG = {CONFIG_PATH!r}
STATE = {STATE_PATH!r}
TAG = {SINGBOX_API_TAG!r}
LISTEN = {SINGBOX_API_LISTEN!r}
PORT = {SINGBOX_API_PORT!r}


def load(path, default):
    try:
        with open(path, "r", encoding="utf-8") as handle:
            return json.load(handle)
    except FileNotFoundError:
        return default


with open(CONFIG, "r", encoding="utf-8") as handle:
    doc = json.load(handle)
if not isinstance(doc, dict):
    raise SystemExit("sing-box config is not an object")

state = load(STATE, {{}})
if not isinstance(state, dict):
    state = {{}}

services = doc.get("services")
if not isinstance(services, list):
    services = []
existing = next(
    (
        item for item in services
        if isinstance(item, dict) and item.get("tag") == TAG
    ),
    None,
)

api_state = state.get("accounting_api")
if not isinstance(api_state, dict):
    api_state = {{}}
secret = str(api_state.get("secret") or "").strip()
if not secret and isinstance(existing, dict):
    secret = str(existing.get("secret") or "").strip()
if not secret:
    secret = secrets.token_urlsafe(48)

desired = {{
    "type": "api",
    "tag": TAG,
    "listen": LISTEN,
    "listen_port": PORT,
    "secret": secret,
}}
config_changed = existing != desired
if isinstance(existing, dict):
    if config_changed:
        existing.clear()
        existing.update(desired)
else:
    services.append(desired)
    config_changed = True
doc["services"] = services

new_api_state = {{
    "tag": TAG,
    "listen": LISTEN,
    "port": PORT,
    "secret": secret,
}}
state_changed = api_state != new_api_state
state["accounting_api"] = new_api_state

if config_changed:
    with open(CONFIG + ".accounting-api-new", "w", encoding="utf-8") as handle:
        json.dump(doc, handle, ensure_ascii=False, indent=2)
        handle.write("\\n")
    os.chmod(CONFIG + ".accounting-api-new", 0o600)
if config_changed or state_changed:
    with open(STATE + ".accounting-api-new", "w", encoding="utf-8") as handle:
        json.dump(state, handle, ensure_ascii=False, indent=2)
        handle.write("\\n")
    os.chmod(STATE + ".accounting-api-new", 0o600)

print("CONFIG_CHANGED=" + ("1" if config_changed else "0"))
print("STATE_CHANGED=" + ("1" if state_changed else "0"))
'''


async def ensure_singbox_accounting_api(conn) -> tuple[bool, bool, str | None]:
    encoded = base64.b64encode(_api_mutation_script().encode("utf-8")).decode("ascii")
    script = f'''set -eu
command -v /usr/local/bin/twinpanel-sing-box >/dev/null
test -s {shlex.quote(CONFIG_PATH)}
result="$(printf '%s' {shlex.quote(encoded)} | base64 -d | python3)"
printf '%s\\n' "$result"
config_changed=0
state_changed=0
printf '%s\\n' "$result" | grep -q '^CONFIG_CHANGED=1$' && config_changed=1 || true
printf '%s\\n' "$result" | grep -q '^STATE_CHANGED=1$' && state_changed=1 || true

if [ "$config_changed" = 1 ]; then
  /usr/local/bin/twinpanel-sing-box check -c {shlex.quote(CONFIG_PATH + '.accounting-api-new')}
  stamp="$(date +%Y%m%d-%H%M%S)"
  cfg_backup={shlex.quote(CONFIG_PATH)}.bak-accounting-api-$stamp
  state_backup={shlex.quote(STATE_PATH)}.bak-accounting-api-$stamp
  cp -a {shlex.quote(CONFIG_PATH)} "$cfg_backup"
  had_state=0
  if [ -s {shlex.quote(STATE_PATH)} ]; then
    cp -a {shlex.quote(STATE_PATH)} "$state_backup"
    had_state=1
  fi
  mv {shlex.quote(CONFIG_PATH + '.accounting-api-new')} {shlex.quote(CONFIG_PATH)}
  if [ -s {shlex.quote(STATE_PATH + '.accounting-api-new')} ]; then
    mv {shlex.quote(STATE_PATH + '.accounting-api-new')} {shlex.quote(STATE_PATH)}
  fi
  chmod 600 {shlex.quote(CONFIG_PATH)} {shlex.quote(STATE_PATH)}
  if ! systemctl restart {shlex.quote(SERVICE_NAME)}.service; then
    cp -a "$cfg_backup" {shlex.quote(CONFIG_PATH)}
    if [ "$had_state" = 1 ]; then
      cp -a "$state_backup" {shlex.quote(STATE_PATH)}
    else
      rm -f {shlex.quote(STATE_PATH)}
    fi
    systemctl restart {shlex.quote(SERVICE_NAME)}.service || true
    exit 51
  fi
elif [ "$state_changed" = 1 ]; then
  mv {shlex.quote(STATE_PATH + '.accounting-api-new')} {shlex.quote(STATE_PATH)}
  chmod 600 {shlex.quote(STATE_PATH)}
fi
systemctl is-active --quiet {shlex.quote(SERVICE_NAME)}.service
'''
    ok, output = await _run_node_command(conn, script, timeout=30)
    if not ok:
        return False, False, output[-900:] or "singbox_accounting_api_setup_failed"
    return True, "CONFIG_CHANGED=1" in output, None


async def verified_singbox_snapshot_or_repair(
    conn,
) -> tuple[bool, bool, dict[str, Any] | None, str | None]:
    """Prioritize read-only real counters; use legacy node repair if needed.

    This cannot fabricate traffic, authenticate an unknown username, or
    restart a healthy node's VPN service. A repaired API must be read back
    successfully before a collector is allowed to attribute any traffic.
    """
    ok, snapshot, original_error = await collect_singbox_snapshot(conn)
    if ok and snapshot is not None:
        return True, False, snapshot, None

    api_ok, api_changed, api_error = await ensure_singbox_accounting_api(conn)
    if not api_ok:
        return False, api_changed, None, (
            api_error or original_error or "singbox_accounting_api_unavailable"
        )

    ok, snapshot, error = await collect_singbox_snapshot(conn)
    if not ok or snapshot is None:
        return False, api_changed, None, (
            error or "singbox_snapshot_unavailable_after_repair"
        )
    return True, api_changed, snapshot, None


def _snapshot_script() -> str:
    """Build a node-local exact protobuf reader for the initial gRPC-Web frame."""

    return f'''from __future__ import annotations
import http.client
import json
import struct
import subprocess
import time

STATE = {STATE_PATH!r}
HOST = {SINGBOX_API_LISTEN!r}
PORT = {SINGBOX_API_PORT!r}
SERVICE = {SERVICE_NAME!r}
MAX_FRAME = 32 * 1024 * 1024


def read_varint(data, offset):
    value = 0
    shift = 0
    while True:
        if offset >= len(data) or shift >= 70:
            raise ValueError("invalid protobuf varint")
        byte = data[offset]
        offset += 1
        value |= (byte & 0x7f) << shift
        if not (byte & 0x80):
            return value, offset
        shift += 7


def fields(data):
    offset = 0
    while offset < len(data):
        key, offset = read_varint(data, offset)
        number = key >> 3
        wire = key & 7
        if number <= 0:
            raise ValueError("invalid protobuf field")
        if wire == 0:
            value, offset = read_varint(data, offset)
        elif wire == 1:
            if offset + 8 > len(data):
                raise ValueError("truncated fixed64")
            value = data[offset:offset + 8]
            offset += 8
        elif wire == 2:
            size, offset = read_varint(data, offset)
            if offset + size > len(data):
                raise ValueError("truncated bytes")
            value = data[offset:offset + size]
            offset += size
        elif wire == 5:
            if offset + 4 > len(data):
                raise ValueError("truncated fixed32")
            value = data[offset:offset + 4]
            offset += 4
        else:
            raise ValueError("unsupported protobuf wire type")
        yield number, wire, value


def text(value):
    return bytes(value).decode("utf-8", errors="strict")


def parse_connection(data):
    row = {{
        "id": "",
        "inbound": "",
        "inbound_type": "",
        "source": "",
        "user": "",
        "created_at_ms": 0,
        "closed_at_ms": 0,
        "uplink_total": 0,
        "downlink_total": 0,
    }}
    for number, wire, value in fields(data):
        if wire == 2 and number == 1:
            row["id"] = text(value)
        elif wire == 2 and number == 2:
            row["inbound"] = text(value)
        elif wire == 2 and number == 3:
            row["inbound_type"] = text(value)
        elif wire == 2 and number == 6:
            row["source"] = text(value)
        elif wire == 2 and number == 10:
            row["user"] = text(value)
        elif wire == 0 and number == 12:
            row["created_at_ms"] = int(value)
        elif wire == 0 and number == 13:
            row["closed_at_ms"] = int(value)
        elif wire == 0 and number == 16:
            row["uplink_total"] = int(value)
        elif wire == 0 and number == 17:
            row["downlink_total"] = int(value)
    return row


def parse_event(data):
    event_id = ""
    connection = None
    for number, wire, value in fields(data):
        if wire == 2 and number == 2:
            event_id = text(value)
        elif wire == 2 and number == 3:
            connection = parse_connection(value)
    if connection is None:
        return None
    if not connection["id"]:
        connection["id"] = event_id
    return connection


def parse_events(data):
    rows = []
    reset = False
    for number, wire, value in fields(data):
        if wire == 2 and number == 1:
            row = parse_event(value)
            if row is not None:
                rows.append(row)
        elif wire == 0 and number == 2:
            reset = bool(value)
    return reset, rows


def runtime_epoch():
    try:
        value = subprocess.check_output(
            ["systemctl", "show", SERVICE + ".service", "-p", "ActiveEnterTimestampMonotonic", "--value"],
            text=True,
            timeout=2,
        ).strip()
    except Exception:
        value = ""
    if value and value != "0":
        return "systemd-" + value
    try:
        pid = subprocess.check_output(
            ["systemctl", "show", SERVICE + ".service", "-p", "MainPID", "--value"],
            text=True,
            timeout=2,
        ).strip()
        if pid and pid != "0":
            with open("/proc/" + pid + "/stat", "r", encoding="utf-8") as handle:
                parts = handle.read().split()
            if len(parts) > 21:
                return "proc-" + parts[21]
    except Exception:
        pass
    raise RuntimeError("sing-box runtime epoch unavailable")


with open(STATE, "r", encoding="utf-8") as handle:
    state = json.load(handle)
api_state = state.get("accounting_api") if isinstance(state, dict) else None
if not isinstance(api_state, dict):
    raise SystemExit("accounting API state missing")
secret = str(api_state.get("secret") or "").strip()
if not secret:
    raise SystemExit("accounting API secret missing")

body = b"\\x00" + struct.pack(">I", 0)
connection = http.client.HTTPConnection(HOST, PORT, timeout=5)
connection.request(
    "POST",
    "/daemon.StartedService/SubscribeConnections",
    body=body,
    headers={{
        "Content-Type": "application/grpc-web+proto",
        "Accept": "application/grpc-web+proto",
        "X-Grpc-Web": "1",
        "TE": "trailers",
        "Authorization": "Bearer " + secret,
    }},
)
response = connection.getresponse()
if response.status != 200:
    raise RuntimeError("sing-box API HTTP status " + str(response.status))
header = response.read(5)
if len(header) != 5:
    raise RuntimeError("sing-box API initial frame missing")
flags = header[0]
size = struct.unpack(">I", header[1:])[0]
if flags & 0x80:
    raise RuntimeError("sing-box API returned trailers before snapshot")
if flags & 0x01:
    raise RuntimeError("compressed sing-box API frame unsupported")
if size > MAX_FRAME:
    raise RuntimeError("sing-box API frame too large")
payload = response.read(size)
if len(payload) != size:
    raise RuntimeError("truncated sing-box API frame")
connection.close()
reset, rows = parse_events(payload)
if not reset:
    raise RuntimeError("sing-box API initial snapshot missing reset marker")
print(json.dumps({{
    "epoch": runtime_epoch(),
    "snapshot_ms": int(time.time() * 1000),
    "reset": True,
    "rows": rows,
}}, separators=(",", ":")))
'''


async def collect_singbox_snapshot(
    conn,
) -> tuple[bool, dict[str, Any] | None, str | None]:
    encoded = base64.b64encode(_snapshot_script().encode("utf-8")).decode("ascii")
    ok, output = await _run_node_command(
        conn,
        f"printf '%s' {shlex.quote(encoded)} | base64 -d | python3",
        timeout=20,
    )
    if not ok:
        return False, None, output[-1200:] or "singbox_snapshot_failed"

    line = next((item.strip() for item in reversed(output.splitlines()) if item.strip()), "")
    try:
        payload = json.loads(line)
    except Exception as exc:
        return False, None, f"singbox_snapshot_json_failed:{exc}:{line[-600:]}"
    if not isinstance(payload, dict) or payload.get("reset") is not True:
        return False, None, "singbox_snapshot_not_authoritative"

    epoch = str(payload.get("epoch") or "").strip()
    rows = payload.get("rows")
    snapshot_ms = _safe_int(payload.get("snapshot_ms"))
    if not epoch or not isinstance(rows, list) or snapshot_ms <= 0:
        return False, None, "singbox_snapshot_contract_invalid"

    normalized: list[dict[str, Any]] = []
    for raw in rows:
        if not isinstance(raw, dict):
            continue
        row = {
            "id": str(raw.get("id") or "").strip(),
            "inbound": str(raw.get("inbound") or "").strip(),
            "inbound_type": str(raw.get("inbound_type") or "").strip().lower(),
            "source": str(raw.get("source") or "").strip(),
            "user": str(raw.get("user") or "").strip(),
            "created_at_ms": _safe_int(raw.get("created_at_ms")),
            "closed_at_ms": _safe_int(raw.get("closed_at_ms")),
            "uplink_total": _safe_int(raw.get("uplink_total")),
            "downlink_total": _safe_int(raw.get("downlink_total")),
        }
        if row["id"]:
            normalized.append(row)

    return True, {"epoch": epoch, "snapshot_ms": snapshot_ms, "rows": normalized}, None


def _source_ip(value: Any) -> str | None:
    text = str(value or "").strip()
    if not text:
        return None
    if text.startswith("[") and "]" in text:
        return text[1:text.index("]")][:64] or None
    if text.count(":") == 1:
        return text.rsplit(":", 1)[0][:64] or None
    if ":" in text:
        return text[:64]
    return text[:64]


def _connection_source_key(protocol: str, connection_id: str) -> str:
    return f"singbox:{protocol}:{connection_id}"[:220]


def _identity_safe_connection_source_key(
    db, *, node_id: int, protocol: str, connection_id: str,
    identity: str, device: dict[str, Any],
) -> str:
    """Reuse a legacy cursor only when it belongs to this exact user.

    The old key singbox:<protocol>:<connection_id> was shared across all
    subscribers on a node. sing-box may reuse IDs after service restarts or
    account rotation. A differently owned legacy cursor is historical
    accounting evidence, not proof that the observed connection belongs to
    its former owner. Never mutate/reassign that historical cursor.
    """
    legacy = _connection_source_key(protocol, connection_id)
    old_cursor = _cursor_for_source(db, node_id=node_id, source_key=legacy)
    if old_cursor is not None:
        try:
            _assert_cursor_identity(old_cursor, device=device, protocol=protocol)
            return legacy
        except RuntimeError:
            pass
    # Source key is deterministic and user-scoped; no raw credentials logged.
    digest = hashlib.sha256(identity.encode("utf-8")).hexdigest()[:24]
    # Include a bounded digest of the full connection ID to avoid truncation
    # collisions if the node emits an unusually long identifier.
    connection_digest = hashlib.sha256(connection_id.encode("utf-8")).hexdigest()[:24]
    return f"singbox:{protocol}:u:{digest}:c:{connection_digest}"


def _watermark_source_key(protocol: str, identity: str) -> str:
    return f"singbox-watermark:{protocol}:{identity}"[:220]


def _cursor_for_source(db, *, node_id: int, source_key: str) -> QuotaCursor | None:
    return (
        db.query(QuotaCursor)
        .filter(
            QuotaCursor.node_id == int(node_id),
            QuotaCursor.source_key == str(source_key),
        )
        .first()
    )


def _assert_cursor_identity(
    cursor: QuotaCursor,
    *,
    device: dict[str, Any],
    protocol: str,
) -> None:
    if (
        int(cursor.subscription_id) != int(device["subscription_id"])
        or int(cursor.device_id) != int(device["device_id"])
        or str(cursor.protocol) != protocol
    ):
        raise RuntimeError("singbox_cursor_identity_conflict")


def _set_connection_baseline(
    db,
    *,
    node_id: int,
    device: dict[str, Any],
    protocol: str,
    source_key: str,
    epoch: str,
    uplink: int,
    downlink: int,
    snapshot_ms: int,
    observed_at: datetime,
) -> QuotaCursor:
    cursor = _cursor_for_source(db, node_id=node_id, source_key=source_key)
    normalized_epoch = canonical._short_epoch(epoch, fallback=f"singbox:{node_id}")
    if cursor is None:
        cursor = QuotaCursor(
            node_id=int(node_id),
            subscription_id=int(device["subscription_id"]),
            device_id=int(device["device_id"]),
            protocol=protocol,
            source_key=source_key,
            counter_mode="cumulative",
            counter_epoch=normalized_epoch,
            last_sequence=max(int(snapshot_ms), 1),
            last_uplink_value=max(int(uplink), 0),
            last_downlink_value=max(int(downlink), 0),
            updated_at=canonical._naive(observed_at),
        )
        db.add(cursor)
    else:
        _assert_cursor_identity(cursor, device=device, protocol=protocol)
        cursor.counter_mode = "cumulative"
        cursor.counter_epoch = normalized_epoch
        cursor.last_sequence = max(int(snapshot_ms), 1)
        cursor.last_uplink_value = max(int(uplink), 0)
        cursor.last_downlink_value = max(int(downlink), 0)
        cursor.updated_at = canonical._naive(observed_at)
    db.flush()
    return cursor


def _observation_mode(
    *,
    cursor: QuotaCursor | None,
    epoch: str,
    watermark_epoch: str | None,
    previous_snapshot_ms: int | None,
    created_at_ms: int,
) -> str:
    normalized_epoch = canonical._short_epoch(epoch, fallback="singbox")
    if watermark_epoch != normalized_epoch:
        return "baseline"
    if cursor is not None:
        return "delta" if str(cursor.counter_epoch) == normalized_epoch else "baseline"
    if previous_snapshot_ms is not None and int(created_at_ms) > int(previous_snapshot_ms):
        return "full"
    return "baseline"


def _watermark(
    db,
    *,
    node_id: int,
    protocol: str,
    identity: str,
) -> QuotaCursor | None:
    return _cursor_for_source(
        db,
        node_id=node_id,
        source_key=_watermark_source_key(protocol, identity),
    )


def _advance_watermark(
    db,
    *,
    node_id: int,
    device: dict[str, Any],
    protocol: str,
    identity: str,
    epoch: str,
    snapshot_ms: int,
    observed_at: datetime,
) -> None:
    source_key = _watermark_source_key(protocol, identity)
    cursor = _cursor_for_source(db, node_id=node_id, source_key=source_key)
    normalized_epoch = canonical._short_epoch(epoch, fallback=f"singbox:{node_id}")
    if cursor is None:
        db.add(
            QuotaCursor(
                node_id=int(node_id),
                subscription_id=int(device["subscription_id"]),
                device_id=int(device["device_id"]),
                protocol=protocol,
                source_key=source_key,
                counter_mode="snapshot",
                counter_epoch=normalized_epoch,
                last_sequence=max(int(snapshot_ms), 1),
                last_uplink_value=0,
                last_downlink_value=0,
                updated_at=canonical._naive(observed_at),
            )
        )
    else:
        _assert_cursor_identity(cursor, device=device, protocol=protocol)
        cursor.counter_mode = "snapshot"
        cursor.counter_epoch = normalized_epoch
        cursor.last_sequence = max(int(snapshot_ms), int(cursor.last_sequence or 0))
        cursor.last_uplink_value = 0
        cursor.last_downlink_value = 0
        cursor.updated_at = canonical._naive(observed_at)
    db.flush()


def _prune_missing_connection_cursors(
    db,
    *,
    node_id: int,
    device: dict[str, Any],
    protocol: str,
    current_source_keys: set[str],
) -> int:
    prefix = f"singbox:{protocol}:"
    rows = (
        db.query(QuotaCursor)
        .filter(
            QuotaCursor.node_id == int(node_id),
            QuotaCursor.device_id == int(device["device_id"]),
            QuotaCursor.protocol == protocol,
            QuotaCursor.source_key.like(prefix + "%"),
        )
        .all()
    )
    removed = 0
    for cursor in rows:
        if str(cursor.source_key) not in current_source_keys:
            db.delete(cursor)
            removed += 1
    return removed


def apply_singbox_snapshot(
    db,
    *,
    node: Node,
    protocol: str,
    devices: list[dict[str, Any]],
    snapshot: dict[str, Any],
) -> dict[str, Any]:
    protocol = str(protocol or "").strip().lower()
    if protocol not in SINGBOX_ACCOUNTING_PROTOCOLS:
        raise ValueError(f"unsupported sing-box accounting protocol: {protocol}")

    epoch = str(snapshot.get("epoch") or "").strip()
    snapshot_ms = _safe_int(snapshot.get("snapshot_ms"))
    rows = snapshot.get("rows")
    if not epoch or snapshot_ms <= 0 or not isinstance(rows, list):
        raise RuntimeError("singbox_snapshot_contract_invalid")

    observed_at = _utcnow()
    expected_tag, expected_type = _metered_inbound(protocol)
    if not expected_tag:
        raise RuntimeError("singbox_protocol_tag_missing")

    protocol_rows = [
        row for row in rows
        if isinstance(row, dict)
        and str(row.get("inbound") or "").strip() == expected_tag
        and str(row.get("inbound_type") or "").strip().lower() == expected_type
        and str(row.get("user") or "").strip()
    ]
    # Index authenticated connections once per snapshot instead of scanning
    # every connection for every provisioned device (O(devices + rows)).
    # Preserve encounter order, closed rows, and each original counter.
    connections_by_user: dict[str, list[dict[str, Any]]] = {}
    for row in protocol_rows:
        connections_by_user.setdefault(str(row["user"]), []).append(row)

    closed_retained = sum(1 for row in rows if _safe_int(row.get("closed_at_ms")) > 0)
    retention_saturated = closed_retained >= SINGBOX_CLOSED_RETENTION_LIMIT
    if retention_saturated:
        raise RuntimeError("singbox_closed_retention_saturated")

    opened = closed = online_count = matched_connections = 0
    baselined = usage_events = accepted_bytes = full_charged = pruned = 0

    for device in devices:
        identity = str(
            device.get("telemetry_identity") or device.get("identity") or ""
        ).strip()
        if not identity:
            raise RuntimeError("singbox_device_identity_missing")

        matching = connections_by_user.get(identity, [])
        active_rows = [row for row in matching if _safe_int(row.get("closed_at_ms")) == 0]
        online = bool(active_rows)
        representative = (active_rows or matching or [{}])[0]
        client_ip = _source_ip(representative.get("source"))

        presence = canonical._mark_presence(
            db,
            node_id=int(node.id),
            device=device,
            protocol=protocol,
            online=online,
            observed_at=observed_at,
            client_ip=client_ip,
            evidence=f"singbox:{identity}:active={len(active_rows)}",
        )
        opened += int(presence.get("opened") or 0)
        closed += int(presence.get("closed") or 0)
        online_count += int(online)
        matched_connections += len(matching)

        active_sessions = canonical._active_sessions(
            db,
            node_id=int(node.id),
            device_id=int(device["device_id"]),
            protocol=protocol,
        )
        session_key = active_sessions[0].session_key if active_sessions else None

        watermark = _watermark(
            db,
            node_id=int(node.id),
            protocol=protocol,
            identity=identity,
        )
        normalized_epoch = canonical._short_epoch(epoch, fallback=f"singbox:{int(node.id)}")
        watermark_epoch = str(watermark.counter_epoch) if watermark is not None else None
        previous_snapshot_ms = (
            int(watermark.last_sequence)
            if watermark is not None and watermark_epoch == normalized_epoch
            else None
        )

        current_source_keys: set[str] = set()
        for row in matching:
            connection_id = str(row.get("id") or "").strip()
            if not connection_id:
                raise RuntimeError("singbox_connection_id_missing")
            created_at_ms = _safe_int(row.get("created_at_ms"))
            if created_at_ms <= 0 or created_at_ms > snapshot_ms + 5000:
                raise RuntimeError("singbox_connection_timestamp_invalid")
            uplink = _safe_int(row.get("uplink_total"))
            downlink = _safe_int(row.get("downlink_total"))
            source_key = _identity_safe_connection_source_key(
                db,
                node_id=int(node.id),
                protocol=protocol,
                connection_id=connection_id,
                identity=identity,
                device=device,
            )
            current_source_keys.add(source_key)

            cursor = _cursor_for_source(
                db,
                node_id=int(node.id),
                source_key=source_key,
            )
            if cursor is not None:
                _assert_cursor_identity(cursor, device=device, protocol=protocol)

            mode = _observation_mode(
                cursor=cursor,
                epoch=epoch,
                watermark_epoch=watermark_epoch,
                previous_snapshot_ms=previous_snapshot_ms,
                created_at_ms=created_at_ms,
            )
            if mode == "baseline":
                _set_connection_baseline(
                    db,
                    node_id=int(node.id),
                    device=device,
                    protocol=protocol,
                    source_key=source_key,
                    epoch=epoch,
                    uplink=uplink,
                    downlink=downlink,
                    snapshot_ms=snapshot_ms,
                    observed_at=observed_at,
                )
                baselined += 1
                continue

            if mode == "full":
                _set_connection_baseline(
                    db,
                    node_id=int(node.id),
                    device=device,
                    protocol=protocol,
                    source_key=source_key,
                    epoch=epoch,
                    uplink=0,
                    downlink=0,
                    snapshot_ms=max(previous_snapshot_ms or 1, 1),
                    observed_at=observed_at,
                )
                full_charged += 1

            usage = canonical._baseline_or_apply_cumulative(
                db,
                node_id=int(node.id),
                device=device,
                protocol=protocol,
                source_key=source_key,
                counter_epoch=epoch,
                uplink=uplink,
                downlink=downlink,
                session_key=session_key,
                client_ip=_source_ip(row.get("source")),
                reported_at=observed_at,
            )
            baselined += int(bool(usage.get("baselined")))
            usage_events += int(bool(usage.get("event")))
            accepted_bytes += int(usage.get("accepted_bytes") or 0)

        _advance_watermark(
            db,
            node_id=int(node.id),
            device=device,
            protocol=protocol,
            identity=identity,
            epoch=epoch,
            snapshot_ms=snapshot_ms,
            observed_at=observed_at,
        )
        pruned += _prune_missing_connection_cursors(
            db,
            node_id=int(node.id),
            device=device,
            protocol=protocol,
            current_source_keys=current_source_keys,
        )

    return {
        "collector": f"singbox-{protocol}",
        "node_id": int(node.id),
        "targets": len(devices),
        "matched_connections": matched_connections,
        "online": online_count,
        "opened": opened,
        "closed": closed,
        "baselined": baselined,
        "full_charged_connections": full_charged,
        "usage_events": usage_events,
        "accepted_bytes": accepted_bytes,
        "pruned_cursors": pruned,
        "closed_retained": closed_retained,
        "retention_saturated": retention_saturated,
    }


def _devices_by_protocol(db, node_id: int) -> dict[str, list[dict[str, Any]]]:
    grouped: dict[str, list[dict[str, Any]]] = {}
    for item in build_node_devices(db, int(node_id)):
        protocol = str(item.get("protocol") or "").strip().lower()
        if protocol in SINGBOX_ACCOUNTING_PROTOCOLS:
            grouped.setdefault(protocol, []).append(dict(item))
    return grouped


def _observed_devices_by_protocol(
    db,
    node_id: int,
    snapshot: dict[str, Any],
) -> dict[str, list[dict[str, Any]]]:
    """Resolve only real authenticated sing-box identities against saved node credentials.

    The previous all-credential inventory decrypted roughly 20,000 credentials
    before inspecting even one live connection on the node. On a loaded
    controller this prevented later nodes' online and usage from ever arriving.
    Subscription IDs are only candidate selectors; canonical active
    credentials and the exact node's stored delivery membership are verified
    by quota_node_sync.build_node_devices.
    """
    from . import quota_node_sync
    observed_names: set[str] = set()
    observed_ids: set[int] = set()
    for row in snapshot.get("rows", []):
        if not isinstance(row, dict):
            continue
        identity = str(row.get("user") or "").strip()
        inbound = str(row.get("inbound") or "")
        source_type = str(row.get("inbound_type") or "").lower()
        if inbound == SHADOWTLS_IDENTITY_INNER_TAG and source_type == "shadowsocks":
            protocol = "shadowtls"
        else:
            protocol = "socks5" if source_type == "socks" else source_type
        if protocol not in SINGBOX_ACCOUNTING_PROTOCOLS:
            continue
        if (inbound, source_type) != _metered_inbound(protocol):
            continue
        if not identity:
            continue
        observed_names.add(identity)
        match = re.fullmatch(r"tp-sub-([0-9]+)", identity)
        if match:
            observed_ids.add(int(match.group(1)))

    # A session that disappeared from the current snapshot still requires
    # authoritative close, even if it was created in a previous sweep.
    previously_active = (
        db.query(QuotaSession.subscription_id)
        .filter(
            QuotaSession.node_id == int(node_id),
            QuotaSession.protocol.in_(SINGBOX_ACCOUNTING_PROTOCOLS),
            QuotaSession.status == "active",
        )
        .distinct()
        .all()
    )
    observed_ids.update(int(sub_id) for (sub_id,) in previously_active if sub_id is not None)
    if not observed_ids and not observed_names:
        return {}

    candidates = quota_node_sync.build_node_devices(
        db,
        int(node_id),
        source_protocols=set(SINGBOX_ACCOUNTING_PROTOCOLS) | {"naiveproxy"},
        observed_subscription_ids=observed_ids,
        observed_usernames=observed_names,
    )
    grouped: dict[str, list[dict[str, Any]]] = {}
    for device in candidates:
        protocol = str(device.get("protocol") or "").strip().lower()
        if protocol not in SINGBOX_ACCOUNTING_PROTOCOLS:
            continue
        entry = dict(device)
        if protocol == "socks5":
            # Older SOCKS5 credentials advertise the customer's login, but
            # sing-box actually authenticates them as tp-sub-N. Only accept
            # that alternate identity when it is *observed* on this inbound
            # and the canonical active credential was already verified to
            # belong to this exact node and subscription. Never infer it
            # from an IP or unverified client-supplied username.
            internal = f"tp-sub-{int(device['subscription_id'])}"
            current = str(
                entry.get("telemetry_identity") or entry.get("identity") or ""
            ).strip()
            if internal in observed_names and current not in observed_names:
                entry["telemetry_identity"] = internal
        grouped.setdefault(protocol, []).append(entry)
    return grouped


def _refresh_authenticated_live_presence(
    db: Session,
    *,
    node: Node,
    grouped: dict[str, list[dict[str, Any]]],
    snapshot: dict[str, Any],
) -> dict[str, int]:
    """Commit read-only-node-observed presence before expensive byte reconciliation.

    A broken historical quota cursor must never erase authentic live status
    for an unrelated subscriber. Only an exact sing-box authenticated user
    name bound to the canonical subscription device can open/refresh presence.
    Neither IP nor aggregate connection count identifies a subscriber.
    Existing quota and device-limit checks remain in canonical._mark_presence.
    """
    active_by_protocol: dict[str, dict[str, dict[str, Any]]] = {}
    for row in snapshot.get("rows", []):
        if not isinstance(row, dict) or _safe_int(row.get("closed_at_ms")):
            continue
        inbound = str(row.get("inbound") or "")
        inbound_type = str(row.get("inbound_type") or "").lower()
        identity = str(row.get("user") or "").strip()
        if not identity:
            continue
        for protocol in grouped:
            if protocol not in SINGBOX_ACCOUNTING_PROTOCOLS:
                continue
            if (inbound, inbound_type) != _metered_inbound(protocol):
                continue
            active_by_protocol.setdefault(protocol, {}).setdefault(identity, row)
            break

    observed_at = _utcnow()
    refreshed = failed = 0
    for protocol, devices in grouped.items():
        active = active_by_protocol.get(protocol, {})
        if not active:
            continue
        for device in devices:
            identity = str(device.get("telemetry_identity") or device.get("identity") or "").strip()
            observed = active.get(identity)
            if observed is None:
                continue
            try:
                with db.begin_nested():
                    canonical._mark_presence(
                        db,
                        node_id=int(node.id),
                        device=device,
                        protocol=protocol,
                        online=True,
                        observed_at=observed_at,
                        client_ip=_source_ip(observed.get("source")),
                        evidence=f"singbox:{identity}:live_snapshot",
                    )
                refreshed += 1
            except Exception:
                failed += 1
                # Individual old subscriptions can have broken plan metadata.
                # A failed savepoint must not suppress healthy users' presence.
                continue
    db.commit()
    return {"refreshed": refreshed, "failed": failed}


def _salvage_singbox_devices(
    db, *, node: Node, protocol: str, devices: list[dict[str, Any]], snapshot: dict[str, Any],
) -> dict[str, Any]:
    """After a failed protocol batch, account for unaffected users only.

    Healthy batches do not pay per-device savepoint overhead. A corrupt
    identity/cursor cannot suppress the entire protocol/node's presence.
    """
    recovered = failed = 0
    errors: list[str] = []
    # Always recover EVERY currently authenticated live user first. Earlier
    # salvage randomly selected 64 of ~800 credentials; a bad migrated user's
    # duration/cursor prevented healthy live users from appearing online for
    # multiple sweeps. Only offline historical cleanup remains windowed.
    # No IP heuristics, no altered quotas, no synthetic presence.
    expected_tag, expected_type = _metered_inbound(protocol)
    live_ids = {
        str(row.get("user") or "").strip()
        for row in snapshot.get("rows", [])
        if isinstance(row, dict)
        and str(row.get("inbound") or "").strip() == expected_tag
        and str(row.get("inbound_type") or "").strip().lower() == expected_type
        and not _safe_int(row.get("closed_at_ms"))
        and str(row.get("user") or "").strip()
    }
    active_devices = [
        device for device in devices
        if str(device.get("telemetry_identity") or device.get("identity") or "").strip()
        in live_ids
    ]
    offline_devices = [device for device in devices if device not in active_devices]
    retry_limit = 64
    windows = max((len(offline_devices) + retry_limit - 1) // retry_limit, 1)
    window = int(time.time() // max(SINGBOX_ACCOUNTING_INTERVAL_SECONDS, 1)) % windows
    candidates = active_devices + offline_devices[
        window * retry_limit:(window + 1) * retry_limit
    ]
    for device in candidates:
        try:
            with db.begin_nested():
                apply_singbox_snapshot(
                    db, node=node, protocol=protocol, devices=[device], snapshot=snapshot,
                )
            recovered += 1
        except Exception as exc:
            failed += 1
            if len(errors) < 3:
                errors.append(f"{type(exc).__name__}:{str(exc)[:120]}")
    return {
        "prioritized_active_devices": len(active_devices),
        "recovered_devices": recovered,
        "failed_devices": failed,
        "deferred_devices": len(devices) - len(candidates),
        "sample_errors": errors,
    }


def _priority_snapshot_devices(
    db,
    *,
    node_id: int,
    protocol: str,
    devices: list[dict[str, Any]],
    snapshot: dict[str, Any],
    offline_window: int = 32,
) -> list[dict[str, Any]]:
    """Process authenticated traffic first; bound offline cursor maintenance.

    Previously each 45s reconciliation visited every provisioned user on
    every protocol, including thousands with no traffic or live session.
    Each visit performed cursor and watermark SQL; later nodes missed whole
    telemetry windows. Include ALL observed (open or retained closed)
    identities and ALL previously active canonical sessions. Only the
    maintenance of truly offline, never-observed credentials is windowed.
    Preserve original input order within each priority group.
    """
    expected_tag, expected_type = _metered_inbound(protocol)
    seen = {
        str(row.get("user") or "").strip()
        for row in snapshot.get("rows", [])
        if isinstance(row, dict)
        and str(row.get("inbound") or "") == expected_tag
        and str(row.get("inbound_type") or "").lower() == expected_type
        and str(row.get("user") or "").strip()
    }
    live_device_ids = {
        int(device_id) for (device_id,) in (
            db.query(QuotaSession.device_id)
            .filter(
                QuotaSession.node_id == int(node_id),
                QuotaSession.protocol == protocol,
                QuotaSession.status == "active",
                QuotaSession.device_id.isnot(None),
            )
            .distinct()
            .all()
        )
    }
    priority: list[dict[str, Any]] = []
    offline: list[dict[str, Any]] = []
    for device in devices:
        identity = str(
            device.get("telemetry_identity") or device.get("identity") or ""
        ).strip()
        if identity in seen or int(device["device_id"]) in live_device_ids:
            priority.append(device)
        else:
            offline.append(device)
    # Keep watermarks for dormant new accounts progressing in small slices;
    # never drop active/closed connections or accounts with open sessions.
    size = max(int(offline_window), 1)
    if offline:
        windows = max((len(offline) + size - 1) // size, 1)
        turn = int(time.time() // max(SINGBOX_ACCOUNTING_INTERVAL_SECONDS, 1)) % windows
        priority.extend(offline[turn * size:(turn + 1) * size])
    return priority


def _overlimit_singbox_connections(
    db,
    *,
    node_id: int,
    grouped: dict[str, list[dict[str, Any]]],
    snapshot: dict[str, Any],
    now: datetime | None = None,
) -> list[dict[str, Any]]:
    """Select only physically observed, authenticated, unadmitted connections.

    Canonical QuotaSession is one slot per admitted protocol/node. An already
    occupied subscription limit must also be enforced on the actual sing-box
    dataplane; otherwise a second protocol continues forwarding although the
    ledger rejects its session. Never infer user identity from IP or terminate
    all connections globally. Do not treat N TCP flows of one admitted sing-box
    protocol as N devices.
    """
    when = now or datetime.utcnow()
    fresh_since = when - timedelta(seconds=120)
    expected: dict[tuple[str, str, str], list[dict[str, Any]]] = {}
    for protocol, devices in grouped.items():
        if protocol not in SINGBOX_ACCOUNTING_PROTOCOLS:
            continue
        for device in devices:
            identity = str(device.get("telemetry_identity") or device.get("identity") or "").strip()
            if identity:
                metered_tag, metered_type = _metered_inbound(protocol)
                key = (metered_tag, metered_type, identity)
                expected.setdefault(key, []).append(device)

    candidates: list[dict[str, Any]] = []
    decision_cache: dict[tuple[int, int, str], bool] = {}
    for row in snapshot.get("rows") or []:
        if not isinstance(row, dict) or _safe_int(row.get("closed_at_ms")):
            continue
        identity = str(row.get("user") or "").strip()
        connection_id = str(row.get("id") or "").strip()
        inbound = str(row.get("inbound") or "").strip()
        kind = str(row.get("inbound_type") or "").strip().lower()
        created = _safe_int(row.get("created_at_ms"))
        if not identity or not connection_id or not (0 < created <= _safe_int(snapshot.get("snapshot_ms")) + 5000):
            continue
        matches = expected.get((inbound, kind, identity), [])
        if len(matches) != 1:
            continue  # ambiguous credential -> never disconnect
        device = matches[0]
        protocol = str(device["protocol"])
        subscription_id = int(device["subscription_id"])
        device_id = int(device["device_id"])
        key = (subscription_id, device_id, protocol)
        if key not in decision_cache:
            subscription = db.get(Subscription, subscription_id)
            if subscription is None:
                decision_cache[key] = False
                continue
            plan = db.get(Plan, subscription.plan_id) if subscription.plan_id else None
            limit = effective_device_limit(db, subscription, plan)
            if limit <= 0:
                decision_cache[key] = False
                continue
            admitted = (
                db.query(QuotaSession)
                .filter(
                    QuotaSession.subscription_id == subscription_id,
                    QuotaSession.status == "active",
                    QuotaSession.last_seen_at >= fresh_since,
                )
                .all()
            )
            if any(
                int(x.node_id) == int(node_id)
                and int(x.device_id) == device_id
                and str(x.protocol) == protocol
                for x in admitted
            ):
                decision_cache[key] = False
                continue
            # Fail closed on telemetry uncertainty: only disconnect a
            # second *observed* protocol when fresh admitted slots exist.
            decision_cache[key] = len(admitted) >= limit
        if not decision_cache[key]:
            continue
        candidates.append({
            "id": connection_id,
            "user": identity,
            "inbound": inbound,
            "inbound_type": kind,
            "created_at_ms": created,
        })
        if len(candidates) >= 32:
            break
    return candidates


def _selective_close_script(connection_ids: list[str]) -> str:
    """Node-local authenticated gRPC-Web CloseConnection, never CloseAll."""
    ids_json = json.dumps(connection_ids, separators=(",", ":"))
    return f'''from __future__ import annotations
import http.client, json, struct
STATE={STATE_PATH!r}
HOST={SINGBOX_API_LISTEN!r}
PORT={SINGBOX_API_PORT!r}
IDS=json.loads({ids_json!r})
with open(STATE, "r", encoding="utf-8") as handle:
    state=json.load(handle)
secret=str(state["accounting_api"]["secret"])
if not secret:
    raise SystemExit("accounting_api_secret_unavailable")
closed=0
for conn_id in IDS:
    if not isinstance(conn_id,str) or not (1 <= len(conn_id.encode("utf-8")) <= 128):
        raise SystemExit("invalid_connection_id")
    encoded=conn_id.encode("utf-8")
    # CloseConnectionRequest: string id = 1, length-delimited wire field.
    size=len(encoded)
    varint=bytearray()
    while size >= 128:
        varint.append((size & 127) | 128)
        size >>= 7
    varint.append(size)
    message=b"\\x0a"+bytes(varint)+encoded
    body=b"\\x00"+struct.pack(">I", len(message))+message
    c=http.client.HTTPConnection(HOST,PORT,timeout=4)
    try:
        c.request("POST","/daemon.StartedService/CloseConnection",body=body,headers={{
            "Content-Type":"application/grpc-web+proto",
            "Accept":"application/grpc-web+proto",
            "X-Grpc-Web":"1",
            "TE":"trailers",
            "Authorization":"Bearer "+secret,
        }})
        response=c.getresponse()
        payload=response.read(4096)
        grpc_status=str(response.getheader("grpc-status") or "")
        if not grpc_status and b"grpc-status: 0" in payload.lower():
            grpc_status="0"
        if response.status == 200 and grpc_status == "0":
            closed+=1
        else:
            raise RuntimeError("selective_close_not_confirmed_http_"+str(response.status))
    finally:
        c.close()
print(json.dumps({{"closed":closed,"requested":len(IDS)}}))
'''


async def _selective_close_singbox_connections(conn, connection_ids: list[str]) -> dict[str, Any]:
    if not connection_ids:
        return {"ok": True, "closed": 0}
    if len(connection_ids) > 32 or len(set(connection_ids)) != len(connection_ids):
        return {"ok": False, "closed": 0, "error": "unsafe_connection_selection"}
    encoded = base64.b64encode(_selective_close_script(connection_ids).encode("utf-8")).decode("ascii")
    ok, output = await _run_node_command(
        conn,
        f"printf '%s' {shlex.quote(encoded)} | base64 -d | python3",
        timeout=22,
    )
    if not ok:
        return {"ok": False, "closed": 0, "error": "selective_close_rpc_failed"}
    try:
        result = json.loads(output)
        count = int(result["closed"])
        if count != len(connection_ids):
            return {"ok": False, "closed": count, "error": "selective_close_partial"}
        return {"ok": True, "closed": count}
    except Exception:
        return {"ok": False, "closed": 0, "error": "selective_close_invalid_response"}


async def reconcile_singbox_quota_once() -> dict[str, Any]:
    db = SessionLocal()
    results: list[dict[str, Any]] = []
    try:
        nodes = (
            db.query(Node)
            .filter(
                Node.retired_at.is_(None),
                Node.status == NodeStatus.ONLINE,
                or_(Node.node_type == NodeType.EXIT, Node.agent_url == "local://core"),
            )
            .order_by(Node.id.asc())
            .all()
        )
        # Release the node-list read transaction before potentially slow SSH/API
        # operations. expire_on_commit=False keeps the loaded Node attributes
        # available without a new query. Do not hold a PostgreSQL snapshot
        # across network waits (idle-in-transaction resilience failure).
        db.commit()

        for node in nodes:
            node_started = time.monotonic()
            grouped: dict[str, list[dict[str, Any]]] = {}
            conn = None
            try:
                conn = await connect_protocol_runtime(node, db)
                # Connection setup may read node credentials through this Session.
                # Release the read transaction before network-bound API probes;
                # otherwise the collector can hold a DB snapshot for 20+ sec.
                db.commit()
                # The authenticated loopback gRPC snapshot is authoritative.
                # Do not run config mutation, service-status checks, or
                # systemctl restart on healthy nodes at every 45-second sweep.
                # Repair only when the read-only probe cannot return a
                # validated snapshot, then recheck the same real source.
                api_ok, api_changed, snapshot, snapshot_error = (
                    await verified_singbox_snapshot_or_repair(conn)
                )
                if not api_ok or snapshot is None:
                    db.commit()
                    results.append({
                        "ok": False,
                        "collector": "singbox-native",
                        "node_id": int(node.id),
                        "api_changed": api_changed,
                        "error": snapshot_error or "singbox_snapshot_unavailable",
                    })
                    continue

                grouped = _observed_devices_by_protocol(db, int(node.id), snapshot)
                if not grouped:
                    db.rollback()
                    continue

                if grouped.get("shadowtls"):
                    audit = shadowtls_attribution_diagnostic(snapshot)
                    results.append({
                        "ok": audit["unattributable_connections"] == 0,
                        "node_id": int(node.id),
                        "error": (
                            "shadowtls_inner_missing_authenticated_user_identity"
                            if audit["unattributable_connections"] else None
                        ),
                        **audit,
                    })

                # Presence must not wait for per-device cursor scans and
                # account-wide counter reconciliation. Store only real
                # authenticated sessions from this exact node snapshot.
                live_presence = _refresh_authenticated_live_presence(
                    db, node=node, grouped=grouped, snapshot=snapshot,
                )
                results.append({
                    "ok": live_presence["failed"] == 0,
                    "collector": "singbox-live-presence-fast-path",
                    "node_id": int(node.id),
                    **live_presence,
                })

                for protocol in sorted(grouped):
                    if protocol in SINGBOX_ACCOUNTING_PROTOCOLS:
                        integrity = singbox_identity_integrity_audit(
                            snapshot, protocol, grouped[protocol],
                        )
                        # The audit is read-only and never attempts to resolve
                        # unknown credentials by source IP or NAT address.
                        if (
                            integrity["missing_identity"]
                            or integrity["unknown_identity"]
                            or integrity["multi_connection_count"]
                        ):
                            results.append({
                                "ok": not (
                                    integrity["missing_identity"]
                                    or integrity["unknown_identity"]
                                ),
                                "node_id": int(node.id),
                                **integrity,
                            })
                    # Legacy ShadowTLS is never in this authenticated group.
                    # Only the separate SS2022 multi-user inner has user IDs.
                    # Preserve all historic legacy (blank-user) traffic outside
                    # this collector, with no synthetic accounting.
                    try:
                        prioritized_devices = _priority_snapshot_devices(
                            db,
                            node_id=int(node.id),
                            protocol=protocol,
                            devices=grouped[protocol],
                            snapshot=snapshot,
                        )
                        applied = apply_singbox_snapshot(
                            db,
                            node=node,
                            protocol=protocol,
                            devices=prioritized_devices,
                            snapshot=snapshot,
                        )
                        db.commit()
                        results.append({
                            "ok": not bool(applied.get("retention_saturated")),
                            "api_changed": api_changed,
                            "deferred_offline_devices": len(grouped[protocol]) - len(prioritized_devices),
                            **applied,
                            **(
                                {"error": "singbox_closed_retention_saturated"}
                                if applied.get("retention_saturated")
                                else {}
                            ),
                        })
                    except HTTPException as exc:
                        db.rollback()
                        recovery = _salvage_singbox_devices(
                            db, node=node, protocol=protocol,
                            devices=grouped[protocol], snapshot=snapshot,
                        )
                        db.commit()
                        results.append({
                            **recovery,
                            "ok": False,
                            "collector": f"singbox-{protocol}",
                            "node_id": int(node.id),
                            "error": f"http_{exc.status_code}:{str(exc.detail)[:500]}",
                        })
                    except Exception as exc:
                        db.rollback()
                        recovery = _salvage_singbox_devices(
                            db, node=node, protocol=protocol,
                            devices=grouped[protocol], snapshot=snapshot,
                        )
                        db.commit()
                        results.append({
                            **recovery,
                            "ok": False,
                            "collector": f"singbox-{protocol}",
                            "node_id": int(node.id),
                            "error": f"{type(exc).__name__}:{str(exc)[:500]}",
                        })
                # Physical enforcement after quota/traffic reconciliation:
                # re-read live node identities and DB admission immediately
                # before any targeted connection close. Never restart sing-box,
                # revoke a whole account, or terminate an admitted protocol.
                initial = _overlimit_singbox_connections(
                    db, node_id=int(node.id), grouped=grouped, snapshot=snapshot,
                )
                db.commit()
                if initial:
                    fresh_ok, fresh_snapshot, _fresh_error = await collect_singbox_snapshot(conn)
                    if fresh_ok and fresh_snapshot and fresh_snapshot.get("epoch") == snapshot.get("epoch"):
                        db.rollback()  # discard stale read transaction
                        verified = _overlimit_singbox_connections(
                            db, node_id=int(node.id), grouped=grouped,
                            snapshot=fresh_snapshot,
                        )
                        approved = {
                            (str(x["id"]),str(x["user"]),str(x["inbound"]),int(x["created_at_ms"]))
                            for x in initial
                        }
                        targets = [
                            x["id"] for x in verified
                            if (str(x["id"]),str(x["user"]),str(x["inbound"]),int(x["created_at_ms"])) in approved
                        ][:32]
                        db.commit()
                        if targets:
                            closed = await _selective_close_singbox_connections(conn, targets)
                            results.append({
                                "collector": "singbox-selective-session-limit",
                                "node_id": int(node.id),
                                **closed,
                                "target_count": len(targets),
                            })
                    else:
                        results.append({
                            "collector": "singbox-selective-session-limit",
                            "node_id": int(node.id), "ok": False,
                            "error": "fresh_authoritative_snapshot_unavailable",
                        })
            except HTTPException as exc:
                db.rollback()
                results.append({
                    "ok": False,
                    "collector": "singbox-native",
                    "node_id": int(node.id),
                    "error": f"http_{exc.status_code}:{str(exc.detail)[:500]}",
                })
            except Exception as exc:
                db.rollback()
                results.append({
                    "ok": False,
                    "collector": "singbox-native",
                    "node_id": int(node.id),
                    "error": f"{type(exc).__name__}:{str(exc)[:500]}",
                })
            finally:
                if conn is not None:
                    conn.close()
                    try:
                        await conn.wait_closed()
                    except Exception:
                        pass
                # No identities/addresses are logged. This reveals a collector
                # that falls behind on a particular node instead of silently
                # dropping future nodes' online status and usage accounting.
                print(
                    json.dumps({
                        "event": "singbox_accounting_node_sweep",
                        "node_id": int(node.id),
                        "elapsed_ms": int((time.monotonic() - node_started) * 1000),
                        "protocol_count": len(grouped),
                    }, separators=(",", ":")),
                    flush=True,
                )

        return {
            "ok": all(bool(item.get("ok")) for item in results) if results else True,
            "collectors": results,
        }
    finally:
        db.close()


async def singbox_native_accounting_loop() -> None:
    SINGBOX_ACCOUNTING_LOCK.parent.mkdir(parents=True, exist_ok=True)
    lock_handle = SINGBOX_ACCOUNTING_LOCK.open("a+")
    owns_lock = False
    try:
        while True:
            if not owns_lock:
                try:
                    fcntl.flock(lock_handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                    owns_lock = True
                except BlockingIOError:
                    await asyncio.sleep(SINGBOX_ACCOUNTING_INTERVAL_SECONDS)
                    continue

            started = time.monotonic()
            result = None
            try:
                result = await reconcile_singbox_quota_once()
                if not bool(result.get("ok")):
                    print(
                        json.dumps(
                            {"event": "singbox_native_accounting_reconcile", **result},
                            ensure_ascii=False,
                            separators=(",", ":"),
                        ),
                        flush=True,
                    )
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                print(
                    json.dumps(
                        {
                            "event": "singbox_native_accounting_crash",
                            "ok": False,
                            "error": f"{type(exc).__name__}:{str(exc)[:800]}",
                        },
                        ensure_ascii=False,
                        separators=(",", ":"),
                    ),
                    flush=True,
                )

            # Avoid a CPU/DB hot-loop when a full fleet collection takes
            # longer than the nominal 45-second accounting interval.
            # Errors back off longer; source-unavailable is not zero traffic.
            min_rest = 15.0 if result is None or not result.get("ok", False) else 5.0
            delay = max(
                SINGBOX_ACCOUNTING_INTERVAL_SECONDS - (time.monotonic() - started),
                min_rest,
            )
            await asyncio.sleep(delay)
    finally:
        if owns_lock:
            try:
                fcntl.flock(lock_handle.fileno(), fcntl.LOCK_UN)
            except Exception:
                pass
        lock_handle.close()


__all__ = [
    "SINGBOX_ACCOUNTING_PROTOCOLS",
    "activate_singbox_capabilities",
    "apply_singbox_snapshot",
    "collect_singbox_snapshot",
    "ensure_singbox_accounting_api",
    "reconcile_singbox_quota_once",
    "singbox_native_accounting_loop",
]
