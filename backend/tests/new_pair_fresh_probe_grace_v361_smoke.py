"""Test the narrowly scoped new-pair retry predicate and safety contract."""
import ast
from pathlib import Path
from types import SimpleNamespace

root = Path(__file__).resolve().parents[2]
src = (root / "backend/app/routers/modern_transports.py").read_text()
tree = ast.parse(src)
fn = next(n for n in tree.body if isinstance(n, ast.FunctionDef)
          and n.name == "_new_pair_peer_probe_retry_v361")
scope = {"TunnelStatus": SimpleNamespace(OFFLINE="offline")}
exec(compile(ast.Module(body=[fn], type_ignores=[]), "<predicate>", "exec"), scope)
retry = scope[fn.name]
tunnel = SimpleNamespace(is_active=True, status="offline",
                         active_transport=None, preferred_transport=None)
row = SimpleNamespace(enabled=True)
health = {"ok": False, "error": "candidate_probe_exception:peer_ping_failed:iran=1/100.0%:exit=1/100.0%"}
assert retry(tunnel, row, "tp27_fast", health, 165.0)
assert not retry(tunnel, row, "tp27_fast", health, 30.0)
assert not retry(tunnel, row, "spoof_wg", health, 165.0)
assert not retry(tunnel, row, "tp27_fast", {"ok": True}, 165.0)
assert not retry(tunnel, row, "tp27_fast", {"error": "candidate_interface_missing"}, 165.0)
for attr, value in (("active_transport", "tp27_fast"), ("preferred_transport", "tp27_fast"),
                    ("status", "online"), ("is_active", False)):
    other = SimpleNamespace(**vars(tunnel))
    setattr(other, attr, value)
    assert not retry(other, row, "tp27_fast", health, 165.0)
assert not retry(tunnel, SimpleNamespace(enabled=False), "tp27_fast", health, 165.0)
body = src.split("async def select_modern_transport_manual(", 1)[1]
assert "for probe_attempt in range(3)" in body
assert "await asyncio.sleep(5.0 * (probe_attempt + 1))" in body
assert body.index("await _fresh_manual_candidate_health_v257(") < body.index("tunnel.active_transport = name")
assert body.index("not bool(fresh_view.get") < body.index("tunnel.active_transport = name")
assert "await _wait_manual_cutover_acceptance_v257(" in body
assert "_rollback_manual_cutover_v257(" in body
jobs = (root / "backend/app/routers/tunnel_selected_jobs_v1.py").read_text()
ast.parse(jobs)
assert 'fresh.get("error")' in jobs
assert "TUNNEL_CREATE_PEER_UNREACHABLE" in jobs
ui = (root / "components/tunnel-protocol-runtime-v307.tsx").read_text()
assert "pollingFailures>=6" in ui and "const existingJob=sessionStorage.getItem" in ui
print("NEW_PAIR_FRESH_PROBE_GRACE_V361=PASS")
