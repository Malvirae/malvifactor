import asyncio
import base64
import json
import sys
import unittest
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.services.meal_ai_service import (  # noqa: E402
    MAX_LABEL_IMAGE_BYTES,
    MAX_MEAL_KCAL,
    MAX_MEAL_WEIGHT_G,
    MealAiNotConfiguredError,
    build_meal_estimate_payload,
    estimate_meal_with_gemini,
    parse_and_validate_meal_estimate,
)

_FAKE_JPEG = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00"
_FAKE_PNG = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"


class MealAiServiceTests(unittest.TestCase):
    def test_text_only_payload_uses_minimal_thinking_and_no_forbidden_fields(self) -> None:
        payload = build_meal_estimate_payload(
            description="2 tranches de brioche sucrée (~70 g)"
        )

        gen_cfg = payload["generationConfig"]
        self.assertEqual(gen_cfg["responseMimeType"], "application/json")
        self.assertEqual(gen_cfg["thinkingConfig"], {"thinkingLevel": "MINIMAL"})
        self.assertNotIn("thinkingBudget", gen_cfg["thinkingConfig"])
        self.assertNotIn("thinkingBudget", gen_cfg)
        self.assertNotIn("frequencyPenalty", gen_cfg)
        self.assertNotIn("presencePenalty", gen_cfg)

        parts = payload["contents"][0]["parts"]
        self.assertEqual(len(parts), 1)
        self.assertIn("2 tranches de brioche sucrée (~70 g)", parts[0]["text"])

    def test_image_and_text_payload_includes_both_parts_and_minimal_thinking(self) -> None:
        payload = build_meal_estimate_payload(
            description="Poulet grillé sans sauce, riz basmati ~150g cuit",
            image_bytes=_FAKE_JPEG,
            mime_type="image/jpeg",
        )

        gen_cfg = payload["generationConfig"]
        self.assertEqual(gen_cfg["responseMimeType"], "application/json")
        self.assertEqual(gen_cfg["thinkingConfig"], {"thinkingLevel": "MINIMAL"})
        self.assertNotIn("thinkingBudget", gen_cfg["thinkingConfig"])
        self.assertNotIn("frequencyPenalty", gen_cfg)
        self.assertNotIn("presencePenalty", gen_cfg)

        parts = payload["contents"][0]["parts"]
        self.assertEqual(len(parts), 2)
        self.assertIn("Poulet grillé sans sauce", parts[0]["text"])
        inline = parts[1]["inlineData"]
        self.assertEqual(inline["mimeType"], "image/jpeg")
        self.assertEqual(base64.b64decode(inline["data"]), _FAKE_JPEG)

    def test_image_only_payload_detects_png_mime(self) -> None:
        payload = build_meal_estimate_payload(image_bytes=_FAKE_PNG)
        parts = payload["contents"][0]["parts"]
        self.assertEqual(len(parts), 2)
        self.assertEqual(parts[1]["inlineData"]["mimeType"], "image/png")

    def test_empty_description_and_no_image_raises_value_error_400(self) -> None:
        with self.assertRaises(ValueError):
            build_meal_estimate_payload(description=None, image_bytes=None)
        with self.assertRaises(ValueError):
            build_meal_estimate_payload(description="   \n\t  ", image_bytes=None)

    def test_missing_api_key_raises_not_configured_503(self) -> None:
        with self.assertRaises(MealAiNotConfiguredError):
            asyncio.run(
                estimate_meal_with_gemini(
                    description="1 croissant au beurre",
                    api_key="",
                )
            )
        with self.assertRaises(MealAiNotConfiguredError):
            asyncio.run(
                estimate_meal_with_gemini(
                    image_bytes=_FAKE_JPEG,
                    mime_type="image/jpeg",
                    api_key=None,
                )
            )

    def test_oversized_image_raises_value_error(self) -> None:
        huge = _FAKE_JPEG + (b"\x00" * MAX_LABEL_IMAGE_BYTES)
        with self.assertRaises(ValueError):
            asyncio.run(
                estimate_meal_with_gemini(
                    image_bytes=huge,
                    mime_type="image/jpeg",
                    api_key="test-key",
                )
            )

    def test_parse_valid_complete_estimate_with_breakdown(self) -> None:
        raw = json.dumps(
            {
                "name": "Brioche tranchée (2 tranches)",
                "estimated_weight_g": "70",
                "kcal": "245,0",
                "protein_g": "6,2",
                "fat_g": "9,1",
                "carbs_g": "34,5",
                "fiber_g": "1,8",
                "confidence": "high",
                "notes": "Hypothèse : ~35 g par tranche de brioche tranchée standard.",
                "breakdown": [
                    {"item": "Brioche tranchée", "weight_g": 70.0, "kcal": 245.0}
                ],
            }
        )
        res = parse_and_validate_meal_estimate(raw)
        self.assertEqual(res["name"], "Brioche tranchée (2 tranches)")
        self.assertEqual(res["estimated_weight_g"], 70.0)
        self.assertEqual(res["kcal"], 245.0)
        self.assertEqual(res["protein_g"], 6.2)
        self.assertEqual(res["fat_g"], 9.1)
        self.assertEqual(res["carbs_g"], 34.5)
        self.assertEqual(res["fiber_g"], 1.8)
        self.assertEqual(res["confidence"], "high")
        self.assertEqual(len(res["breakdown"]), 1)
        self.assertEqual(res["warnings"], [])

    def test_missing_kcal_recalculated_from_macros(self) -> None:
        raw = json.dumps(
            {
                "name": "Assiette poulet riz",
                "estimated_weight_g": 320,
                "kcal": None,
                "protein_g": 40.0,
                "fat_g": 8.0,
                "carbs_g": 55.0,
                "fiber_g": 2.0,
                "confidence": "medium",
            }
        )
        res = parse_and_validate_meal_estimate(raw)
        # 4*40 + 9*8 + 4*55 = 160 + 72 + 220 = 452.0
        self.assertEqual(res["kcal"], 452.0)
        self.assertTrue(any("4P + 9L + 4G" in w for w in res["warnings"]))

    def test_incoherent_kcal_over_35_percent_deviation_is_corrected(self) -> None:
        raw = json.dumps(
            {
                "name": "Bol fromage blanc",
                "estimated_weight_g": 200,
                "kcal": 950.0,  # Way off compared to macros (4*16 + 9*6 + 4*8 = 150)
                "protein_g": 16.0,
                "fat_g": 6.0,
                "carbs_g": 8.0,
                "fiber_g": 0.0,
                "confidence": "low",
            }
        )
        res = parse_and_validate_meal_estimate(raw)
        self.assertEqual(res["kcal"], 150.0)
        self.assertTrue(any("> 35 %" in w for w in res["warnings"]))

    def test_negative_and_out_of_bounds_values_are_clamped_safely(self) -> None:
        raw = """```json
        {
          "name": "   ",
          "estimated_weight_g": 9999,
          "kcal": 12000,
          "protein_g": -12,
          "fat_g": 30,
          "carbs_g": 40,
          "confidence": "unknown",
          "breakdown": [
            {"item": "Plat principal", "weight_g": 250, "kcal": 430},
            {"item": "", "weight_g": 10, "kcal": 20}
          ]
        }
        ```"""
        res = parse_and_validate_meal_estimate(raw)
        self.assertEqual(res["name"], "Repas estimé (IA)")
        self.assertEqual(res["estimated_weight_g"], MAX_MEAL_WEIGHT_G)
        self.assertEqual(res["protein_g"], 0.0)
        self.assertLessEqual(res["kcal"], MAX_MEAL_KCAL)
        # 4*0 + 9*30 + 4*40 = 430 -> deviates >35% from 5000 so recalibrated to 430.0
        self.assertEqual(res["kcal"], 430.0)
        self.assertEqual(res["confidence"], "medium")
        self.assertEqual(len(res["breakdown"]), 1)
        self.assertGreaterEqual(len(res["warnings"]), 3)


if __name__ == "__main__":
    unittest.main()
