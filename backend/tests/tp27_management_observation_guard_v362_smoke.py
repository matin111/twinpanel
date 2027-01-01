"""Exercise the real reconcile function with simulated SSH and peer observations."""
from __future__ import annotations
import ast
import asyncio
from datetime import datetime
from pathlib import Path
from types import SimpleNamespace
from typing import Any

source = (Path(__file__).resolve().parents[1] / "app/tp27_self_repair_v265.py").read_text()
tree = ast.parse(source)
names = {"_has_complete_carrier_observation", "_diagnosis_failure_kind",
         "_failure_threshold", "reconcile_once", "_status"}
nodes = [n for n in tree.body if getattr(n, "name", None) in names]
row = SimpleNamespace(status="online", last_error=None, last_healthy_at="original", updated_at="original")
tunnel = SimpleNamespace(active_transport="tp27_fast", mode="manual")
class DB:
    commits = 0
    def get(self, *args): return tunnel
    def rollback(self): pass
    def close(self): pass
    def commit(self): self.commits += 1
db = DB()
calls = []
side = dict(service_active=True, interface_present=True, address_present=True, peer_reachable=True)
healthy = dict(healthy=True, carrier=dict(healthy=True, iran=dict(side), exit=dict(side)))
structural = dict(healthy=False, carrier=dict(healthy=False, iran=dict(side, interface_present=False), exit=dict(side)))
path_loss = dict(healthy=False, carrier=dict(healthy=False, iran=dict(side, peer_reachable=False), exit=dict(side)))
result = RuntimeError("SSH_CONNECTION_TIMEOUT")
async def diagnose(*args):
    if isinstance(result, Exception): raise result
    return result
async def repair(*args, **kwargs):
    calls.append(kwargs)
    return {"ok": True}
scope = dict(Any=Any, datetime=datetime, SessionLocal=lambda:db, Tunnel=object,
    _candidate_tunnel_ids=lambda:[86], _tp27_row=lambda *args:row,
    diagnose_tp27=diagnose, repair_tp27=repair,
    _failure_cycles={86:1}, _healthy_cycles={86:1},
    _diagnosis_error=lambda d:"measured_fault", _cooldown_remaining=lambda r:0,
    MARKER="TEST", STABILITY_REVISION=304, STRUCTURAL_FAILURE_THRESHOLD=2,
    PATH_FAILURE_THRESHOLD=8, RECOVERY_THRESHOLD=2)
exec(compile(ast.Module(body=nodes, type_ignores=[]), "<actual reconcile>", "exec"), scope)
run=lambda:asyncio.run(scope["reconcile_once"]())
for observation in (result, {"healthy":False}, {"healthy":False,"carrier":{"healthy":False}}):
    result=observation
    for _ in range(3):
        out=run()
        assert out["unobserved"] == [86]
        assert row.status=="online" and row.last_error is None
        assert row.last_healthy_at=="original" and row.updated_at=="original"
        assert db.commits==0 and not calls
        assert scope["_failure_cycles"]=={} and scope["_healthy_cycles"]=={}
# Verified structural faults still require two consecutive observations.
result=structural
run()
assert row.status=="degraded" and not calls
result=RuntimeError("SSH_CONNECTION_TIMEOUT")
run()
result=structural
run()
assert not calls
run()
assert len(calls)==1 and calls[0]["force_rebuild"] and calls[0]["source"]=="manager"
# Measured path loss retains longer hysteresis, and healthy recovery remains measured.
assert scope["_diagnosis_failure_kind"](path_loss)=="path"
assert scope["_failure_threshold"]("path")==8
result=healthy
run(); run()
assert row.status=="online" and row.last_error is None
# A preflight exception must not reach failed health persistence before mutation.
body=ast.get_source_segment(source,next(n for n in tree.body if getattr(n,"name",None)=="_repair_tp27_locked"))
assert body.index("if not observed or bool(before.get") < body.index("carrier_mutation_started = True")
assert body.index("if manager_repair and not carrier_mutation_started:") < body.index("if not failure_recorded:")
assert 'if not manager_repair or carrier_mutation_started:' in body
# V368: execute the actual locked entry point with no database or SSH
# functions present. Automatic repair must return before either is touched.
entry = next(n for n in tree.body if getattr(n, "name", None) == "_repair_tp27_locked")
entry_scope = dict(Session=object, MARKER="TEST")
exec(compile(ast.Module(body=[entry], type_ignores=[]), "<actual repair entry>", "exec"), entry_scope)
for tid in (76, 81, 83, 84):
    for source_name in ("manager", " MANAGER "):
        out = asyncio.run(entry_scope["_repair_tp27_locked"](
            tid, object(), force_rebuild=True, source=source_name))
        assert out == {"ok": False, "changed": False, "suppressed": True,
                       "reason": "automatic_rebuild_monitor_only"}
# Explicit administrator repair still enters the original implementation.
try:
    asyncio.run(entry_scope["_repair_tp27_locked"](
        76, object(), force_rebuild=True, source="api"))
except NameError as exc:
    assert "tunnel_nodes" in str(exc)
else:
    raise AssertionError("explicit repair unexpectedly suppressed")
print("TP27_AUTO_REBUILD_MONITOR_ONLY_V368=PASS")
print("TP27_MANAGEMENT_OBSERVATION_GUARD_V362=PASS")
