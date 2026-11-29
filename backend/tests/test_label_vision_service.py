import asyncio
import base64
import json
import sys
import unittest
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.services.label_vision_service import (  # noqa: E402
    LabelVisionNotConfiguredError,
    build_gemini_request_payload,
    decode_base64_image,
    detect_image_mime_type,
    extract_text_from_gemini_envelope,
    parse_and_validate_vision_response,
    parse_nutrition_label_with_gemini,
)

# Minimal valid JPEG magic bytes header for unit testing
_FAKE_JPEG = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00"
_FAKE_PNG = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"
_FAKE_WEBP = b"RIFF\x24\x00\x00\x00WEBPVP8 "


class LabelVisionServiceTests(unittest.TestCase):
    def test_request_payload_uses_minimal_thinking_and_omits_forbidden_fields(self) -> None:
        payload = build_gemini_request_payload(_FAKE_JPEG, "image/jpeg")

        gen_cfg = payload["generationConfig"]
        self.assertEqual(gen_cfg["responseMimeType"], "application/json")
        self.assertEqual(gen_cfg["thinkingConfig"], {"thinkingLevel": "MINIMAL"})
        self.assertNotIn("thinkingBudget", gen_cfg["thinkingConfig"])
        self.assertNotIn("thinkingBudget", gen_cfg)
        self.assertNotIn("frequencyPenalty", gen_cfg)
        self.assertNotIn("presencePenalty", gen_cfg)

        parts = payload["contents"][0]["parts"]
        inline = parts[1]["inlineData"]
        self.assertEqual(inline["mimeType"], "image/jpeg")
        self.assertEqual(base64.b64decode(inline["data"]), _FAKE_JPEG)

    def test_parse_complete_label_with_french_decimals_and_serving(self) -> None:
        raw = json.dumps(
            {
                "kcal_per_100g": "452,5",
                "kj_per_100g": 1893,
                "protein_per_100g": "8,4",
                "fat_per_100g": "17,2",
                "carbs_per_100g": "64,1",
                "fiber_per_100g": "3,6",
                "serving_size_g": 10,
                "serving_label": "1 galette (10 g)",
                "name": "Galettes de riz",
                "brand": "Bjorg",
            }
        )
        res = parse_and_validate_vision_response(raw)
        self.assertEqual(res["kcal_per_100g"], 452.5)
        self.assertEqual(res["protein_per_100g"], 8.4)
        self.assertEqual(res["fat_per_100g"], 17.2)
        self.assertEqual(res["carbs_per_100g"], 64.1)
        self.assertEqual(res["fiber_per_100g"], 3.6)
        self.assertEqual(res["serving_size_g"], 10.0)
        self.assertEqual(res["serving_label"], "galette")
        self.assertEqual(res["name"], "Galettes de riz")
        self.assertEqual(res["brand"], "Bjorg")
        self.assertEqual(res["engine"], "gemini_vision")
        self.assertEqual(res["confidence"], "high")
        self.assertEqual(res["warnings"], [])

    def test_parse_markdown_fenced_json_and_kj_conversion(self) -> None:
        raw = """```json
        {
          "kcal_per_100g": null,
          "kj_per_100g": 1673.6,
          "protein_per_100g": 10.0,
          "fat_per_100g": 12.0,
          "carbs_per_100g": 63.0,
          "fiber_per_100g": null,
          "serving_size_g": 30,
          "serving_label": null,
          "name": null,
          "brand": null
        }
        ```"""
        res = parse_and_validate_vision_response(raw)
        self.assertEqual(res["kcal_per_100g"], 400.0)
        self.assertEqual(res["serving_size_g"], 30.0)
        self.assertEqual(res["serving_label"], "portion")
        self.assertEqual(res["confidence"], "high")
        self.assertTrue(any("kJ" in w for w in res["warnings"]))

    def test_kj_accidentally_placed_in_kcal_is_auto_converted(self) -> None:
        raw = json.dumps(
            {
                "kcal_per_100g": 2092,
                "protein_per_100g": 7.0,
                "fat_per_100g": 24.0,
                "carbs_per_100g": 64.0,
            }
        )
        res = parse_and_validate_vision_response(raw)
        self.assertEqual(res["kcal_per_100g"], 500.0)
        self.assertTrue(any("kJ" in w for w in res["warnings"]))

    def test_missing_kcal_falls_back_to_4p_9l_4g(self) -> None:
        raw = json.dumps(
            {
                "kcal_per_100g": None,
                "kj_per_100g": None,
                "protein_per_100g": 20.0,
                "fat_per_100g": 10.0,
                "carbs_per_100g": 50.0,
            }
        )
        res = parse_and_validate_vision_response(raw)
        # 4*20 + 9*10 + 4*50 = 80 + 90 + 200 = 370.0
        self.assertEqual(res["kcal_per_100g"], 370.0)
        self.assertEqual(res["confidence"], "high")
        self.assertTrue(any("4P + 9L + 4G" in w for w in res["warnings"]))

    def test_aberrant_values_rejected_and_macro_sum_warned(self) -> None:
        raw = json.dumps(
            {
                "kcal_per_100g": 9999,
                "protein_per_100g": -5,
                "fat_per_100g": 140,
                "carbs_per_100g": 55,
                "serving_size_g": 8000,
                "serving_label": "carton",
            }
        )
        res = parse_and_validate_vision_response(raw)
        self.assertIsNone(res["kcal_per_100g"])
        self.assertIsNone(res["protein_per_100g"])
        self.assertIsNone(res["fat_per_100g"])
        self.assertEqual(res["carbs_per_100g"], 55.0)
        self.assertIsNone(res["serving_size_g"])
        self.assertIsNone(res["serving_label"])
        self.assertEqual(res["confidence"], "low")
        self.assertGreaterEqual(len(res["warnings"]), 3)

    def test_macro_sum_over_105_lowers_confidence(self) -> None:
        raw = json.dumps(
            {
                "kcal_per_100g": 450,
                "protein_per_100g": 50,
                "fat_per_100g": 30,
                "carbs_per_100g": 40,
            }
        )
        res = parse_and_validate_vision_response(raw)
        self.assertEqual(res["confidence"], "medium")
        self.assertTrue(any("dépasse 100 g" in w for w in res["warnings"]))

    def test_missing_api_key_raises_not_configured(self) -> None:
        with self.assertRaises(LabelVisionNotConfiguredError):
            asyncio.run(
                parse_nutrition_label_with_gemini(
                    image_bytes=_FAKE_JPEG,
                    mime_type="image/jpeg",
                    api_key="",
                )
            )
        with self.assertRaises(LabelVisionNotConfiguredError):
            asyncio.run(
                parse_nutrition_label_with_gemini(
                    image_bytes=_FAKE_JPEG,
                    mime_type="image/jpeg",
                    api_key=None,
                )
            )

    def test_mime_detection_and_base64_data_uri_decoding(self) -> None:
        self.assertEqual(detect_image_mime_type(_FAKE_JPEG), "image/jpeg")
        self.assertEqual(detect_image_mime_type(_FAKE_PNG), "image/png")
        self.assertEqual(detect_image_mime_type(_FAKE_WEBP), "image/webp")
        with self.assertRaises(ValueError):
            detect_image_mime_type(b"not an image", "application/pdf")

        b64 = base64.b64encode(_FAKE_PNG).decode("ascii")
        raw_bytes, mime = decode_base64_image(f"data:image/png;base64,{b64}")
        self.assertEqual(raw_bytes, _FAKE_PNG)
        self.assertEqual(mime, "image/png")

    def test_extract_text_from_gemini_envelope(self) -> None:
        envelope = {
            "candidates": [
                {
                    "content": {
                        "parts": [
                            {"text": '{"kcal_per_100g": 250}'},
                        ]
                    }
                }
            ]
        }
        self.assertEqual(
            extract_text_from_gemini_envelope(envelope),
            '{"kcal_per_100g": 250}',
        )


if __name__ == "__main__":
    unittest.main()
