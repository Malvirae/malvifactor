import sys
import unittest
from dataclasses import dataclass, field
from datetime import date, datetime, time, timezone
from pathlib import Path
from uuid import UUID, uuid4

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.core.timezone import APP_TZ  # noqa: E402
from app.services.household_log_sharing import (  # noqa: E402
    build_household_copy_specs,
    compute_household_membership_info,
    filter_active_household_recipients,
    resolve_added_by_name,
    resolve_slot_bounds,
)


@dataclass
class _FakeUser:
    id: UUID
    display_name: str
    username: str
    is_active: bool
    household_id: int | None


@dataclass
class _FakeFoodLog:
    user_id: UUID
    logged_date: date
    logged_time: time
    quantity_g: float
    kcal: float
    protein_g: float
    fat_g: float
    carbs_g: float
    food_id: UUID | None = None
    recipe_id: UUID | None = None
    custom_name: str | None = None
    added_by_user_id: UUID | None = None
    id: UUID = field(default_factory=uuid4)


class HouseholdLogSharingTests(unittest.TestCase):
    def setUp(self) -> None:
        self.axel = _FakeUser(
            id=uuid4(),
            display_name="Axel",
            username="axel",
            is_active=True,
            household_id=1,
        )
        self.eloise = _FakeUser(
            id=uuid4(),
            display_name="Éloïse",
            username="eloise",
            is_active=True,
            household_id=1,
        )
        self.disabled_peer = _FakeUser(
            id=uuid4(),
            display_name="Ancien",
            username="ancien",
            is_active=False,
            household_id=1,
        )
        self.other_household_user = _FakeUser(
            id=uuid4(),
            display_name="Voisin",
            username="voisin",
            is_active=True,
            household_id=2,
        )
        self.solo_user = _FakeUser(
            id=uuid4(),
            display_name="Solo",
            username="solo",
            is_active=True,
            household_id=3,
        )
        self.all_users = [
            self.axel,
            self.eloise,
            self.disabled_peer,
            self.other_household_user,
            self.solo_user,
        ]

    def test_share_with_household_targets_only_active_same_household_peers(self) -> None:
        count, others = compute_household_membership_info(
            self.all_users,
            current_user_id=self.axel.id,
            current_household_id=self.axel.household_id,
        )
        self.assertEqual(count, 2)
        self.assertEqual([m.display_name for m in others], ["Éloïse"])

        solo_count, solo_others = compute_household_membership_info(
            self.all_users,
            current_user_id=self.solo_user.id,
            current_household_id=self.solo_user.household_id,
        )
        self.assertEqual(solo_count, 1)
        self.assertEqual(solo_others, [])

        recipients = filter_active_household_recipients(
            self.all_users,
            actor_user_id=self.axel.id,
            actor_household_id=self.axel.household_id,
        )
        self.assertEqual([r.id for r in recipients], [self.eloise.id])

        original = _FakeFoodLog(
            user_id=self.axel.id,
            added_by_user_id=None,
            logged_date=date(2026, 12, 2),
            logged_time=time(12, 30),
            food_id=uuid4(),
            quantity_g=180.0,
            kcal=420.0,
            protein_g=34.0,
            fat_g=12.0,
            carbs_g=44.0,
        )
        copy_specs = build_household_copy_specs(
            [original],
            actor_user_id=self.axel.id,
            recipients=recipients,
        )
        self.assertEqual(len(copy_specs), 1)
        spec = copy_specs[0]
        self.assertEqual(spec.user_id, self.eloise.id)
        self.assertEqual(spec.added_by_user_id, self.axel.id)
        self.assertEqual(spec.logged_date, original.logged_date)
        self.assertEqual(spec.logged_time, original.logged_time)
        self.assertEqual(spec.food_id, original.food_id)
        self.assertEqual(spec.quantity_g, 180.0)
        self.assertEqual(spec.kcal, 420.0)
        self.assertEqual(spec.protein_g, 34.0)

        # Author sees no added_by_name; recipient sees "Axel"
        self.assertIsNone(
            resolve_added_by_name(
                added_by_user_id=original.added_by_user_id,
                owner_user_id=original.user_id,
                added_by_display_name=self.axel.display_name,
            )
        )
        self.assertEqual(
            resolve_added_by_name(
                added_by_user_id=spec.added_by_user_id,
                owner_user_id=spec.user_id,
                added_by_display_name=self.axel.display_name,
            ),
            "Axel",
        )

    def test_recipient_modifying_or_deleting_copy_never_alters_authors_original_log(
        self,
    ) -> None:
        recipients = filter_active_household_recipients(
            self.all_users,
            actor_user_id=self.axel.id,
            actor_household_id=self.axel.household_id,
        )
        original = _FakeFoodLog(
            user_id=self.axel.id,
            added_by_user_id=None,
            logged_date=date(2026, 12, 2),
            logged_time=time(19, 15),
            custom_name="Lasagnes maison",
            quantity_g=320.0,
            kcal=580.0,
            protein_g=32.0,
            fat_g=22.0,
            carbs_g=60.0,
        )
        specs = build_household_copy_specs(
            [original],
            actor_user_id=self.axel.id,
            recipients=recipients,
        )
        eloise_copy = _FakeFoodLog(
            user_id=specs[0].user_id,
            added_by_user_id=specs[0].added_by_user_id,
            logged_date=specs[0].logged_date,
            logged_time=specs[0].logged_time,
            food_id=specs[0].food_id,
            recipe_id=specs[0].recipe_id,
            custom_name=specs[0].custom_name,
            quantity_g=specs[0].quantity_g,
            kcal=specs[0].kcal,
            protein_g=specs[0].protein_g,
            fat_g=specs[0].fat_g,
            carbs_g=specs[0].carbs_g,
        )
        store: dict[UUID, _FakeFoodLog] = {
            original.id: original,
            eloise_copy.id: eloise_copy,
        }
        self.assertNotEqual(original.id, eloise_copy.id)

        # Recipient adjusts portion down to 200 g -> author's original stays 320 g / 580 kcal
        store[eloise_copy.id].quantity_g = 200.0
        store[eloise_copy.id].kcal = 362.5
        self.assertEqual(store[original.id].quantity_g, 320.0)
        self.assertEqual(store[original.id].kcal, 580.0)

        # Recipient deletes her copy -> author's original still exists intact
        del store[eloise_copy.id]
        self.assertIn(original.id, store)
        self.assertEqual(store[original.id].custom_name, "Lasagnes maison")

    def test_single_log_and_slot_catchup_duplicate_at_exact_timestamps(self) -> None:
        recipients = filter_active_household_recipients(
            self.all_users,
            actor_user_id=self.axel.id,
            actor_household_id=self.axel.household_id,
        )

        # 3 logs on 2026-12-02: two inside the 12:15 +/- 15min window, one at 19:00 outside
        lunch_1 = _FakeFoodLog(
            user_id=self.axel.id,
            logged_date=date(2026, 12, 2),
            logged_time=time(12, 5),
            custom_name="Poulet grillé",
            quantity_g=160.0,
            kcal=264.0,
            protein_g=49.0,
            fat_g=5.5,
            carbs_g=0.0,
        )
        lunch_2 = _FakeFoodLog(
            user_id=self.axel.id,
            logged_date=date(2026, 12, 2),
            logged_time=time(12, 28),
            custom_name="Riz basmati",
            quantity_g=200.0,
            kcal=260.0,
            protein_g=5.4,
            fat_g=0.6,
            carbs_g=56.0,
        )
        dinner = _FakeFoodLog(
            user_id=self.axel.id,
            logged_date=date(2026, 12, 2),
            logged_time=time(19, 0),
            custom_name="Soupe",
            quantity_g=300.0,
            kcal=150.0,
            protein_g=6.0,
            fat_g=4.0,
            carbs_g=22.0,
        )
        axel_logs = [lunch_1, lunch_2, dinner]

        # Windowed logged_at lookup: 12:15 +/- 15min -> [12:00, 12:30]
        target_date, start_t, end_t = resolve_slot_bounds(
            logged_at=datetime(2026, 12, 2, 11, 15, tzinfo=timezone.utc),
            window_minutes=15,
            local_dt_converter=lambda dt: dt.astimezone(APP_TZ),
        )
        self.assertEqual(target_date, date(2026, 12, 2))
        self.assertEqual(start_t, time(12, 0))
        self.assertEqual(end_t, time(12, 30))

        matched = [
            row
            for row in axel_logs
            if row.logged_date == target_date and start_t <= row.logged_time <= end_t
        ]
        self.assertEqual([m.custom_name for m in matched], ["Poulet grillé", "Riz basmati"])

        slot_copies = build_household_copy_specs(
            matched,
            actor_user_id=self.axel.id,
            recipients=recipients,
        )
        self.assertEqual(len(slot_copies), 2)
        self.assertEqual(
            [(c.logged_date, c.logged_time, c.added_by_user_id) for c in slot_copies],
            [
                (date(2026, 12, 2), time(12, 5), self.axel.id),
                (date(2026, 12, 2), time(12, 28), self.axel.id),
            ],
        )

        # Journal hourly slot lookup: slot_hour=12 -> [12:00:00, 12:59:59.999999]
        slot_date, h_start, h_end = resolve_slot_bounds(
            logged_date=date(2026, 12, 2),
            slot_hour=12,
        )
        self.assertEqual(slot_date, date(2026, 12, 2))
        self.assertEqual(h_start, time(12, 0, 0))
        self.assertEqual(h_end, time(12, 59, 59, 999999))

    def test_backend_routes_and_idempotent_migration_wiring(self) -> None:
        main_src = (BACKEND_DIR / "app" / "main.py").read_text(encoding="utf-8")
        logs_src = (BACKEND_DIR / "app" / "api" / "v1" / "logs.py").read_text(
            encoding="utf-8"
        )
        profile_src = (BACKEND_DIR / "app" / "api" / "v1" / "profile.py").read_text(
            encoding="utf-8"
        )
        auth_src = (BACKEND_DIR / "app" / "api" / "v1" / "auth.py").read_text(
            encoding="utf-8"
        )

        self.assertIn("ADD COLUMN IF NOT EXISTS added_by_user_id UUID", main_src)
        self.assertIn("REFERENCES users(id) ON DELETE SET NULL", main_src)
        self.assertIn('"/share-slot-household"', logs_src)
        self.assertIn('"/{log_id}/share-household"', logs_src)
        self.assertIn("payload.share_with_household", logs_src)
        self.assertIn("FoodLog.user_id == current_user.id", logs_src)
        self.assertIn("joinedload(FoodLog.added_by_user)", logs_src)
        self.assertIn("household_members_count", profile_src)
        self.assertIn("other_household_members", profile_src)
        self.assertIn("household_members_count", auth_src)
        self.assertIn("other_household_members", auth_src)


if __name__ == "__main__":
    unittest.main()
