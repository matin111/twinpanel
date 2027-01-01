"""Exercise actual rendered Agent reconciliation with simulated slow/failing peers."""
import ast
import asyncio
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
source = (root / "app/unified_l3_core_v49.py").read_text()
block = next(ast.literal_eval(n.value) for n in ast.parse(source).body
    if isinstance(n, ast.Assign) and any(isinstance(t, ast.Name)
    and t.id == "_AGENT_RECONCILE_V49" for t in n.targets))
ns = {"asyncio": asyncio, "re": re}
exec(compile(block, "<agent>", "exec"), ns)
probe = ns["unified_l3_carrier_probe"]
item = dict(interface="tp2776", peer_tunnel_ip="10.253.1.50",
            local_address="10.253.1.49/30", active_transport="tp27_fast")
def fake_run(loss):
    def run(args, **kwargs):
        if args[0] == "ip":
            return 0, "10.253.1.49"
        return 0, f"5 packets transmitted, 3 received, {loss}% packet loss\nrtt min/avg/max/mdev = 37.0/38.0/39.0/1.0 ms"
    return run
ns["run"] = fake_run(40)
assert probe(item)[0] is False
ns["run"] = fake_run(20)
assert probe(item)[0] is True
ns["run"] = fake_run(0)
assert probe(item)[0] is True

# Simulate V79 registry authority overlay exactly at the existing anchors.
registry = (root / "app/unified_l3_candidate_registry_v79.py").read_text()
assignments = {n.targets[0].id: ast.literal_eval(n.value)
    for n in ast.parse(registry).body if isinstance(n, ast.Assign)
    and len(n.targets)==1 and isinstance(n.targets[0], ast.Name)
    and n.targets[0].id in {"_ACTIVE_SELECTION_ANCHOR", "_ACTIVE_SELECTION_REPLACEMENT"}}
anchor = '                "backhaul",\n            }\n\n            active_name = str('
assert anchor in block
rendered = block.replace(anchor, anchor.replace('            active_name', '            managed_candidates.update({"tp27_fast"})\n            active_name'),1)
assert assignments["_ACTIVE_SELECTION_ANCHOR"] in rendered
rendered = rendered.replace(assignments["_ACTIVE_SELECTION_ANCHOR"],assignments["_ACTIVE_SELECTION_REPLACEMENT"],1)
assert '                if selected == "mtunnel":\n' in rendered
rendered = rendered.replace('                if selected == "mtunnel":\n','                if selected in {"mtunnel", "tp27_fast"}:\n',1)
exec(compile(rendered, "<agent+registry>", "exec"),ns)

async def scenario(broken_route, verified_existing=False):
    items = [dict(item, id=i, transport_candidates=["tp27_fast"],
                  service_routes=[{"port":123}] if i in (1,2) else [])
             for i in range(1,9)]
    records, events = [], []
    active, peak = 0, 0
    original_to_thread = asyncio.to_thread
    def measured(x):
        return (False,"unified_l3_peer_unreachable",None) if broken_route and x["id"]==1 else (True,None,37)
    def route_commit(x):
        events.append("commit")
        return True,None
    async def fake_to_thread(fn,*args):
        nonlocal active,peak
        if fn is measured:
            active+=1
            peak=max(peak,active)
            await asyncio.sleep(0.015)
            active-=1
        return fn(*args)
    async def report(client,tid,pk,selected,endpoint,reachable,latency,error):
        events.append(f"report:{tid}")
        if tid==3:
            raise TimeoutError()
        records.append((tid,reachable,error))
    class Response:
        def raise_for_status(self): pass
        def json(self): return items
    async def request(*a,**k): return Response()
    ns.update(API="https://example.invalid",NODE_ID=1,SECRET="test",
        http_request_retry=request, report=report, unified_l3_carrier_probe=measured,
        reconcile_tunnel_interfaces=lambda x:(True,None),reconcile_service_routing=route_commit,
        _verified_existing_service_routes=lambda x: verified_existing)
    asyncio.to_thread=fake_to_thread
    try: await ns["reconcile_tunnels"](None)
    finally: asyncio.to_thread=original_to_thread
    assert 1 < peak <= 4
    assert {x[0] for x in records}=={1,2,4,5,6,7,8}
    assert any(e.startswith("report:4") for e in events)
    assert all(ok and err is None for tid,ok,err in records if tid>=4)
    if broken_route:
        assert "commit" not in events
        assert any(tid==1 and not ok and err for tid,ok,err in records)
        assert any(tid==2 and ok and (err is None if verified_existing else bool(err)) for tid,ok,err in records)
    else:
        assert events.index("report:4") < events.index("commit")
        assert events.index("commit") < events.index("report:1")
        assert all(ok and err is None for _,ok,err in records)

asyncio.run(scenario(False))
asyncio.run(scenario(True))
asyncio.run(scenario(True, verified_existing=True))
assert "TWINPANEL_AGENT_HEALTH_SCHEDULING_V363" in (root/"app/unified_l3_agent_rollout_v49.py").read_text()
print("UNIFIED_L3_AGENT_HEALTH_V363=PASS")


# Test the actual read-only helper independently: it must fail closed if
# the prior snapshot cannot be trusted or a parent jump is missing.
isolated = {"default_interface": lambda: "eth0",
            "_service_routing_rule_map": lambda items, wan: {"items": items},
            "_service_routing_matches": lambda desired: True,
            "_SERVICE_ROUTING_JUMPS": (("filter", "FORWARD", "TP_FWD"),)}
calls = []
def readonly_ipt(table, *args):
    calls.append((table, args))
    assert args[0] == "-C"
    return 0, ""
isolated["ipt"] = readonly_ipt
exec(compile(block, "<agent-readonly>", "exec"), isolated)
verify_existing = isolated["_verified_existing_service_routes"]
assert verify_existing([item])
assert calls == [("filter", ("-C", "FORWARD", "-j", "TP_FWD"))]
isolated["_service_routing_matches"] = lambda desired: False
calls.clear()
assert not verify_existing([item])
assert not calls
isolated["_service_routing_matches"] = lambda desired: True
isolated["ipt"] = lambda *a: (1, "")
assert not verify_existing([item])
isolated["default_interface"] = lambda: None
assert not verify_existing([item])
assert "TWINPANEL_AGENT_GRE_ROUTE_ISOLATION_V364" in (root/"app/unified_l3_agent_rollout_v49.py").read_text()
print("GRE_ROUTE_ISOLATION_V364=PASS")
