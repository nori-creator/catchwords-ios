"""What to fix, with the numbers: the Python twin of `SpeakDiagnosis.swift` (the review's feedback, 2026-12-05).

One judged try → up to three issues, most important first. Each issue names the syllable, what is off (a tone's rise,
fall, low point or height; a 3+3 said without its change; a light syllable said full; the breath of a stop; a syllable's
or the whole word's length; loudness), the learner's number and the natives' number. When every syllable is already in
the natives' range, `polish` is the one remaining gap still worth a word (the score saturates long before a near miss
is gone — README 「上達が目に見えるか」), with a line set so natives themselves rarely get one (diagnosis_eval.py).

The issue's kind follows the tone as natives say it in the word (`surface`), so a 3+3 whose first syllable falls is
「第3声のまま」, not a missing rise.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Optional, Sequence

import engine as E

# A domain is an issue when its part of the syllable's score is under these.
PITCH_OK = 0.80
LENGTH_OK = 0.80
LOUDNESS_OK = 0.70
LOUDNESS_DB = 4.0
TEMPO_OK = 0.80
# How much each domain matters to being understood (tones and the stops' breath change the word; length and loudness
# help) — the ranking only.
IMPORTANCE = {"pitch": 1.0, "breath": 0.9, "length": 0.45, "loudness": 0.3}
# A consonant or vowel heard as another changes the word, as a tone does (SpeakDiagnosis.phoneImportance).
PHONE_IMPORTANCE = 0.95
MAX_ISSUES = 3

# The aspiration line (ConsonantMeasure.aspirationLine / margin), ms.
ASPIRATION_LINE = 45.0
ASPIRATION_MARGIN = 10.0

# 「さらに近づけるなら」: calibrated on natives (diagnosis_eval.py) so a native's own try rarely gets one.
POLISH_RATIO = 0.60        # a 2nd tone's rise / a 4th tone's fall under this share of the natives'
POLISH_LOW = 0.60          # a 3rd tone's low point this many levels above the natives'
POLISH_HIGH = 0.70         # a 1st tone this many levels under the natives'
MIN_MOVE = 0.4             # natives' rise or fall must be at least this for a ratio to mean anything

PITCH_KINDS = {"pitchLow", "pitchHigh", "riseShort", "riseWrongWay", "fallShort", "startLow", "notLowEnough",
               "tailRise", "notLevel", "sandhi33", "followShape"}


@dataclass
class Issue:
    kind: str
    syllable: Optional[int]
    mine: float
    model: float
    cost: float


@dataclass
class Diagnosis:
    issues: list[Issue]
    polish: Optional[Issue]


def mean(v: Sequence[float]) -> float:
    return sum(v) / len(v)


def start_level(levels: Sequence[float]) -> float:
    return (levels[0] + levels[1]) / 2 if len(levels) >= 2 else levels[0]


def aspiration(kind: str, vot_ms: Optional[float]) -> Optional[str]:
    """ConsonantMeasure.judge: right / close / tooShort / tooLong; None when the syllable has no stop or affricate."""
    if kind == "asp":
        if vot_ms is None:
            return "tooShort"
        if vot_ms >= ASPIRATION_LINE:
            return "right"
        return "close" if vot_ms >= ASPIRATION_LINE - ASPIRATION_MARGIN else "tooShort"
    if kind == "unasp":
        if vot_ms is None:
            return "right"
        if vot_ms < ASPIRATION_LINE - ASPIRATION_MARGIN:
            return "right"
        return "close" if vot_ms < ASPIRATION_LINE else "tooLong"
    return None


def pitch_issue(k: int, t: E.NormSyl, r: E.BandSyl, s: E.SylScore, said: int, written: int) -> Issue:
    h_loss, m_loss = E.WEIGHTS[0] * (1 - s.height), E.WEIGHTS[1] * (1 - s.movement)
    part = (E.WEIGHTS[0] * s.height + E.WEIGHTS[1] * s.movement) / (E.WEIGHTS[0] + E.WEIGHTS[1])
    cost = IMPORTANCE["pitch"] * (1 - part)
    d_mean = mean(t.levels) - mean(r.levels)
    movement_first = m_loss >= h_loss

    def issue(kind, mine, model):
        return Issue(kind, k, mine, model, cost)

    if written == 3 and said == 2:                                   # 3+3: the first is said as a 2nd
        if t.slope < min(0.15, 0.4 * r.slope) or min(t.levels) < min(r.levels) - 0.6:
            return issue("sandhi33", t.slope, r.slope)
        return issue("riseShort", t.slope, r.slope)
    if said == 2:
        if r.slope > 0.3 and t.slope < 0.1:
            return issue("riseWrongWay" if t.slope < -0.3 else "riseShort", t.slope, r.slope)
        if movement_first and t.slope < r.slope:
            return issue("riseShort", t.slope, r.slope)
        if movement_first:
            return issue("followShape", t.slope, r.slope)
        return issue("pitchLow" if d_mean < 0 else "pitchHigh", mean(t.levels), mean(r.levels))
    if said == 4:
        if movement_first and t.slope > r.slope:
            return issue("fallShort", -t.slope, -r.slope)
        if movement_first:
            return issue("followShape", t.slope, r.slope)
        if start_level(t.levels) < start_level(r.levels):
            return issue("startLow", start_level(t.levels), start_level(r.levels))
        return issue("pitchLow" if d_mean < 0 else "pitchHigh", mean(t.levels), mean(r.levels))
    if said == 3:
        if d_mean > 0 and (not movement_first or t.slope <= r.slope + 0.5):
            return issue("notLowEnough", min(t.levels), min(r.levels))
        if t.slope > r.slope + 0.5:
            return issue("tailRise", t.slope, r.slope)
        return issue("followShape", t.slope, r.slope)
    if said == 1:
        if not movement_first:
            return issue("pitchLow" if d_mean < 0 else "pitchHigh", mean(t.levels), mean(r.levels))
        return issue("notLevel", t.slope, r.slope)
    return issue("followShape", t.slope, r.slope)                     # a light syllable: its pitch follows the one before


def diagnose(take: Sequence[E.NormSyl], band: E.Band, sc: E.Score, written: Sequence[int], said: Sequence[int],
             kinds: Sequence[str] = (), vots: Sequence[Optional[float]] = (),
             phones: Sequence[Optional[Sequence[dict]]] = ()) -> Diagnosis:
    """`phones`: per syllable the AI ear's verdicts (`PhoneEar.Verdict`: part initial|final, wanted, logP, line, heard),
    or None when the syllable was not judged."""
    many = len(take) > 1
    issues: list[Issue] = []
    tempo_diff = E.word_duration(take) / max(band.word_duration, 0.05)
    import math
    tempo = E.soft(math.log2(max(E.word_duration(take), 0.05) / max(band.word_duration, 0.05)),
                   max(E.TEMPO_TOLERANCE, 1.5 * band.word_duration_log2_sd)) if many else 1.0
    tempo_said = False
    for k, (t, r, s) in enumerate(zip(take, band.syllables, sc.syllables)):
        part = (E.WEIGHTS[0] * s.height + E.WEIGHTS[1] * s.movement) / (E.WEIGHTS[0] + E.WEIGHTS[1])
        if part < PITCH_OK and said[k] != 5:
            issues.append(pitch_issue(k, t, r, s, said[k], written[k]))
        # Length: the whole word's speed once, else this syllable's share (a light one said full is its own kind).
        if many:
            share_fit = E.soft(t.share - r.share, max(E.SHARE_SD_FLOOR, r.share_sd))
            if tempo < TEMPO_OK and not tempo_said and tempo <= share_fit:
                tempo_said = True
                issues.append(Issue("tempoSlow" if tempo_diff > 1 else "tempoFast", None,
                                    E.word_duration(take), band.word_duration, IMPORTANCE["length"] * (1 - tempo)))
            elif share_fit < LENGTH_OK:
                if said[k] == 5 and t.share > r.share:
                    kind = "neutralLong"
                else:
                    kind = "syllableLong" if t.share > r.share else "syllableShort"
                imp = IMPORTANCE["pitch"] * 0.6 if kind == "neutralLong" else IMPORTANCE["length"]
                issues.append(Issue(kind, k, t.share, r.share, imp * (1 - share_fit)))
        elif s.length < LENGTH_OK:
            issues.append(Issue("syllableLong" if t.duration > r.duration else "syllableShort", k,
                                t.duration, r.duration, IMPORTANCE["length"] * (1 - s.length)))
        diff = t.mean_loudness - r.mean_loudness
        if many and s.loudness < LOUDNESS_OK and abs(diff) >= LOUDNESS_DB and said[k] != 5:
            issues.append(Issue("louder" if diff < 0 else "softer", k, t.mean_loudness, r.mean_loudness,
                                IMPORTANCE["loudness"] * (1 - s.loudness)))
        breath_said = False
        if k < len(kinds):
            vot = vots[k] if k < len(vots) else None
            a = aspiration(kinds[k], vot)
            if a in ("tooShort", "tooLong"):
                breath_said = True
                target = 70.0 if kinds[k] == "asp" else 15.0
                issues.append(Issue("breathShort" if a == "tooShort" else "breathLong", k, vot if vot is not None else 0.0,
                                    target, IMPORTANCE["breath"] * 0.65))
        # The AI ear: a part under the natives' line and heard as another (the breath, when it spoke, says it in ms).
        for v in (phones[k] or []) if k < len(phones) else []:
            if v.get("line") is None or v["logP"] >= v["line"] or v["heard"] == v["wanted"]:
                continue
            if v["part"] == "initial" and breath_said:
                continue
            p = math.exp(v["logP"])
            issues.append(Issue("consonantSound" if v["part"] == "initial" else "vowelSound", k, p,
                                math.exp(v["line"]), PHONE_IMPORTANCE * (1 - p)))
    issues.sort(key=lambda i: -i.cost)
    issues = issues[:MAX_ISSUES]
    return Diagnosis(issues, None if issues else polish(take, band, said))


def polish(take: Sequence[E.NormSyl], band: E.Band, said: Sequence[int]) -> Optional[Issue]:
    """The biggest gap left when every syllable is in range, when it is past a line natives rarely cross."""
    best: Optional[Issue] = None
    for k, (t, r) in enumerate(zip(take, band.syllables)):
        cand = None
        if said[k] == 2 and r.slope >= MIN_MOVE:
            ratio = t.slope / r.slope
            if ratio < POLISH_RATIO:
                cand = Issue("riseShort", k, t.slope, r.slope, 1 - ratio)
        elif said[k] == 4 and r.slope <= -MIN_MOVE:
            ratio = t.slope / r.slope
            if ratio < POLISH_RATIO:
                cand = Issue("fallShort", k, -t.slope, -r.slope, 1 - ratio)
        elif said[k] == 3:
            gap = min(t.levels) - min(r.levels)
            if gap > POLISH_LOW:
                cand = Issue("notLowEnough", k, min(t.levels), min(r.levels), gap / 2)
        elif said[k] == 1:
            gap = mean(r.levels) - mean(t.levels)
            if gap > POLISH_HIGH:
                cand = Issue("pitchLow", k, mean(t.levels), mean(r.levels), gap / 2)
        if cand and (best is None or cand.cost > best.cost):
            best = cand
    return best


def polish_measures(take: Sequence[E.NormSyl], band: E.Band, said: Sequence[int]) -> list[tuple[str, float]]:
    """Every syllable's polish measure (for calibrating the lines on natives): (name, value)."""
    out = []
    for t, r, sd in zip(take, band.syllables, said):
        if sd == 2 and r.slope >= MIN_MOVE:
            out.append(("rise_ratio", t.slope / r.slope))
        elif sd == 4 and r.slope <= -MIN_MOVE:
            out.append(("fall_ratio", t.slope / r.slope))
        elif sd == 3:
            out.append(("low_gap", min(t.levels) - min(r.levels)))
        elif sd == 1:
            out.append(("high_gap", mean(r.levels) - mean(t.levels)))
    return out


# The single advice the app gave before (ProsodyScore.advice), for the before/after table.
def old_advice(sc: E.Score, take: Sequence[E.NormSyl], band: E.Band) -> tuple[str, Optional[int]]:
    rows = sc.syllables
    i = min(range(len(rows)), key=lambda j: rows[j].total)
    if rows[i].total >= E.GOOD:
        return ("great", None)
    s = rows[i]
    w = E.WEIGHTS
    losses = [w[0] * (1 - s.height), w[1] * (1 - s.movement), w[2] * (1 - s.length), w[3] * (1 - s.loudness)]
    worst = max(range(4), key=lambda j: losses[j])
    if worst == 0:
        return ("higher" if s.height_diff < 0 else "lower", i)
    if worst == 1:
        if s.ref_slope >= 0.8 and s.slope < s.ref_slope:
            return ("riseMore", i)
        if s.ref_slope <= -0.8 and s.slope > s.ref_slope:
            return ("fallMore", i)
        if abs(s.ref_slope) < 0.6:
            return ("keepLevel", i)
        return ("followMovement", i)
    if worst == 2:
        return ("longer" if take[i].share < band.syllables[i].share else "shorter", i)
    return ("stronger", i)
