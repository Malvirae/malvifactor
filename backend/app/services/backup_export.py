"""Pure-Python JSON.GZ full database backup serialization helper.

Contains zero external or ORM dependencies so backup archive formatting and
password-hash exclusion can be verified directly with `unittest`.
"""

from __future__ import annotations

import gzip
import json
from datetime import date, datetime, time
from enum import Enum
from typing import Any
from uuid import UUID

from app.core.timezone import local_now


def _json_default(value: Any) -> Any:
    if isinstance(value, (datetime, date, time)):
        return value.isoformat()
    if isinstance(value, UUID):
        return str(value)
    if isinstance(value, Enum):
        return value.value
    raise TypeError(f"Object of type {type(value).__name__} is not JSON serializable")


def build_backup_filename(now_paris: datetime | None = None) -> str:
    """Return `malvifactor-backup-YYYYMMDD-HHMM.json.gz` anchored to Europe/Paris."""
    stamp = (now_paris or local_now()).strftime("%Y%m%d-%H%M")
    return f"malvifactor-backup-{stamp}.json.gz"


def serialize_user_for_backup(
    user_dict: dict[str, Any],
    *,
    include_password_hashes: bool = False,
) -> dict[str, Any]:
    """Return a clean user dict, stripping `hashed_password` unless explicitly requested."""
    cleaned = dict(user_dict)
    if not include_password_hashes:
        cleaned.pop("hashed_password", None)
    return cleaned


def build_backup_archive(
    payload: dict[str, Any],
    *,
    now_paris: datetime | None = None,
) -> tuple[str, bytes]:
    """Serialize a backup dictionary as UTF-8 JSON and compress it as `.json.gz`."""
    filename = build_backup_filename(now_paris=now_paris)
    raw_json = json.dumps(
        payload,
        ensure_ascii=False,
        default=_json_default,
        separators=(",", ":"),
    ).encode("utf-8")
    compressed = gzip.compress(raw_json, compresslevel=6)
    return filename, compressed
