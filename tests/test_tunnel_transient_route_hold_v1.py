"""Regression checks for transient tunnel health-report route holds.

This smoke only loads the pure decision helper, avoiding database bootstrap.
"""
from datetime import datetime, timedelta
from pathlib import Path
import ast
import unittest

SOURCE = Path(__file__).resolve().parents[1] / "backend/app/routers/tunnels.py"
tree = ast.parse(SOURCE.read_text(encoding="utf-8"))
helper = next(
    node for node in tree.body if isinstance(node, ast.FunctionDef)
    and node.name == "_transient_route_hold_eligible"
)
scope = {
    "datetime": datetime,
    "_SERVICE_ROUTE_PHYSICAL_HEALTH_MAX_AGE_SECONDS": 90,
    "_SERVICE_ROUTE_TRANSIENT_HOLD_SECONDS": 75,
}
exec(compile(ast.Module(body=[helper], type_ignores=[]), str(SOURCE), "exec"), scope)
eligible = scope["_transient_route_hold_eligible"]


class RouteHoldTests(unittest.TestCase):
    def setUp(self):
        self.now = datetime(2026, 11, 6, 4, 0, 0)
        self.base = dict(
            is_active=True,
            has_selected_route=True,
            physical_online=True,
            physical_healthy_at=self.now - timedelta(seconds=8),
            failure_started_at=None,
            now=self.now,
        )

    def test_first_transient_failure_keeps_selected_healthy_route(self):
        self.assertTrue(eligible(**self.base))

    def test_a_second_report_during_grace_keeps_route(self):
        self.base["failure_started_at"] = self.now - timedelta(seconds=30)
        self.assertTrue(eligible(**self.base))

    def test_sustained_outage_removes_route(self):
        self.base["failure_started_at"] = self.now - timedelta(seconds=76)
        self.assertFalse(eligible(**self.base))

    def test_physical_carrier_stale_or_offline_does_not_hold(self):
        self.base["physical_online"] = False
        self.assertFalse(eligible(**self.base))
        self.base["physical_online"] = True
        self.base["physical_healthy_at"] = self.now - timedelta(seconds=95)
        self.assertFalse(eligible(**self.base))

    def test_admin_disabled_tunnel_is_never_held(self):
        self.base["is_active"] = False
        self.assertFalse(eligible(**self.base))

    def test_missing_previously_selected_route_is_never_seeded(self):
        self.base["has_selected_route"] = False
        self.assertFalse(eligible(**self.base))



class GrePartialLossTests(unittest.TestCase):
    def setUp(self):
        from types import SimpleNamespace
        self.now = datetime(2026, 11, 6, 4, 0, 0)
        self.states = [
            SimpleNamespace(node_id=42, updated_at=self.now, selected_transport="tp27_fast",
                            tunnel_reachable=True, last_error=None),
            SimpleNamespace(node_id=25, updated_at=self.now, selected_transport="tp27_fast",
                            tunnel_reachable=False,
                            last_error="unified_l3_peer_loss:tp2776:10.253.1.49:40%"),
        ]
        function = next(node for node in tree.body if isinstance(node, ast.FunctionDef)
                        and node.name == "_gre_partial_loss_hold_eligible")
        ns = {}
        exec(compile(ast.Module(body=[function], type_ignores=[]), str(SOURCE), "exec"), ns)
        self.check = ns["_gre_partial_loss_hold_eligible"]

    def eligible(self, **overrides):
        args = dict(tunnel_id=76, expected_nodes=(42,25), states=self.states,
                    now=self.now)
        args.update(overrides)
        return self.check(**args)

    def test_fresh_moderate_loss_retains_existing_route(self):
        self.assertTrue(self.eligible())
        self.states[0].tunnel_reachable = False
        self.states[0].last_error = "unified_l3_peer_loss:tp2776:10.253.1.50:40%"
        self.assertTrue(self.eligible())
        self.states[1].last_error += "; " + self.states[1].last_error
        self.assertTrue(self.eligible())
        self.states[1].last_error += "; unified_l3_interface_down:tp2776"
        self.assertFalse(self.eligible())

    def test_wrong_interface_and_missing_or_future_observation_rejected(self):
        self.assertFalse(self.eligible(tunnel_id=81))
        self.states[1].updated_at = self.now+timedelta(seconds=1)
        self.assertFalse(self.eligible())
        self.states[1].updated_at = None
        self.assertFalse(self.eligible())

    def test_total_loss_unknown_missing_interface_and_high_loss_not_held(self):
        for error in ("unified_l3_peer_loss:tp2776:10.253.1.49:100%",
                      "unified_l3_peer_loss:tp2776:10.253.1.49:60%",
                      "unified_l3_peer_loss:tp2776:10.253.1.49:unknown%",
                      "unified_l3_interface_down:tp2776",
                      "stale_report"):
            self.states[1].last_error = error
            self.assertFalse(self.eligible(), error)

    def test_fresh_matching_peers_required(self):
        self.assertFalse(self.eligible(states=self.states[:1]))
        self.states[0].updated_at = self.now-timedelta(seconds=61)
        self.assertFalse(self.eligible())
        self.states[0].updated_at = self.now
        self.states[0].selected_transport = "wireguard"
        self.assertFalse(self.eligible())


if __name__ == "__main__":
    unittest.main()
