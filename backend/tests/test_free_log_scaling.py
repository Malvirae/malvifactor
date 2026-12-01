import sys
import unittest
from pathlib import Path

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from app.services.food_log_scaling import resolve_free_log_update


class FreeLogProportionalScalingTests(unittest.TestCase):
    def test_patch_quantity_150_to_120_without_macros_scales_to_80_percent(self) -> None:
        """Changing quantity_g from 150g to 120g without explicit macros recalculates to 80%."""
        res = resolve_free_log_update(
            old_quantity_g=150.0,
            old_kcal=500.0,
            old_protein_g=35.0,
            old_fat_g=15.0,
            old_carbs_g=55.0,
            new_quantity_g=120.0,
        )
        self.assertAlmostEqual(res.quantity_g, 120.0, places=2)
        self.assertAlmostEqual(res.kcal, 400.0, places=2)
        self.assertAlmostEqual(res.protein_g, 28.0, places=2)
        self.assertAlmostEqual(res.fat_g, 12.0, places=2)
        self.assertAlmostEqual(res.carbs_g, 44.0, places=2)

    def test_patch_with_explicit_macros_preserves_explicit_values(self) -> None:
        """Explicit macros in payload override proportional scaling verbatim."""
        res = resolve_free_log_update(
            old_quantity_g=150.0,
            old_kcal=500.0,
            old_protein_g=35.0,
            old_fat_g=15.0,
            old_carbs_g=55.0,
            new_quantity_g=120.0,
            new_kcal=420.0,
            new_protein_g=36.0,
            new_fat_g=11.5,
            new_carbs_g=42.0,
        )
        self.assertAlmostEqual(res.quantity_g, 120.0, places=2)
        self.assertAlmostEqual(res.kcal, 420.0, places=2)
        self.assertAlmostEqual(res.protein_g, 36.0, places=2)
        self.assertAlmostEqual(res.fat_g, 11.5, places=2)
        self.assertAlmostEqual(res.carbs_g, 42.0, places=2)

    def test_adding_informative_weight_when_old_quantity_was_zero_preserves_macros(
        self,
    ) -> None:
        """Setting a weight on a previously weightless free entry never zeroes out macros."""
        res = resolve_free_log_update(
            old_quantity_g=0.0,
            old_kcal=650.0,
            old_protein_g=40.0,
            old_fat_g=22.0,
            old_carbs_g=70.0,
            new_quantity_g=250.0,
        )
        self.assertAlmostEqual(res.quantity_g, 250.0, places=2)
        self.assertAlmostEqual(res.kcal, 650.0, places=2)
        self.assertAlmostEqual(res.protein_g, 40.0, places=2)
        self.assertAlmostEqual(res.fat_g, 22.0, places=2)
        self.assertAlmostEqual(res.carbs_g, 70.0, places=2)

    def test_logs_router_exposes_put_and_patch_wired_to_resolve_free_log_update(
        self,
    ) -> None:
        logs_src = (BACKEND_ROOT / "app" / "api" / "v1" / "logs.py").read_text(
            encoding="utf-8"
        )
        self.assertIn('@router.put("/{log_id}"', logs_src)
        self.assertIn('@router.patch("/{log_id}"', logs_src)
        self.assertIn("resolve_free_log_update(", logs_src)


if __name__ == "__main__":
    unittest.main()
