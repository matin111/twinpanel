"""Bounded retry for PostgreSQL row-lock conflicts in subscription mutations.

The wrapped route must re-read all ORM rows on each attempt. A failed
PostgreSQL statement aborts its transaction, so the session is rolled back
before the route is replayed. Only lock-not-available and deadlock SQLSTATEs
are retried; unrelated database failures are never hidden.
"""
from __future__ import annotations

import time
from functools import wraps
from typing import Callable, TypeVar, Any

from fastapi import HTTPException
from sqlalchemy.exc import OperationalError

F = TypeVar("F", bound=Callable[..., Any])
_RETRY_DELAYS = (0.15, 0.35, 0.75)


def _postgres_lock_conflict(exc: OperationalError) -> bool:
    original = getattr(exc, "orig", None)
    code = str(
        getattr(original, "pgcode", None)
        or getattr(original, "sqlstate", None)
        or ""
    )
    return code in {"55P03", "40P01"}


def retry_postgres_lock_conflicts(*, detail: str) -> Callable[[F], F]:
    """Replay a subscription route after bounded PostgreSQL lock conflicts."""
    def decorate(function: F) -> F:
        @wraps(function)
        def wrapped(*args: Any, **kwargs: Any) -> Any:
            db = kwargs.get("db")
            if db is None and len(args) > 1:
                db = args[1]

            for attempt in range(len(_RETRY_DELAYS) + 1):
                try:
                    return function(*args, **kwargs)
                except OperationalError as exc:
                    if db is not None:
                        db.rollback()
                    if not _postgres_lock_conflict(exc):
                        raise
                    if attempt >= len(_RETRY_DELAYS):
                        raise HTTPException(
                            status_code=503,
                            detail=detail,
                            headers={"Retry-After": "2"},
                        ) from exc
                    time.sleep(_RETRY_DELAYS[attempt])
        return wrapped  # type: ignore[return-value]
    return decorate
