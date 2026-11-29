import sys
import unittest
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.services.serving_parser import (  # noqa: E402
    normalize_serving_input,
    parse_off_serving,
)


class ServingParserTests(unittest.TestCase):
    def test_parse_galette_with_quantity_and_parens(self) -> None:
        grams, label = parse_off_serving(10, "1 galette (10 g)")
        self.assertEqual(grams, 10.0)
        self.assertEqual(label, "galette")

    def test_parse_pot_inline_grams(self) -> None:
        grams, label = parse_off_serving(125, "1 pot 125g")
        self.assertEqual(grams, 125.0)
        self.assertEqual(label, "pot")

    def test_parse_grams_only_defaults_to_portion(self) -> None:
        grams, label = parse_off_serving(None, "30 g")
        self.assertEqual(grams, 30.0)
        self.assertEqual(label, "portion")

    def test_parse_plural_count_preserved(self) -> None:
        grams, label = parse_off_serving(45, "2 tranches (45 g)")
        self.assertEqual(grams, 45.0)
        self.assertEqual(label, "2 tranches")

    def test_parse_french_decimal_comma_from_text(self) -> None:
        grams, label = parse_off_serving(None, "1 biscuit (67,6 g)")
        self.assertEqual(grams, 67.6)
        self.assertEqual(label, "biscuit")

    def test_parse_centiliters_converted_to_ml_grams(self) -> None:
        grams, label = parse_off_serving(None, "1 verre (25 cl)")
        self.assertEqual(grams, 250.0)
        self.assertEqual(label, "verre")

    def test_parse_quantity_only_without_text(self) -> None:
        grams, label = parse_off_serving("67,6", None)
        self.assertEqual(grams, 67.6)
        self.assertEqual(label, "portion")

    def test_parse_aberrant_values_ignored(self) -> None:
        self.assertEqual(parse_off_serving(0, ""), (None, None))
        self.assertEqual(parse_off_serving(-5, "-5 g"), (None, None))
        self.assertEqual(parse_off_serving(9999, "1 carton (9999 g)"), (None, None))
        self.assertEqual(parse_off_serving(None, "sans poids"), (None, None))

    def test_parse_fallback_to_text_when_quantity_aberrant(self) -> None:
        grams, label = parse_off_serving(0, "1 barre 40g")
        self.assertEqual(grams, 40.0)
        self.assertEqual(label, "barre")

    def test_normalize_serving_input_valid_and_default_label(self) -> None:
        self.assertEqual(
            normalize_serving_input(67.64, "  galette  "),
            (67.6, "galette"),
        )
        self.assertEqual(
            normalize_serving_input(100.0, None),
            (100.0, "portion"),
        )
        self.assertEqual(
            normalize_serving_input(100.0, "   "),
            (100.0, "portion"),
        )

    def test_normalize_serving_input_clears_when_none(self) -> None:
        self.assertEqual(
            normalize_serving_input(None, "galette"),
            (None, None),
        )

    def test_normalize_serving_input_rejects_invalid_bounds(self) -> None:
        with self.assertRaises(ValueError):
            normalize_serving_input(0.0, "portion")
        with self.assertRaises(ValueError):
            normalize_serving_input(-12.0, "portion")
        with self.assertRaises(ValueError):
            normalize_serving_input(5001.0, "portion")


if __name__ == "__main__":
    unittest.main()
