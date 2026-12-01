import asyncio
import json
import sys
import unittest
from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from unittest.mock import AsyncMock, patch

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.services import ai_tools_service  # noqa: E402
from app.services.ai_tools_service import (  # noqa: E402
    LocalFoodCandidate,
    aggregate_30d_metrics,
    build_diagnostic_30d_payload,
    build_menu_scan_payload,
    build_recipe_import_payload,
    build_recipe_optimize_payload,
    can_refresh_diagnostic,
    generate_diagnostic_30d_with_gemini,
    hours_until_diagnostic_refresh,
    import_recipe_with_gemini,
    match_ingredient_candidate,
    optimize_recipe_with_gemini,
    parse_and_validate_diagnostic_30d,
    parse_and_validate_menu_scan,
    parse_and_validate_recipe_import,
    parse_and_validate_recipe_optimize,
    scan_menu_with_gemini,
)
from app.services.ai_usage_service import (  # noqa: E402
    AI_FEATURE_DIAGNOSTIC_30D,
    AI_FEATURE_MENU_SCAN,
    AI_FEATURE_RECIPE_IMPORT,
    AI_FEATURE_RECIPE_OPTIMIZE,
    AI_STATUS_OK,
    AI_STATUS_QUOTA_BLOCKED,
    evaluate_ai_quota,
)

_FAKE_JPEG = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00"


class Diagnostic30dAggregatorAndCacheTests(unittest.TestCase):
    def test_requires_at_least_7_logged_days_before_ai_call(self) -> None:
        end = date(2026, 12, 1)
        start = end - timedelta(days=29)
        intake = {
            start + timedelta(days=i): (2000.0, 150.0, 65.0, 200.0)
            for i in range(6)
        }
        with self.assertRaises(ValueError) as ctx:
            aggregate_30d_metrics(
                period_start=start,
                period_end=end,
                daily_intake=intake,
                daily_targets={},
                weight_points=[],
                tdee_start_kcal=2400.0,
                tdee_end_kcal=2450.0,
                goal_type="lose",
            )
        self.assertIn("7 jours", str(ctx.exception))

    def test_aggregates_weekday_vs_weekend_adherence_spikes_and_stays_compact(self) -> None:
        # 2026-11-02 (Monday) -> 2026-12-01 (Tuesday) = 30 days
        start = date(2026, 11, 2)
        end = date(2026, 12, 1)

        daily_intake = {}
        daily_targets = {}
        cursor = start
        while cursor <= end:
            daily_targets[cursor] = (2100.0, 150.0, 65.0, 220.0)
            if cursor.weekday() < 5:
                # Weekdays: disciplined around 2050 kcal, 155 g protein
                daily_intake[cursor] = (2050.0, 155.0, 62.0, 215.0)
            else:
                # Weekends: higher kcal (2650 kcal) and lower protein (110 g)
                daily_intake[cursor] = (2650.0, 110.0, 95.0, 320.0)
            cursor += timedelta(days=1)

        weights = [
            (date(2026, 11, 3), 80.2, 80.1),
            (date(2026, 11, 15), 81.5, 79.7),  # +1.8 kg raw water spike!
            (date(2026, 11, 30), 79.1, 79.2),
        ]

        metrics = aggregate_30d_metrics(
            period_start=start,
            period_end=end,
            daily_intake=daily_intake,
            daily_targets=daily_targets,
            weight_points=weights,
            tdee_start_kcal=2500.0,
            tdee_end_kcal=2580.0,
            goal_type="lose",
            target_rate_kg_per_week=-0.35,
        )

        self.assertEqual(metrics["days_logged"], 30)
        self.assertEqual(metrics["weekday_avg"]["kcal"], 2050)
        self.assertEqual(metrics["weekend_avg"]["kcal"], 2650)
        self.assertEqual(metrics["weekday_avg"]["protein_g"], 155.0)
        self.assertEqual(metrics["weekend_avg"]["protein_g"], 110.0)
        self.assertEqual(metrics["trend_weight_start_kg"], 80.1)
        self.assertEqual(metrics["trend_weight_end_kg"], 79.2)
        self.assertEqual(metrics["trend_weight_delta_kg"], -0.9)
        self.assertEqual(metrics["max_raw_weight_spike_kg"], 1.8)
        self.assertEqual(metrics["tdee_delta_kcal"], 80)

        # Compact payload check (~250 tokens max -> well under 1000 chars)
        payload = build_diagnostic_30d_payload(metrics)
        prompt_text = payload["contents"][0]["parts"][0]["text"]
        self.assertLess(len(prompt_text), 950)
        self.assertEqual(payload["generationConfig"]["responseMimeType"], "application/json")

    def test_diagnostic_cache_cooldown_and_latest_endpoint_never_calls_gemini(self) -> None:
        now = datetime(2026, 12, 1, 18, 0, tzinfo=UTC)
        self.assertTrue(can_refresh_diagnostic(None, now=now))
        self.assertEqual(hours_until_diagnostic_refresh(None, now=now), 0)

        recent = now - timedelta(hours=5, minutes=30)
        self.assertFalse(can_refresh_diagnostic(recent, now=now))
        self.assertEqual(hours_until_diagnostic_refresh(recent, now=now), 19)

        stale = now - timedelta(hours=24, minutes=1)
        self.assertTrue(can_refresh_diagnostic(stale, now=now))
        self.assertEqual(hours_until_diagnostic_refresh(stale, now=now), 0)

        # Verify GET /diagnostic-30d/latest in api/v1/ai.py strictly reads cache and never invokes Gemini or quota
        ai_route_src = (BACKEND_DIR / "app" / "api" / "v1" / "ai.py").read_text(
            encoding="utf-8"
        )
        latest_fn_start = ai_route_src.index("async def get_latest_diagnostic_30d")
        next_route_start = ai_route_src.index('@router.post("/diagnostic-30d"', latest_fn_start)
        latest_fn_body = ai_route_src[latest_fn_start:next_route_start]
        self.assertNotIn("generate_diagnostic_30d_with_gemini", latest_fn_body)
        self.assertNotIn("check_ai_quota", latest_fn_body)
        self.assertIn("AiDiagnostic", latest_fn_body)


class RecipeImportLocalMatcherTests(unittest.TestCase):
    def test_priority_order_custom_over_ciqual_over_off(self) -> None:
        candidates = [
            LocalFoodCandidate(
                id="off-1",
                name="Blanc de poulet rôti Fleury Michon",
                source="off",
            ),
            LocalFoodCandidate(
                id="ciqual-1",
                name="Poulet, blanc, cru",
                source="ciqual",
            ),
            LocalFoodCandidate(
                id="custom-1",
                name="Blanc de poulet fermier",
                source="custom",
                household_id=1,
            ),
        ]

        # 1. All 3 present -> household custom wins
        hit_custom = match_ingredient_candidate(
            search_query="blanc de poulet",
            raw_name="Escalope de blanc de poulet",
            candidates=candidates,
        )
        self.assertIsNotNone(hit_custom)
        self.assertEqual(hit_custom.id, "custom-1")

        # 2. Only Ciqual + OFF -> Ciqual wins
        hit_ciqual = match_ingredient_candidate(
            search_query="blanc de poulet",
            raw_name="Blanc de poulet",
            candidates=[candidates[0], candidates[1]],
        )
        self.assertIsNotNone(hit_ciqual)
        self.assertEqual(hit_ciqual.id, "ciqual-1")

        # 3. Only OFF -> OFF matches cleanly
        hit_off = match_ingredient_candidate(
            search_query="blanc de poulet",
            raw_name="Blanc de poulet",
            candidates=[candidates[0]],
        )
        self.assertIsNotNone(hit_off)
        self.assertEqual(hit_off.id, "off-1")

    def test_accent_insensitive_match_and_rejects_unrelated_custom_foods(self) -> None:
        candidates = [
            LocalFoodCandidate(id="c1", name="Yaourt grec 0%", source="custom"),
            LocalFoodCandidate(id="q1", name="Crème fraîche épaisse 15% MG", source="ciqual"),
            LocalFoodCandidate(id="q2", name="Oeuf, cru", source="ciqual"),
        ]

        hit_creme = match_ingredient_candidate(
            search_query="creme fraiche",
            raw_name="Crème fraîche",
            candidates=candidates,
        )
        self.assertIsNotNone(hit_creme)
        self.assertEqual(hit_creme.id, "q1")

        # Completely unrelated ingredient MUST return None (unmatched), never false-match custom food
        hit_none = match_ingredient_candidate(
            search_query="truffe noire",
            raw_name="Truffe noire du Périgord",
            candidates=candidates,
        )
        self.assertIsNone(hit_none)


class FourAiToolsMockAndQuotaEnforcementTests(unittest.TestCase):
    def test_all_four_routes_wire_check_ai_quota_and_record_ai_usage(self) -> None:
        ai_route_src = (BACKEND_DIR / "app" / "api" / "v1" / "ai.py").read_text(
            encoding="utf-8"
        )
        for feature_const in (
            "AI_FEATURE_MENU_SCAN",
            "AI_FEATURE_DIAGNOSTIC_30D",
            "AI_FEATURE_RECIPE_IMPORT",
            "AI_FEATURE_RECIPE_OPTIMIZE",
        ):
            self.assertGreaterEqual(
                ai_route_src.count(feature_const),
                3,
                f"{feature_const} must appear in check_ai_quota and record_ai_usage paths",
            )

    def test_mocked_gemini_calls_for_all_4_tools_and_quota_gating(self) -> None:
        usage_ledger: list[dict] = []

        async def run_with_quota(feature: str, limit: int, fn):
            used_ok = sum(1 for row in usage_ledger if row["status"] == AI_STATUS_OK)
            decision = evaluate_ai_quota(
                ai_enabled=True,
                global_daily_limit=150,
                default_user_daily_limit=limit,
                user_daily_limit_override=None,
                global_used_today=used_ok,
                user_used_today=used_ok,
                feature=feature,
            )
            if not decision.allowed:
                usage_ledger.append({"feature": feature, "status": AI_STATUS_QUOTA_BLOCKED})
                raise PermissionError(f"{decision.http_status}:{decision.code}")
            res = await fn()
            usage_ledger.append({"feature": feature, "status": AI_STATUS_OK})
            return res

        menu_json = json.dumps(
            {
                "summary": "Vise le pavé de saumon grillé pour caler tes protéines ce soir.",
                "recommendations": [
                    {
                        "dish_name": "Pavé de saumon grillé & haricots verts",
                        "rank": 1,
                        "fit_badge": "Idéal",
                        "estimated_kcal": 520,
                        "protein_g": 44,
                        "fat_g": 24,
                        "carbs_g": 28,
                        "reason": "Ultra riche en protéines et pile dans tes 680 kcal restantes.",
                        "tip": "Demande la sauce béarnaise à part.",
                    },
                    {
                        "dish_name": "Tartare de bœuf & salade",
                        "rank": 2,
                        "fit_badge": "Très bon choix",
                        "estimated_kcal": 580,
                        "protein_g": 42,
                        "fat_g": 28,
                        "carbs_g": 35,
                        "reason": "Très bon apport protéique.",
                        "tip": "Partage les frites si tu veux rester léger.",
                    },
                ],
            }
        )
        diag_json = json.dumps(
            {
                "headline": "Super régularité en semaine, petit levier le week-end",
                "overview": "Tu tiens très bien ton cap du lundi au vendredi et ton poids tendance baisse doucement.",
                "patterns": [
                    {
                        "emoji": "📅",
                        "title": "Écart week-end (+600 kcal)",
                        "detail": "Tes samedis/dimanches montent à 2650 kcal contre 2050 kcal en semaine.",
                    }
                ],
                "action_plan": [
                    "Garde un petit-déjeuner riche en protéines le samedi matin.",
                    "Anticipe tes sorties resto avec le scanner de menu.",
                ],
            }
        )
        import_json = json.dumps(
            {
                "name": "Poulet curry express",
                "servings": 2,
                "ingredients": [
                    {
                        "raw_name": "Blanc de poulet",
                        "search_query": "poulet blanc",
                        "quantity_g": 300,
                        "fallback_kcal_100g": 120,
                        "fallback_protein_100g": 23,
                        "fallback_fat_100g": 2.5,
                        "fallback_carbs_100g": 0,
                    },
                    {
                        "raw_name": "Lait de coco",
                        "search_query": "lait de coco",
                        "quantity_g": 200,
                        "fallback_kcal_100g": 185,
                        "fallback_protein_100g": 2,
                        "fallback_fat_100g": 18,
                        "fallback_carbs_100g": 3,
                    },
                ],
            }
        )
        optimize_json = json.dumps(
            {
                "summary": "+16 g de protéines et -140 kcal par part en remplaçant la crème par du skyr.",
                "estimated_new_per_serving": {
                    "kcal": 410,
                    "protein_g": 45,
                    "fat_g": 10,
                    "carbs_g": 34,
                },
                "swaps": [
                    {
                        "action": "replace",
                        "original_ingredient": "Crème fraîche entière",
                        "suggested_ingredient": "Skyr nature",
                        "suggested_quantity_g": 150,
                        "reason": "Ajoute 15 g de protéines tout en divisant les lipides par 10.",
                    }
                ],
            }
        )

        async def scenario() -> None:
            with patch.object(
                ai_tools_service, "call_gemini_json", new=AsyncMock(side_effect=[
                    menu_json,
                    diag_json,
                    import_json,
                    optimize_json,
                ])
            ) as mock_call:
                # 4 calls allowed with daily limit = 4
                r1 = await run_with_quota(
                    AI_FEATURE_MENU_SCAN,
                    4,
                    lambda: scan_menu_with_gemini(
                        image_bytes=_FAKE_JPEG,
                        mime_type="image/jpeg",
                        remaining_kcal=680,
                        remaining_protein_g=48,
                        remaining_fat_g=25,
                        remaining_carbs_g=60,
                        note="envie de poisson",
                        api_key="fake-key",
                    ),
                )
                self.assertEqual(r1["recommendations"][0]["fit_badge"], "Idéal")

                r2 = await run_with_quota(
                    AI_FEATURE_DIAGNOSTIC_30D,
                    4,
                    lambda: generate_diagnostic_30d_with_gemini(
                        metrics={"days_logged": 28},
                        api_key="fake-key",
                    ),
                )
                self.assertIn("semaine", r2["headline"].lower())

                r3 = await run_with_quota(
                    AI_FEATURE_RECIPE_IMPORT,
                    4,
                    lambda: import_recipe_with_gemini(
                        text="300g poulet, 200ml lait de coco",
                        api_key="fake-key",
                    ),
                )
                self.assertEqual(r3["servings"], 2)
                self.assertEqual(len(r3["ingredients"]), 2)

                r4 = await run_with_quota(
                    AI_FEATURE_RECIPE_OPTIMIZE,
                    4,
                    lambda: optimize_recipe_with_gemini(
                        recipe_name="Poulet crème",
                        servings_count=2,
                        per_serving_macros={"kcal": 550, "protein_g": 29, "fat_g": 26, "carbs_g": 34},
                        ingredients_summary=[{"name": "Crème fraîche entière", "quantity_g": 150}],
                        goal="more_protein",
                        api_key="fake-key",
                    ),
                )
                self.assertEqual(r4["swaps"][0]["action"], "replace")
                self.assertEqual(mock_call.await_count, 4)

                # 5th call is blocked by quota (429) without touching Gemini
                with self.assertRaises(PermissionError) as ctx:
                    await run_with_quota(
                        AI_FEATURE_MENU_SCAN,
                        4,
                        lambda: scan_menu_with_gemini(
                            image_bytes=_FAKE_JPEG,
                            mime_type="image/jpeg",
                            remaining_kcal=500,
                            remaining_protein_g=40,
                            remaining_fat_g=15,
                            remaining_carbs_g=50,
                            api_key="fake-key",
                        ),
                    )
                self.assertIn("429:ai_user_quota_exceeded", str(ctx.exception))
                self.assertEqual(mock_call.await_count, 4)

        asyncio.run(scenario())
        self.assertEqual(sum(1 for row in usage_ledger if row["status"] == AI_STATUS_OK), 4)
        self.assertEqual(
            sum(1 for row in usage_ledger if row["status"] == AI_STATUS_QUOTA_BLOCKED), 1
        )

    def test_parsers_and_payload_builders_enforce_strict_json_and_minimal_thinking(self) -> None:
        p1 = build_menu_scan_payload(
            image_bytes=_FAKE_JPEG,
            mime_type="image/jpeg",
            remaining_kcal=700,
            remaining_protein_g=50,
            remaining_fat_g=22,
            remaining_carbs_g=70,
        )
        p2 = build_recipe_import_payload(text="2 œufs, 100g avoine")
        p3 = build_recipe_optimize_payload(
            recipe_name="Pâtes carbo",
            servings_count=2,
            per_serving_macros={"kcal": 650, "protein_g": 24, "fat_g": 28, "carbs_g": 72},
            ingredients_summary=[{"name": "Lardons", "quantity_g": 150}],
            goal="fewer_calories",
        )
        for p in (p1, p2, p3):
            self.assertEqual(p["generationConfig"]["responseMimeType"], "application/json")
            self.assertEqual(
                p["generationConfig"]["thinkingConfig"], {"thinkingLevel": "MINIMAL"}
            )

        # Verify parser handles fenced JSON and invalid badge fallback
        parsed_menu = parse_and_validate_menu_scan(
            '```json\n{"summary":"Top","recommendations":[{"dish_name":"Salade César","rank":1,"fit_badge":"unknown","estimated_kcal":480,"protein_g":36,"fat_g":18,"carbs_g":35,"reason":"Bien","tip":"Sauce à part"}]}\n```'
        )
        self.assertEqual(parsed_menu["recommendations"][0]["fit_badge"], "Idéal")

        parsed_diag = parse_and_validate_diagnostic_30d(
            '{"headline":"Cap tenu","overview":"Très bien.","patterns":[],"action_plan":[]}'
        )
        self.assertGreaterEqual(len(parsed_diag["patterns"]), 1)
        self.assertGreaterEqual(len(parsed_diag["action_plan"]), 1)

        parsed_imp = parse_and_validate_recipe_import(
            '{"name":"Omelette","servings":0,"ingredients":[{"raw_name":"Oeufs","quantity_g":110,"fallback_protein_100g":13,"fallback_fat_100g":10,"fallback_carbs_100g":1}]}'
        )
        self.assertEqual(parsed_imp["servings"], 2)
        self.assertGreater(parsed_imp["ingredients"][0]["fallback_kcal_100g"], 0)

        parsed_opt = parse_and_validate_recipe_optimize(
            '{"summary":"Top","estimated_new_per_serving":{"kcal":420,"protein_g":35,"fat_g":12,"carbs_g":42},"swaps":[{"action":"invalid","original_ingredient":"Beurre","suggested_ingredient":"Compote","suggested_quantity_g":60,"reason":"Moins gras"}]}'
        )
        self.assertEqual(parsed_opt["swaps"][0]["action"], "replace")


if __name__ == "__main__":
    unittest.main()
