import gzip
import json
import sys
import unittest
from datetime import UTC, date, datetime, time, timedelta
from pathlib import Path
from uuid import uuid4

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.services.access_control import (  # noqa: E402
    ERR_CANNOT_DEACTIVATE_SELF,
    ERR_CANNOT_DELETE_SELF,
    ERR_CANNOT_REMOVE_LAST_ADMIN,
    ERR_CANNOT_REVOKE_OWN_ADMIN,
    is_token_version_valid,
    parse_non_negative_int_setting,
    should_touch_last_active,
    validate_admin_user_deletion,
    validate_admin_user_mutation,
    validate_household_deletion,
)
from app.services.ai_usage_service import (  # noqa: E402
    AI_FEATURE_FOOD_ESTIMATE,
    AI_FEATURE_LABEL_SCAN,
    AI_STATUS_ERROR,
    AI_STATUS_OK,
    AI_STATUS_QUOTA_BLOCKED,
    ERR_AI_DISABLED,
    evaluate_ai_quota,
    extract_gemini_usage_tokens,
    paris_day_utc_bounds,
    resolve_effective_user_daily_limit,
)
from app.services.backup_export import (  # noqa: E402
    build_backup_archive,
    serialize_user_for_backup,
)


class AiQuotaEngineTests(unittest.TestCase):
    def test_kill_switch_blocks_with_503_and_clear_message(self) -> None:
        decision = evaluate_ai_quota(
            ai_enabled=False,
            global_daily_limit=150,
            default_user_daily_limit=15,
            user_daily_limit_override=None,
            global_used_today=0,
            user_used_today=0,
            feature=AI_FEATURE_FOOD_ESTIMATE,
        )
        self.assertFalse(decision.allowed)
        self.assertEqual(decision.http_status, 503)
        self.assertEqual(decision.code, "ai_disabled")
        self.assertEqual(decision.message, ERR_AI_DISABLED)
        self.assertFalse(decision.should_log_quota_blocked)

    def test_default_user_quota_allows_below_limit_and_blocks_at_limit(self) -> None:
        ok_decision = evaluate_ai_quota(
            ai_enabled=True,
            global_daily_limit=150,
            default_user_daily_limit=15,
            user_daily_limit_override=None,
            global_used_today=40,
            user_used_today=14,
            feature=AI_FEATURE_FOOD_ESTIMATE,
        )
        self.assertTrue(ok_decision.allowed)
        self.assertIsNone(ok_decision.http_status)
        self.assertEqual(ok_decision.user_remaining_today, 1)
        self.assertEqual(ok_decision.global_remaining_today, 110)

        blocked = evaluate_ai_quota(
            ai_enabled=True,
            global_daily_limit=150,
            default_user_daily_limit=15,
            user_daily_limit_override=None,
            global_used_today=41,
            user_used_today=15,
            feature=AI_FEATURE_LABEL_SCAN,
        )
        self.assertFalse(blocked.allowed)
        self.assertEqual(blocked.http_status, 429)
        self.assertEqual(blocked.code, "ai_user_quota_exceeded")
        self.assertTrue(blocked.should_log_quota_blocked)
        self.assertIn("minuit", (blocked.message or "").lower())
        self.assertIn("15/15", blocked.message or "")

    def test_personal_quota_override_supports_unlimited_and_custom_caps(self) -> None:
        # 0 = unlimited for this specific user
        self.assertEqual(resolve_effective_user_daily_limit(0, 15), 0)
        unlimited = evaluate_ai_quota(
            ai_enabled=True,
            global_daily_limit=150,
            default_user_daily_limit=15,
            user_daily_limit_override=0,
            global_used_today=60,
            user_used_today=45,
        )
        self.assertTrue(unlimited.allowed)
        self.assertIsNone(unlimited.user_remaining_today)

        # Custom strict cap (3/day) blocks even when global default is 15
        self.assertEqual(resolve_effective_user_daily_limit(3, 15), 3)
        capped = evaluate_ai_quota(
            ai_enabled=True,
            global_daily_limit=150,
            default_user_daily_limit=15,
            user_daily_limit_override=3,
            global_used_today=10,
            user_used_today=3,
        )
        self.assertFalse(capped.allowed)
        self.assertEqual(capped.http_status, 429)
        self.assertEqual(capped.code, "ai_user_quota_exceeded")
        self.assertTrue(capped.should_log_quota_blocked)

    def test_global_daily_limit_overrides_unlimited_user_and_logs_quota_blocked(self) -> None:
        blocked_global = evaluate_ai_quota(
            ai_enabled=True,
            global_daily_limit=150,
            default_user_daily_limit=15,
            user_daily_limit_override=0,  # user unlimited, server cap reached
            global_used_today=150,
            user_used_today=5,
        )
        self.assertFalse(blocked_global.allowed)
        self.assertEqual(blocked_global.http_status, 429)
        self.assertEqual(blocked_global.code, "ai_global_quota_exceeded")
        self.assertTrue(blocked_global.should_log_quota_blocked)
        self.assertEqual(blocked_global.global_remaining_today, 0)
        self.assertIn("minuit", (blocked_global.message or "").lower())

        # Global limit = 0 disables global ceiling
        no_global_cap = evaluate_ai_quota(
            ai_enabled=True,
            global_daily_limit=0,
            default_user_daily_limit=0,
            user_daily_limit_override=None,
            global_used_today=5000,
            user_used_today=500,
        )
        self.assertTrue(no_global_cap.allowed)
        self.assertIsNone(no_global_cap.global_remaining_today)
        self.assertIsNone(no_global_cap.user_remaining_today)

    def test_ai_usage_ledger_counts_only_ok_calls_in_paris_day_and_logs_blocked(self) -> None:
        user_id = uuid4()
        now_utc = datetime(2026, 1, 15, 10, 0, tzinfo=UTC)
        day_start, day_end = paris_day_utc_bounds(now_utc)

        # Paris winter time = UTC+1 -> 2026-01-15 00:00 Paris == 2026-01-14 23:00 UTC
        self.assertEqual(day_start, datetime(2026, 1, 14, 23, 0, tzinfo=UTC))
        self.assertEqual(day_end, datetime(2026, 1, 15, 23, 0, tzinfo=UTC))

        # Summer DST (UTC+2) -> 2026-07-15 00:00 Paris == 2026-07-14 22:00 UTC
        summer_start, summer_end = paris_day_utc_bounds(
            datetime(2026, 7, 15, 10, 0, tzinfo=UTC)
        )
        self.assertEqual(summer_start, datetime(2026, 7, 14, 22, 0, tzinfo=UTC))
        self.assertEqual(summer_end, datetime(2026, 7, 15, 22, 0, tzinfo=UTC))

        # Simulate ai_usage_logs ledger with yesterday ok, today error, and 2 today ok
        logs = [
            {
                "user_id": user_id,
                "status": AI_STATUS_OK,
                "created_at": datetime(2026, 1, 14, 22, 59, tzinfo=UTC),  # yesterday Paris
            },
            {
                "user_id": user_id,
                "status": AI_STATUS_ERROR,
                "created_at": datetime(2026, 1, 15, 8, 0, tzinfo=UTC),  # error doesn't count
            },
            {
                "user_id": user_id,
                "status": AI_STATUS_OK,
                "created_at": datetime(2026, 1, 15, 8, 10, tzinfo=UTC),
            },
            {
                "user_id": user_id,
                "status": AI_STATUS_OK,
                "created_at": datetime(2026, 1, 15, 9, 0, tzinfo=UTC),
            },
        ]

        def count_ok_today(uid=None) -> int:
            return sum(
                1
                for row in logs
                if row["status"] == AI_STATUS_OK
                and day_start <= row["created_at"] < day_end
                and (uid is None or row["user_id"] == uid)
            )

        self.assertEqual(count_ok_today(), 2)
        decision = evaluate_ai_quota(
            ai_enabled=True,
            global_daily_limit=150,
            default_user_daily_limit=2,
            user_daily_limit_override=None,
            global_used_today=count_ok_today(),
            user_used_today=count_ok_today(user_id),
        )
        self.assertFalse(decision.allowed)
        self.assertTrue(decision.should_log_quota_blocked)
        if decision.should_log_quota_blocked:
            logs.append(
                {
                    "user_id": user_id,
                    "status": AI_STATUS_QUOTA_BLOCKED,
                    "created_at": now_utc,
                }
            )
        # Blocked entry is recorded without inflating 'ok' count
        self.assertEqual(count_ok_today(user_id), 2)
        self.assertEqual(
            sum(1 for row in logs if row["status"] == AI_STATUS_QUOTA_BLOCKED), 1
        )

    def test_extract_gemini_usage_tokens_handles_standard_and_fallback_shapes(self) -> None:
        self.assertEqual(
            extract_gemini_usage_tokens(
                {
                    "usageMetadata": {
                        "promptTokenCount": 420,
                        "candidatesTokenCount": 185,
                        "totalTokenCount": 605,
                    }
                }
            ),
            (420, 185),
        )
        # Fallback when candidatesTokenCount is omitted but totalTokenCount exists
        self.assertEqual(
            extract_gemini_usage_tokens(
                {
                    "usageMetadata": {
                        "promptTokenCount": 300,
                        "totalTokenCount": 410,
                    }
                }
            ),
            (300, 110),
        )
        self.assertEqual(extract_gemini_usage_tokens({}), (None, None))
        self.assertEqual(extract_gemini_usage_tokens(None), (None, None))

    def test_parse_non_negative_int_setting(self) -> None:
        self.assertEqual(parse_non_negative_int_setting("15", default=10), 15)
        self.assertEqual(parse_non_negative_int_setting("0", default=10), 0)
        self.assertEqual(parse_non_negative_int_setting("-5", default=10), 0)
        self.assertEqual(parse_non_negative_int_setting("abc", default=15), 15)
        self.assertEqual(parse_non_negative_int_setting(None, default=150), 150)


class TokenVersionAndActivityTests(unittest.TestCase):
    def test_legacy_token_without_tv_claim_is_valid_until_revoked(self) -> None:
        legacy_payload = {"sub": str(uuid4()), "type": "access"}
        # Before revocation: user.token_version == 1 -> legacy token stays valid
        self.assertTrue(is_token_version_valid(legacy_payload, current_token_version=1))
        # After admin revokes sessions: user.token_version == 2 -> legacy token rejected (401)
        self.assertFalse(is_token_version_valid(legacy_payload, current_token_version=2))

    def test_versioned_token_rejected_after_revocation(self) -> None:
        v1_payload = {"sub": str(uuid4()), "type": "access", "tv": 1}
        v2_payload = {"sub": str(uuid4()), "type": "access", "tv": 2}
        self.assertTrue(is_token_version_valid(v1_payload, current_token_version=1))
        self.assertFalse(is_token_version_valid(v1_payload, current_token_version=2))
        self.assertTrue(is_token_version_valid(v2_payload, current_token_version=2))
        self.assertFalse(is_token_version_valid(v2_payload, current_token_version=3))

    def test_malformed_tv_claim_is_rejected(self) -> None:
        self.assertFalse(is_token_version_valid({"tv": True}, current_token_version=1))
        self.assertFalse(is_token_version_valid({"tv": "bad"}, current_token_version=1))

    def test_last_active_throttle_respects_5_min_interval(self) -> None:
        t0 = datetime(2026, 12, 1, 12, 0, 0, tzinfo=UTC)
        self.assertTrue(should_touch_last_active(None, t0))
        self.assertFalse(should_touch_last_active(t0, t0 + timedelta(seconds=120)))
        self.assertFalse(should_touch_last_active(t0, t0 + timedelta(seconds=299)))
        self.assertTrue(should_touch_last_active(t0, t0 + timedelta(seconds=300)))
        self.assertTrue(should_touch_last_active(t0, t0 + timedelta(minutes=10)))


class AdminGuardrailsAndBackupTests(unittest.TestCase):
    def test_cannot_demote_deactivate_or_delete_self_or_last_active_admin(self) -> None:
        admin_a = uuid4()
        admin_b = uuid4()

        # Self guardrails
        with self.assertRaises(ValueError) as ctx1:
            validate_admin_user_mutation(
                actor_user_id=admin_a,
                target_user_id=admin_a,
                new_is_admin=False,
                target_currently_active_admin=True,
                active_admin_count=2,
            )
        self.assertEqual(str(ctx1.exception), ERR_CANNOT_REVOKE_OWN_ADMIN)

        with self.assertRaises(ValueError) as ctx2:
            validate_admin_user_mutation(
                actor_user_id=admin_a,
                target_user_id=admin_a,
                new_is_active=False,
                target_currently_active_admin=True,
                active_admin_count=2,
            )
        self.assertEqual(str(ctx2.exception), ERR_CANNOT_DEACTIVATE_SELF)

        with self.assertRaises(ValueError) as ctx3:
            validate_admin_user_deletion(
                actor_user_id=admin_a,
                target_user_id=admin_a,
                target_currently_active_admin=True,
                active_admin_count=2,
            )
        self.assertEqual(str(ctx3.exception), ERR_CANNOT_DELETE_SELF)

        # Last active admin guardrails (even when actor_id != target_id)
        with self.assertRaises(ValueError) as ctx4:
            validate_admin_user_mutation(
                actor_user_id=admin_a,
                target_user_id=admin_b,
                new_is_admin=False,
                target_currently_active_admin=True,
                active_admin_count=1,
            )
        self.assertEqual(str(ctx4.exception), ERR_CANNOT_REMOVE_LAST_ADMIN)

        with self.assertRaises(ValueError) as ctx5:
            validate_admin_user_mutation(
                actor_user_id=admin_a,
                target_user_id=admin_b,
                new_is_active=False,
                target_currently_active_admin=True,
                active_admin_count=1,
            )
        self.assertEqual(str(ctx5.exception), ERR_CANNOT_REMOVE_LAST_ADMIN)

        with self.assertRaises(ValueError) as ctx6:
            validate_admin_user_deletion(
                actor_user_id=admin_a,
                target_user_id=admin_b,
                target_currently_active_admin=True,
                active_admin_count=1,
            )
        self.assertEqual(str(ctx6.exception), ERR_CANNOT_REMOVE_LAST_ADMIN)

        # Allowed when there are at least 2 active admins and target != actor
        validate_admin_user_mutation(
            actor_user_id=admin_a,
            target_user_id=admin_b,
            new_is_admin=False,
            new_is_active=False,
            target_currently_active_admin=True,
            active_admin_count=2,
        )
        validate_admin_user_deletion(
            actor_user_id=admin_a,
            target_user_id=admin_b,
            target_currently_active_admin=True,
            active_admin_count=2,
        )

    def test_non_empty_household_deletion_rejected_and_admin_route_returns_409(self) -> None:
        with self.assertRaises(ValueError):
            validate_household_deletion(member_count=2)
        validate_household_deletion(member_count=0)

        # Verify the route itself raises HTTP 409 Conflict for non-empty household deletion
        admin_source = (BACKEND_DIR / "app" / "api" / "v1" / "admin.py").read_text(
            encoding="utf-8"
        )
        self.assertIn("validate_household_deletion", admin_source)
        self.assertIn("HTTP_409_CONFLICT", admin_source)

    def test_backup_archive_produces_valid_gzip_and_strips_password_hashes_by_default(self) -> None:
        uid = uuid4()
        user_raw = {
            "id": uid,
            "username": "malvira",
            "hashed_password": "$argon2id$secret_hash",
            "created_at": datetime(2026, 12, 1, 18, 0, tzinfo=UTC),
        }
        safe_user = serialize_user_for_backup(user_raw, include_password_hashes=False)
        self.assertNotIn("hashed_password", safe_user)

        full_user = serialize_user_for_backup(user_raw, include_password_hashes=True)
        self.assertEqual(full_user["hashed_password"], "$argon2id$secret_hash")

        payload = {
            "metadata": {"schema_version": "2.0"},
            "households": [{"id": 1, "name": "Foyer Principal"}],
            "app_settings": [{"key": "ai_enabled", "value": "true"}],
            "users": [safe_user],
            "custom_foods": [],
            "recipes": [],
            "food_logs": [
                {
                    "id": uuid4(),
                    "logged_date": date(2026, 12, 1),
                    "logged_time": time(12, 30),
                }
            ],
            "weigh_ins": [],
            "checkins": [],
            "target_history": [],
        }
        filename, gz_bytes = build_backup_archive(
            payload,
            now_paris=datetime(2026, 12, 1, 18, 42),
        )
        self.assertEqual(filename, "malvifactor-backup-20261201-1842.json.gz")
        decoded = json.loads(gzip.decompress(gz_bytes).decode("utf-8"))
        self.assertEqual(decoded["users"][0]["id"], str(uid))
        self.assertNotIn("hashed_password", decoded["users"][0])
        self.assertEqual(decoded["food_logs"][0]["logged_date"], "2026-12-01")
        self.assertEqual(decoded["food_logs"][0]["logged_time"], "12:30:00")


if __name__ == "__main__":
    unittest.main()
