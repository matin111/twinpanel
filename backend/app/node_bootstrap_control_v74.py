from __future__ import annotations

import asyncio
from pathlib import Path

import asyncssh
from fastapi import HTTPException
from sqlalchemy.orm import Session

from .models import Node, NodeType
from .routers import provision
from . import node_bootstrap_control_v63 as v63
from . import node_bootstrap_control_v72 as v72


# ============================================================
# TWINPANEL NODE BOOTSTRAP CONTROL PLANE V74
#
# Production root cause (2026-10-28):
# V72 promises one direct Controller -> Exit saved-SSH attempt followed by one
# sequential native Iran fallback. However V72's saved path called
# v66._BASE_EXIT_MANAGEMENT. Through the V61 -> V63 -> V64 compatibility capture
# chain that symbol resolves to V61, and V61 itself races direct SSH against up
# to four local OpenSSH ProxyCommand relays (`ssh -> Iran -> nc -> private:22`).
#
# Background accounting opens saved Exit management every few seconds. The
# accidental nested V61 race therefore spawned repeated local ssh/nc fanout
# below the single Uvicorn worker and correlated with request starvation and
# accepted-but-unread HTTP sockets.
#
# V74 restores the architecture V72 documents:
#   1) exactly one bounded direct saved SSH attempt;
#   2) only after direct failure, select one Iran management node;
#   3) open that Iran session directly (no Exit relay race);
#   4) run V72/V73 native OpenSSH on Iran to reach the Exit.
#
# V61 remains installed for legacy compatibility callers. V74 does not import
# V61 or capture its module globals: doing so creates a circular-import hazard
# when the standalone V61 smoke imports that compatibility module directly.
# The small direct connector below intentionally mirrors the original saved-SSH
# primitive using NodeAccess + AsyncSSH, without any relay/proxy machinery.
#
# No tunnel, route, firewall, TP27, VXLAN, VPN dataplane, credential, or quota
# semantics change.
# ============================================================


_RUNTIME_APPLIED = False
_DIRECT_TIMEOUT_SECONDS = 12


class _WorkerReadTransactionBoundaryError(RuntimeError):
    """Prevent background polling from accidentally committing pending writes."""


def _close_clean_worker_read_transaction(db: Session) -> None:
    # Only presence workers opt in. In particular, never commit a live
    # API/provisioning transaction that could contain quota or account writes.
    if db.new or db.dirty or db.deleted:
        raise _WorkerReadTransactionBoundaryError("SSH_READ_TXN_HAS_PENDING_WRITES")
    try:
        db.commit()
    except Exception as exc:
        db.rollback()
        raise _WorkerReadTransactionBoundaryError(
            "SSH_READ_TXN_CLOSE_FAILED"
        ) from exc



async def _direct_saved_connect(
    node: Node, db: Session, *, close_read_transaction_before_ssh: bool = False,
):
    """Open exactly one direct saved SSH connection, with no relay candidates."""

    access = v63._access(db, int(node.id))
    if access is None:
        raise HTTPException(
            status_code=409,
            detail=(
                "دسترسی امن این سرور ثبت نشده است. "
                "یک‌بار «ثبت دسترسی سرور» را انجام دهید."
            ),
        )

    key_path = Path(str(access.private_key_path or ""))
    if not key_path.exists():
        raise HTTPException(
            status_code=409,
            detail="کلید دسترسی این سرور پیدا نشد. دسترسی را دوباره ثبت کنید.",
        )

    # Snapshot ORM values before ending the SELECT transaction; SessionLocal
    # does not expire fields on commit. No protocol or auth values are altered.
    host = str(node.public_ip)
    port = int(access.ssh_port or 22)
    username = str(access.ssh_username or "root")
    private_key = str(key_path)
    if close_read_transaction_before_ssh:
        _close_clean_worker_read_transaction(db)

    options = dict(
        port=port,
        username=username,
        client_keys=[private_key],
        known_hosts=None,
        connect_timeout=_DIRECT_TIMEOUT_SECONDS,
        login_timeout=_DIRECT_TIMEOUT_SECONDS,
    )
    try:
        # A compact modern algorithm proposal successfully negotiates with
        # Iran nodes where the broader default handshake can stall.
        # Keep Exit management unchanged, preserve saved authentication,
        # and never race multiple connections or retry an authentication error.
        if node.node_type == NodeType.IRAN:
            async with asyncio.timeout(_DIRECT_TIMEOUT_SECONDS):
                try:
                    return await asyncssh.connect(
                        host, **options,
                        kex_algs=["curve25519-sha256"],
                        server_host_key_algs=["ssh-ed25519"],
                        encryption_algs=["chacha20-poly1305@openssh.com"],
                    )
                except asyncssh.KeyExchangeFailed:
                    # Compatibility for older nodes with no shared algorithm.
                    # Both attempts share the original total deadline.
                    return await asyncssh.connect(host, **options)
        return await asyncssh.connect(host, **options)
    except asyncio.CancelledError:
        raise
    except TimeoutError as exc:
        raise HTTPException(
            status_code=400,
            detail="اتصال ذخیره‌شده SSH ناموفق بود: SSH_CONNECTION_TIMEOUT",
        ) from exc
    except Exception as exc:
        raise HTTPException(
            status_code=400,
            detail=f"اتصال ذخیره‌شده SSH ناموفق بود: {exc}",
        ) from exc


async def _open_iran_management_direct(
    iran: Node, db: Session, *, close_read_transaction_before_ssh: bool = False,
):
    try:
        if close_read_transaction_before_ssh:
            return await _direct_saved_connect(
                iran, db, close_read_transaction_before_ssh=True,
            )
        return await _direct_saved_connect(iran, db)
    except _WorkerReadTransactionBoundaryError:
        raise
    except asyncio.CancelledError:
        raise
    except BaseException as exc:
        raise v72.NativeBootstrapError(
            "iran_ssh",
            v72._safe_error(exc),
        ) from exc


async def _saved_exit_via_iran_native_v74(
    node: Node,
    node_access,
    node_key: Path,
    iran: Node,
    db: Session,
    *,
    close_read_transaction_before_ssh: bool = False,
):
    if close_read_transaction_before_ssh:
        iran_conn = await _open_iran_management_direct(
            iran, db, close_read_transaction_before_ssh=True,
        )
    else:
        iran_conn = await _open_iran_management_direct(iran, db)

    try:
        try:
            private_key = node_key.read_text(encoding="utf-8")
        except OSError as exc:
            raise v72.NativeBootstrapError(
                "exit_auth",
                "saved_private_key_unreadable",
            ) from exc

        # node_bootstrap_control_v73 replaces this class in v72's module globals
        # at import time, so deterministic failed-open cleanup remains active.
        return await v72.NativeIranExitConnection.open_with_private_key(
            iran_conn,
            host=str(node.public_ip),
            port=int(node_access.ssh_port or 22),
            username=str(node_access.ssh_username or "root"),
            private_key=private_key,
        )

    except asyncio.CancelledError:
        await v72._close_quietly(iran_conn)
        raise
    except BaseException:
        await v72._close_quietly(iran_conn)
        raise


async def ssh_connect_saved_v74(
    node: Node, db: Session, *, close_read_transaction_before_ssh: bool = False,
):
    if close_read_transaction_before_ssh and (db.new or db.dirty or db.deleted):
        raise _WorkerReadTransactionBoundaryError("SSH_READ_TXN_HAS_PENDING_WRITES")
    # Iran and any future non-Exit management remain direct-only.
    if node.node_type != NodeType.EXIT:
        if close_read_transaction_before_ssh:
            return await _direct_saved_connect(
                node, db, close_read_transaction_before_ssh=True,
            )
        return await _direct_saved_connect(node, db)

    direct_error = "not_attempted"

    try:
        if close_read_transaction_before_ssh:
            return await _direct_saved_connect(
                node, db, close_read_transaction_before_ssh=True,
            )
        return await _direct_saved_connect(node, db)
    except (asyncio.CancelledError, _WorkerReadTransactionBoundaryError):
        raise
    except BaseException as exc:
        direct_error = v72._safe_error(exc)

    node_access = v63._access(db, int(node.id))
    if node_access is None:
        raise HTTPException(
            status_code=409,
            detail=(
                "اتصال مدیریتی نود خارج ناموفق بود: "
                f"direct={direct_error} | exit_auth=saved_access_missing"
            ),
        )

    node_key = Path(str(node_access.private_key_path or ""))
    if not node_key.exists():
        raise HTTPException(
            status_code=409,
            detail=(
                "اتصال مدیریتی نود خارج ناموفق بود: "
                f"direct={direct_error} | exit_auth=saved_private_key_missing"
            ),
        )

    iran = v72._first_management_iran(db, node)
    if iran is None:
        raise HTTPException(
            status_code=400,
            detail=(
                "اتصال مدیریتی نود خارج ناموفق بود: "
                f"direct={direct_error} | iran_ssh=no_management_candidate"
            ),
        )

    try:
        if close_read_transaction_before_ssh:
            return await _saved_exit_via_iran_native_v74(
                node, node_access, node_key, iran, db,
                close_read_transaction_before_ssh=True,
            )
        return await _saved_exit_via_iran_native_v74(
            node, node_access, node_key, iran, db,
        )
    except (asyncio.CancelledError, _WorkerReadTransactionBoundaryError):
        raise
    except BaseException as exc:
        fallback_error = v72._safe_error(exc)
        raise HTTPException(
            status_code=400,
            detail=(
                "اتصال مدیریتی نود خارج ناموفق بود: "
                f"direct={direct_error} | "
                f"via_iran_native_{int(iran.id)}_{node.public_ip}="
                f"{fallback_error}"
            ),
        ) from exc


def apply_node_bootstrap_control_v74() -> None:
    global _RUNTIME_APPLIED
    if _RUNTIME_APPLIED:
        return

    # First-install bootstrap remains V72/V73. Only saved-node management is
    # corrected so recurring background collectors cannot re-enter V61 fanout.
    provision.ssh_connect_saved = ssh_connect_saved_v74
    _RUNTIME_APPLIED = True


apply_node_bootstrap_control_v74()


__all__ = [
    "apply_node_bootstrap_control_v74",
    "ssh_connect_saved_v74",
]
