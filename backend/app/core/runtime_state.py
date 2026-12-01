"""Process-level runtime state for sysadmin observability (uptime, start time)."""

from __future__ import annotations

import time
from datetime import UTC, datetime

APP_STARTED_AT: datetime = datetime.now(UTC)
APP_STARTED_MONOTONIC: float = time.monotonic()


def get_uptime_seconds() -> int:
    """Return elapsed process uptime in whole seconds."""
    return max(0, int(time.monotonic() - APP_STARTED_MONOTONIC))
