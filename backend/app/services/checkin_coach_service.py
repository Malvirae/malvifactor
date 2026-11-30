"""Deterministic, zero-LLM friendly French coach narrative generator for weekly check-ins.

Produces warm, varied, motivating copy using informal French ("tu") in < 1 ms,
with zero external API calls or quota usage.
"""

from dataclasses import dataclass

from app.services.tdee_math import AlgorithmStatus, WeeklyRecapResult


@dataclass(slots=True)
class CoachHighlight:
    """Short emoji-prefixed highlight pill for the weekly check-in recap."""

    emoji: str
    text: str


@dataclass(slots=True)
class CoachNarrative:
    """Friendly coach copy accompanying a 7-day weekly check-in recap."""

    headline: str
    summary: str
    tdee_explanation: str
    highlights: list[CoachHighlight]


def _pick_variant(variants: tuple[str, ...], seed: int) -> str:
    return variants[abs(seed) % len(variants)]


def _fmt_int_fr(value: float) -> str:
    rounded = int(round(value))
    return f"{rounded:,}".replace(",", " ")


def _fmt_kg_fr(value: float, *, decimals: int = 1, signed: bool = False) -> str:
    sign = "+" if signed and value > 0 else ""
    return f"{sign}{value:.{decimals}f}".replace(".", ",") + " kg"


def _fmt_kcal_delta(delta: float) -> str:
    rounded = int(round(delta))
    sign = "+" if rounded > 0 else ""
    return f"{sign}{rounded} kcal"


def build_weekly_coach_narrative(
    recap: WeeklyRecapResult,
    *,
    goal_type: str = "maintain",
    target_rate_kg_per_week: float = 0.0,
    algorithm_status: AlgorithmStatus = "paused",
) -> CoachNarrative:
    """Generate warm, deterministic French coach narrative from a 7-day WeeklyRecapResult."""
    seed = recap.period_end.toordinal()
    logged = recap.logged_days
    on_target = recap.days_on_target
    goal = (goal_type or "maintain").strip().lower()

    # 1. Headline tailored to weekly regularity
    if logged >= 7:
        if on_target >= 5:
            headline = _pick_variant(
                (
                    "Semaine parfaite, rien à redire !",
                    "7 jours sur 7 : quelle régularité !",
                    "Carton plein cette semaine !",
                ),
                seed,
            )
        else:
            headline = _pick_variant(
                (
                    "7/7 au compteur, suivi impeccable !",
                    "Présence au top toute la semaine !",
                    "Suivi sans faute sur les 7 jours !",
                ),
                seed,
            )
    elif logged >= 5:
        headline = _pick_variant(
            (
                "Belle semaine bien carrée !",
                "Super régularité cette semaine !",
                "Une semaine solide, bravo !",
            ),
            seed,
        )
    elif logged >= 3:
        headline = _pick_variant(
            (
                "Semaine plus relax, et c'est OK !",
                "Rythme cool cette semaine, on garde le cap !",
                "Semaine plus souple — l'essentiel c'est de continuer !",
            ),
            seed,
        )
    else:
        headline = _pick_variant(
            (
                "Semaine légère, on repart en douceur !",
                "Reprise tranquille cette semaine !",
                "Nouveau départ tout en douceur !",
            ),
            seed,
        )

    # 2. Warm summary paragraph combining logging, kcal/protein averages, and trend weight vs goal
    summary_parts: list[str] = []

    if logged == 0 or recap.avg_kcal is None:
        summary_parts.append(
            "Tu n'as pas encore enregistré de journée complète cette semaine — "
            "aucun souci, ça arrive à tout le monde et tu repars sur des bases propres dès aujourd'hui."
        )
    else:
        kcal_str = _fmt_int_fr(recap.avg_kcal)
        prot_fragment = (
            f" et {_fmt_int_fr(recap.avg_protein_g)} g de protéines"
            if recap.avg_protein_g is not None
            else ""
        )
        if logged >= 7:
            summary_parts.append(
                f"Tu as suivi les 7 jours sans rien lâcher, avec une moyenne de {kcal_str} kcal{prot_fragment}."
            )
        elif logged >= 5:
            summary_parts.append(
                f"Tu as suivi {logged} jours sur 7 avec une moyenne de {kcal_str} kcal{prot_fragment}."
            )
        elif logged >= 3:
            summary_parts.append(
                f"Tu as enregistré {logged} jours sur 7 cette semaine (moyenne de {kcal_str} kcal{prot_fragment}) : "
                "c'est déjà suffisant pour garder le fil sans pression."
            )
        else:
            jour_word = "jour" if logged == 1 else "jours"
            summary_parts.append(
                f"Tu as enregistré {logged} {jour_word} complet{'s' if logged > 1 else ''} cette semaine "
                f"(moyenne de {kcal_str} kcal{prot_fragment}) : quelques jours de plus la semaine prochaine "
                "aideront ton coach à affiner encore mieux tes cibles."
            )

    # Weight trend & goal alignment sentence
    w_end = recap.trend_weight_end_kg
    w_delta = recap.trend_weight_delta_kg
    if w_end is not None and w_delta is not None:
        w_end_str = _fmt_kg_fr(w_end, decimals=1)
        w_delta_str = _fmt_kg_fr(w_delta, decimals=2, signed=True)
        if goal == "maintain":
            if abs(w_delta) <= 0.20:
                summary_parts.append(
                    f"Ton poids tendance est resté super stable autour de {w_end_str} ({w_delta_str}) : "
                    "ton métabolisme tourne comme une horloge."
                )
            elif abs(w_delta) <= 0.50:
                summary_parts.append(
                    f"Ton poids tendance évolue tout doucement autour de {w_end_str} ({w_delta_str}), "
                    "pile dans ta zone de maintien confortable."
                )
            else:
                direction = "légèrement monté" if w_delta > 0 else "légèrement baissé"
                summary_parts.append(
                    f"Ton poids tendance a {direction} vers {w_end_str} ({w_delta_str}) — "
                    "rien de méchant, on réajuste gentiment tes calories pour revenir dans ta zone."
                )
        elif goal == "lose":
            if w_delta <= -0.10:
                summary_parts.append(
                    f"Ton poids tendance recule proprement vers {w_end_str} ({w_delta_str}) : "
                    "un rythme sain et durable, continue comme ça !"
                )
            elif w_delta <= 0.15:
                summary_parts.append(
                    f"Ton poids tendance fait une petite pause autour de {w_end_str} ({w_delta_str}) : "
                    "les paliers sont tout à fait normaux en perte de poids, on ajuste sereinement."
                )
            else:
                summary_parts.append(
                    f"Ton poids tendance remonte un peu vers {w_end_str} ({w_delta_str}) : "
                    "l'eau, le sel ou la fatigue jouent vite, on garde la tête froide et on recale en douceur."
                )
        else:  # gain
            if w_delta >= 0.08:
                summary_parts.append(
                    f"Ton poids tendance progresse proprement vers {w_end_str} ({w_delta_str}) : "
                    "une prise de masse bien maîtrisée !"
                )
            elif w_delta >= -0.10:
                summary_parts.append(
                    f"Ton poids tendance reste stable autour de {w_end_str} ({w_delta_str}) : "
                    "on va s'assurer que tu as assez de carburant pour continuer à progresser."
                )
            else:
                summary_parts.append(
                    f"Ton poids tendance a légèrement glissé vers {w_end_str} ({w_delta_str}) : "
                    "on ajuste tes apports à la hausse pour relancer ta prise de masse tranquillement."
                )
    elif w_end is not None:
        summary_parts.append(
            f"Poids tendance repéré à {_fmt_kg_fr(w_end, decimals=1)} — "
            "encore quelques pesées et on aura une tendance super nette."
        )
    else:
        summary_parts.append(
            "Pense à ajouter quelques pesées la semaine prochaine pour suivre l'évolution de ton poids tendance."
        )

    # Gentle protein nudge inside summary if logged and notably below target
    if (
        recap.avg_protein_g is not None
        and recap.target_protein_g is not None
        and recap.target_protein_g > 0
        and recap.avg_protein_g < 0.90 * recap.target_protein_g
    ):
        missing_g = int(round(recap.target_protein_g - recap.avg_protein_g))
        if missing_g >= 5:
            summary_parts.append(
                f"Petit clin d'œil côté protéines : tu es à environ {missing_g} g de ta cible, "
                "un yaourt skyr ou une portion de plus fera vite la différence."
            )

    summary = " ".join(summary_parts)

    # 3. Clear TDEE explanation
    tdee_delta = recap.tdee_delta_kcal
    tdee_end = recap.tdee_end_kcal
    if algorithm_status == "paused" or tdee_delta is None or tdee_end is None:
        if tdee_end is not None and tdee_end > 0:
            tdee_explanation = (
                f"Ta dépense reste calée autour de {_fmt_int_fr(tdee_end)} kcal pendant que "
                "l'algorithme collecte encore quelques jours de suivi et de pesées pour s'affiner."
            )
        else:
            tdee_explanation = (
                "L'algorithme attend encore quelques jours de suivi et de pesées avant d'ajuster "
                "ta dépense — tes cibles restent stables en attendant."
            )
    elif tdee_delta >= 25:
        tdee_explanation = (
            f"Ta dépense estimée grimpe nettement ({_fmt_kcal_delta(tdee_delta)}) cette semaine "
            f"pour atteindre {_fmt_int_fr(tdee_end)} kcal : ton activité ou ton métabolisme tourne fort, "
            "on remonte tes apports pour suivre le rythme !"
        )
    elif tdee_delta >= 5:
        tdee_explanation = (
            f"Ta dépense estimée prend {_fmt_kcal_delta(tdee_delta)} cette semaine — "
            "ton corps brûle un poil plus que prévu, on ajuste tranquillement tes apports à la hausse."
        )
    elif tdee_delta > -5:
        tdee_explanation = (
            f"Ta dépense estimée reste super stable autour de {_fmt_int_fr(tdee_end)} kcal — "
            "ton estimation est bien calibrée, pas besoin de chambouler ton programme."
        )
    elif tdee_delta > -25:
        tdee_explanation = (
            f"Ta dépense estimée recule très légèrement ({_fmt_kcal_delta(tdee_delta)}) cette semaine — "
            "un petit micro-ajustement suffit pour rester pile aligné avec ton objectif."
        )
    else:
        tdee_explanation = (
            f"Ta dépense estimée baisse de {_fmt_kcal_delta(tdee_delta)} cette semaine — "
            "pas de stress, les fluctuations normales d'activité, de sommeil ou de rétention d'eau "
            "expliquent souvent cet écart. On ajuste tout en douceur pour rester sur de bons rails."
        )

    # 4. Crisp highlight pills (2 to 4 pills)
    highlights: list[CoachHighlight] = []

    if logged >= 7:
        highlights.append(CoachHighlight(emoji="🔥", text="Régularité parfaite : 7/7 jours suivis"))
    elif logged >= 5:
        highlights.append(
            CoachHighlight(emoji="🔥", text=f"Régularité au top : {logged}/7 jours suivis")
        )
    elif logged >= 3:
        highlights.append(
            CoachHighlight(emoji="✨", text=f"Semaine souple : {logged}/7 jours enregistrés")
        )
    else:
        highlights.append(
            CoachHighlight(emoji="🌱", text=f"Reprise en douceur : {logged}/7 jours enregistrés")
        )

    if recap.avg_protein_g is not None:
        prot_int = _fmt_int_fr(recap.avg_protein_g)
        if (
            recap.target_protein_g is not None
            and recap.target_protein_g > 0
            and recap.avg_protein_g >= 0.90 * recap.target_protein_g
        ):
            highlights.append(
                CoachHighlight(
                    emoji="🥩",
                    text=f"Objectif protéines largement tenu ({prot_int} g/j)",
                )
            )
        elif recap.target_protein_g is not None and recap.target_protein_g > 0:
            highlights.append(
                CoachHighlight(
                    emoji="🥩",
                    text=f"Protéines à booster un peu ({prot_int} / {_fmt_int_fr(recap.target_protein_g)} g)",
                )
            )
        else:
            highlights.append(
                CoachHighlight(emoji="🥩", text=f"Protéines moyennes : {prot_int} g/j")
            )

    if w_delta is not None:
        w_delta_str = _fmt_kg_fr(w_delta, decimals=2, signed=True)
        if abs(w_delta) <= 0.15:
            highlights.append(
                CoachHighlight(emoji="⚖️", text=f"Poids tendance stable ({w_delta_str})")
            )
        elif w_delta < 0:
            highlights.append(
                CoachHighlight(emoji="⚖️", text=f"Poids tendance en baisse ({w_delta_str})")
            )
        else:
            highlights.append(
                CoachHighlight(emoji="⚖️", text=f"Poids tendance en hausse ({w_delta_str})")
            )

    if on_target >= 4 and len(highlights) < 4:
        highlights.append(
            CoachHighlight(emoji="🎯", text=f"{on_target}/7 jours pile dans la cible calories")
        )
    elif tdee_delta is not None and abs(tdee_delta) >= 5 and len(highlights) < 4:
        highlights.append(
            CoachHighlight(
                emoji="⚡",
                text=f"Dépense (TDEE) : {_fmt_kcal_delta(tdee_delta)} cette semaine",
            )
        )

    _ = target_rate_kg_per_week
    return CoachNarrative(
        headline=headline,
        summary=summary,
        tdee_explanation=tdee_explanation,
        highlights=highlights,
    )
