import sys
import unittest
from pathlib import Path
from uuid import uuid4

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.services.access_control import (  # noqa: E402
    ERR_CANNOT_DEACTIVATE_SELF,
    ERR_CANNOT_DELETE_SELF,
    ERR_CANNOT_REVOKE_OWN_ADMIN,
    ERR_PUBLIC_REGISTRATION_DISABLED,
    FoodRecordStub,
    can_access_food,
    can_access_recipe,
    can_manage_custom_food,
    filter_visible_foods,
    is_user_admin_allowed,
    matches_admin_username,
    parse_bool_setting,
    resolve_barcode_candidate,
    validate_admin_user_deletion,
    validate_admin_user_mutation,
    validate_household_deletion,
    validate_public_registration_allowed,
)


class AdminAccessControlTests(unittest.TestCase):
    def test_admin_username_matching_is_case_insensitive_and_supports_email_local(self) -> None:
        self.assertTrue(
            matches_admin_username(
                username="malvira",
                email="axel@example.com",
                admin_username="malvira",
            )
        )
        self.assertTrue(
            matches_admin_username(
                username="Malvira",
                email="other@example.com",
                admin_username="malvira",
            )
        )
        self.assertTrue(
            matches_admin_username(
                username="axel",
                email="Malvira@example.com",
                admin_username="malvira",
            )
        )
        self.assertFalse(
            matches_admin_username(
                username="maman",
                email="maman@example.com",
                admin_username="malvira",
            )
        )

    def test_require_admin_allows_only_active_admins(self) -> None:
        # Standard user -> forbidden (403)
        self.assertFalse(is_user_admin_allowed(is_active=True, is_admin=False))
        # Deactivated admin -> forbidden (403)
        self.assertFalse(is_user_admin_allowed(is_active=False, is_admin=True))
        # Active admin (e.g. malvira) -> allowed (200)
        self.assertTrue(is_user_admin_allowed(is_active=True, is_admin=True))

    def test_admin_cannot_deactivate_revoke_or_delete_self(self) -> None:
        admin_id = uuid4()
        other_id = uuid4()

        with self.assertRaises(ValueError) as ctx_deact:
            validate_admin_user_mutation(
                actor_user_id=admin_id,
                target_user_id=admin_id,
                new_is_active=False,
            )
        self.assertEqual(str(ctx_deact.exception), ERR_CANNOT_DEACTIVATE_SELF)

        with self.assertRaises(ValueError) as ctx_revoke:
            validate_admin_user_mutation(
                actor_user_id=admin_id,
                target_user_id=admin_id,
                new_is_admin=False,
            )
        self.assertEqual(str(ctx_revoke.exception), ERR_CANNOT_REVOKE_OWN_ADMIN)

        with self.assertRaises(ValueError) as ctx_del:
            validate_admin_user_deletion(
                actor_user_id=admin_id,
                target_user_id=admin_id,
            )
        self.assertEqual(str(ctx_del.exception), ERR_CANNOT_DELETE_SELF)

        # Mutating or deleting another user is allowed
        validate_admin_user_mutation(
            actor_user_id=admin_id,
            target_user_id=other_id,
            new_is_active=False,
            new_is_admin=False,
        )
        validate_admin_user_deletion(
            actor_user_id=admin_id,
            target_user_id=other_id,
        )

    def test_household_deletion_blocked_while_members_exist(self) -> None:
        with self.assertRaises(ValueError):
            validate_household_deletion(member_count=1)
        with self.assertRaises(ValueError):
            validate_household_deletion(member_count=3)
        # Empty household can be deleted cleanly
        validate_household_deletion(member_count=0)

    def test_public_registration_lock_raises_403_when_disabled(self) -> None:
        self.assertFalse(parse_bool_setting(None, default=False))
        self.assertFalse(parse_bool_setting("false", default=True))
        self.assertTrue(parse_bool_setting("true", default=False))

        with self.assertRaises(PermissionError) as ctx:
            validate_public_registration_allowed(False)
        self.assertEqual(str(ctx.exception), ERR_PUBLIC_REGISTRATION_DISABLED)

        # Allowed when admin enables public registration
        validate_public_registration_allowed(True)


class HouseholdIsolationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.user_a1 = uuid4()
        self.user_a2 = uuid4()
        self.user_b1 = uuid4()
        self.hh_a = 1  # Foyer Principal
        self.hh_b = 2  # Foyer Maman

    def test_recipes_are_strictly_isolated_between_households(self) -> None:
        # Recipe created by A1 in Household A
        self.assertTrue(
            can_access_recipe(
                recipe_household_id=self.hh_a,
                recipe_created_by_user_id=self.user_a1,
                user_household_id=self.hh_a,
                user_id=self.user_a1,
            )
        )
        # Partner A2 in the same Household A CAN access it
        self.assertTrue(
            can_access_recipe(
                recipe_household_id=self.hh_a,
                recipe_created_by_user_id=self.user_a1,
                user_household_id=self.hh_a,
                user_id=self.user_a2,
            )
        )
        # User B1 in Household B CANNOT access Household A's recipe
        self.assertFalse(
            can_access_recipe(
                recipe_household_id=self.hh_a,
                recipe_created_by_user_id=self.user_a1,
                user_household_id=self.hh_b,
                user_id=self.user_b1,
            )
        )

    def test_food_search_shows_global_catalog_and_own_household_custom_only(self) -> None:
        catalog = [
            FoodRecordStub(
                id="ciqual-1",
                source="ciqual",
                external_id="25001",
                household_id=None,
                name="Poulet rôti",
            ),
            FoodRecordStub(
                id="off-1",
                source="off",
                external_id="3017620422003",
                household_id=None,
                name="Nutella",
            ),
            FoodRecordStub(
                id="custom-a",
                source="custom",
                external_id="9990001112223",
                household_id=self.hh_a,
                name="Granola maison Foyer A",
                created_by_user_id=self.user_a1,
            ),
            FoodRecordStub(
                id="custom-b",
                source="custom",
                external_id="8880001112224",
                household_id=self.hh_b,
                name="Soupe maison Foyer B",
                created_by_user_id=self.user_b1,
            ),
        ]

        # Household B sees Ciqual + OFF + custom-b, NEVER custom-a
        visible_b = {
            f.id
            for f in filter_visible_foods(
                catalog, user_household_id=self.hh_b, user_id=self.user_b1
            )
        }
        self.assertEqual(visible_b, {"ciqual-1", "off-1", "custom-b"})

        # Partner A2 in Household A sees Ciqual + OFF + custom-a, NEVER custom-b
        visible_a2 = {
            f.id
            for f in filter_visible_foods(
                catalog, user_household_id=self.hh_a, user_id=self.user_a2
            )
        }
        self.assertEqual(visible_a2, {"ciqual-1", "off-1", "custom-a"})

        # Household B cannot edit/delete/set serving on Household A's custom food
        self.assertFalse(
            can_manage_custom_food(
                food_source="custom",
                food_household_id=self.hh_a,
                food_created_by_user_id=self.user_a1,
                user_household_id=self.hh_b,
                user_id=self.user_b1,
            )
        )
        self.assertFalse(
            can_access_food(
                food_source="custom",
                food_household_id=self.hh_a,
                food_created_by_user_id=self.user_a1,
                user_household_id=self.hh_b,
                user_id=self.user_b1,
            )
        )

    def test_barcode_scan_isolates_custom_foods_and_supports_same_barcode_per_household(
        self,
    ) -> None:
        shared_unknown_barcode = "20481234"
        off_barcode = "3017620422003"

        # Scenario 1: Only Household A scanned unknown barcode -> Household B gets None (must NOT see A's food)
        only_a = [
            FoodRecordStub(
                id="custom-a-lidl",
                source="custom",
                external_id=shared_unknown_barcode,
                household_id=self.hh_a,
                name="Brioche Lidl Foyer A",
                created_by_user_id=self.user_a1,
            ),
            FoodRecordStub(
                id="off-global",
                source="off",
                external_id=off_barcode,
                household_id=None,
                name="Produit Global OFF",
            ),
        ]

        # A2 (same household A) resolves to A's scanned product
        resolved_a2 = resolve_barcode_candidate(
            only_a,
            barcode=shared_unknown_barcode,
            user_household_id=self.hh_a,
            user_id=self.user_a2,
        )
        self.assertIsNotNone(resolved_a2)
        self.assertEqual(resolved_a2.id, "custom-a-lidl")

        # B1 (Household B) MUST NOT receive Household A's scanned custom food!
        resolved_b1_unknown = resolve_barcode_candidate(
            only_a,
            barcode=shared_unknown_barcode,
            user_household_id=self.hh_b,
            user_id=self.user_b1,
        )
        self.assertIsNone(resolved_b1_unknown)

        # B1 CAN still resolve global OFF barcode
        resolved_b1_off = resolve_barcode_candidate(
            only_a,
            barcode=off_barcode,
            user_household_id=self.hh_b,
            user_id=self.user_b1,
        )
        self.assertIsNotNone(resolved_b1_off)
        self.assertEqual(resolved_b1_off.id, "off-global")

        # Scenario 2: Both Household A and Household B created a custom entry for the SAME barcode
        both_households = [
            *only_a,
            FoodRecordStub(
                id="custom-b-lidl",
                source="custom",
                external_id=shared_unknown_barcode,
                household_id=self.hh_b,
                name="Brioche Lidl Foyer B",
                created_by_user_id=self.user_b1,
            ),
        ]
        resolved_a = resolve_barcode_candidate(
            both_households,
            barcode=shared_unknown_barcode,
            user_household_id=self.hh_a,
            user_id=self.user_a1,
        )
        resolved_b = resolve_barcode_candidate(
            both_households,
            barcode=shared_unknown_barcode,
            user_household_id=self.hh_b,
            user_id=self.user_b1,
        )
        self.assertEqual(resolved_a.id, "custom-a-lidl")
        self.assertEqual(resolved_b.id, "custom-b-lidl")


if __name__ == "__main__":
    unittest.main()
