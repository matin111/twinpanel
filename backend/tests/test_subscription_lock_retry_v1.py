"""Regression tests for bounded retry of subscription row-lock conflicts."""
from __future__ import annotations

import unittest
from types import SimpleNamespace
from unittest.mock import Mock, patch
from pathlib import Path
import sys
import types

# Import only the focused helper; app/__init__.py bootstraps the whole API.
package = types.ModuleType("app")
package.__path__ = [str(Path(__file__).resolve().parents[1] / "app")]
sys.modules.setdefault("app", package)

from fastapi import HTTPException
from sqlalchemy.exc import OperationalError

from app.subscription_lock_retry import (
    _postgres_lock_conflict,
    retry_postgres_lock_conflicts,
)


def db_error(code: str) -> OperationalError:
    return OperationalError(
        "SELECT quota_devices ... FOR UPDATE",
        {},
        SimpleNamespace(pgcode=code),
    )


class SubscriptionLockRetryTests(unittest.TestCase):
    def test_only_lock_conflict_sqlstates_are_retryable(self):
        for code in ("55P03", "40P01"):
            self.assertTrue(_postgres_lock_conflict(db_error(code)))
        for code in ("23505", "40001", "08006", ""):
            self.assertFalse(_postgres_lock_conflict(db_error(code)))

    def test_replays_route_after_rollback_and_succeeds(self):
        db = Mock()
        calls = {"count": 0}

        @retry_postgres_lock_conflicts(detail="busy")
        def route(subscription_id, db):
            calls["count"] += 1
            if calls["count"] < 3:
                raise db_error("55P03")
            return {"ok": True, "subscription_id": subscription_id}

        with patch("app.subscription_lock_retry.time.sleep") as sleep:
            result = route(42, db)

        self.assertEqual(result, {"ok": True, "subscription_id": 42})
        self.assertEqual(calls["count"], 3)
        self.assertEqual(db.rollback.call_count, 2)
        self.assertEqual(sleep.call_count, 2)

    def test_exhaustion_returns_retryable_503(self):
        db = Mock()

        @retry_postgres_lock_conflicts(detail="busy")
        def route(subscription_id, db):
            raise db_error("55P03")

        with patch("app.subscription_lock_retry.time.sleep"):
            with self.assertRaises(HTTPException) as raised:
                route(42, db)

        self.assertEqual(raised.exception.status_code, 503)
        self.assertEqual(raised.exception.headers["Retry-After"], "2")
        self.assertEqual(db.rollback.call_count, 4)

    def test_non_lock_database_error_is_not_retried(self):
        db = Mock()
        calls = Mock()

        @retry_postgres_lock_conflicts(detail="busy")
        def route(subscription_id, db):
            calls()
            raise db_error("23505")

        with patch("app.subscription_lock_retry.time.sleep") as sleep:
            with self.assertRaises(OperationalError):
                route(42, db)

        calls.assert_called_once()
        sleep.assert_not_called()
        db.rollback.assert_called_once()


if __name__ == "__main__":
    unittest.main()
