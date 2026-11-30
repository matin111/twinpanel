"""Regression: transient node health must never erase saved modern credentials."""
from types import SimpleNamespace
from unittest.mock import MagicMock
import unittest

from app.models import NodeStatus, NodeType
from app import node_subscription_convergence_v114 as convergence


def _db(*, visible=True, retired=False, status=NodeStatus.ONLINE,
        node_type=NodeType.EXIT):
    node = SimpleNamespace(
        id=14,
        retired_at=object() if retired else None,
        node_type=node_type,
        status=status,
        show_to_users=visible,
    )
    db = MagicMock()
    db.get.return_value = node
    return db


def _ad():
    ad = MagicMock()
    ad._autosync_item_node_id.return_value = 14
    return ad


class ModernCredentialRetentionTests(unittest.TestCase):
    def _item(self):
        return {"node_id": 14, "config": "opaque-test-delivery"}

    def test_offline_exit_credentials_survive_transient_outage(self):
        ad = _ad()
        db = _db(status=NodeStatus.OFFLINE)
        self.assertTrue(convergence._modern_item_is_usable(
            ad, db, "v2ray", self._item()
        ))
        db.query.assert_not_called()
        ad._delivery_item_is_usable.assert_not_called()

    def test_missing_or_offline_protocol_health_does_not_prune_credentials(self):
        ad = _ad()
        db = _db(visible=True)
        self.assertTrue(convergence._modern_item_is_usable(
            ad, db, "v2ray", self._item()
        ))
        db.query.assert_not_called()
        ad._delivery_item_is_usable.assert_not_called()

    def test_hidden_exit_item_is_retained_without_exposing_it(self):
        ad = _ad()
        self.assertTrue(convergence._modern_item_is_usable(
            ad, _db(visible=False), "hysteria2", self._item()
        ))
        ad._delivery_item_is_usable.assert_not_called()

    def test_visible_exit_is_retained_even_when_delivery_guard_is_false(self):
        ad = _ad()
        ad._delivery_item_is_usable.return_value = False
        self.assertTrue(convergence._modern_item_is_usable(
            ad, _db(visible=True), "hysteria2", self._item()
        ))
        ad._delivery_item_is_usable.assert_not_called()

    def test_retired_node_is_not_preserved(self):
        ad = _ad()
        self.assertFalse(convergence._modern_item_is_usable(
            ad, _db(retired=True), "v2ray", self._item()
        ))

    def test_non_exit_node_is_not_preserved(self):
        ad = _ad()
        self.assertFalse(convergence._modern_item_is_usable(
            ad, _db(node_type=NodeType.INGRESS), "v2ray", self._item()
        ))

    def test_missing_node_is_not_preserved(self):
        ad = _ad()
        db = MagicMock()
        db.get.return_value = None
        self.assertFalse(convergence._modern_item_is_usable(
            ad, db, "v2ray", self._item()
        ))


if __name__ == "__main__":
    unittest.main()
