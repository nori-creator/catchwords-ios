"""The accuracy table of 段0, on synthetic natives, under several conditions — and with candidate changes.

A "panel" is what the owner's lab will hold: three Taiwanese speakers (random voices, men and women), each reading
the lab's 27 words once the right way and once with the first changed tone the app asks for (`WrongTonePlan`), after a
「あー」 glide. The table is the app's own (`LabEvaluation`, the honest 「ほかのネイティブ」 column): a right reading
counts when the whole word scores ≥ 85 against the other two speakers; a changed one when a changed syllable falls
under 85. Pass lines: right ≥ 95 %, changed ≥ 90 %.

    python -I tools/pronunciation-lab/experiments.py              # every condition, 8 panels each
    python -I tools/pronunciation-lab/experiments.py baseline 3   # one condition, 3 panels
"""
from __future__ import annotations

import json
import math
import sys
import time
from concurrent.futures import ProcessPoolExecutor
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Optional

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import engine as E  # noqa: E402
import synth as S  # noqa: E402

CALIBRATION = [("m", "a", 1), ("m", "a", 2), ("m", "a", 3), ("m", "a", 4),
               ("b", "a", 1), ("b", "a", 2), ("b", "a", 3), ("b", "a", 4)]   # 媽麻馬罵 八拔把爸


@dataclass
class Condition:
    name: str
    room: str = "quiet"
    snr_db: float = 45.0
    glide_spread: str = "moderate"
    pitch: str = "yin"                 # "yin" (the app) | "swiftf0"
    normalize: str = "glide"           # "glide" (the app) | "speech" (the speaker's own 媽麻馬罵八拔把爸)
    segmenter: str = "app"             # "app" | candidates in improvements.py
    wobble: float = 0.15
    creak: str = "random"              # "random" (4 in 10 speakers, clear) | "mild" (4 in 10, weak) | "none"


# MARK: - Pitch sources

_swift = None


def swiftf0_frames(x: np.ndarray) -> list[E.Frame]:
    """SwiftF0's pitch and confidence on the app's 10 ms grid (its loudness and times kept): a frame is voiced when the
    confidence is ≥ 0.5 (SwiftF0's own line), and its 「aperiodicity」 is 0.6 × (1 − confidence), so the app's
    aperiodicity limit of 0.3 falls at the same line."""
    global _swift
    if _swift is None:
        from swift_f0 import SwiftF0
        _swift = SwiftF0(threads=1, spin=False)
    r = _swift.detect(np.asarray(x, np.float32), E.SR, fmin=E.MIN_F0, fmax=E.MAX_F0)
    return on_grid(x, np.asarray(r.timestamps), np.asarray(r.pitch_hz), np.asarray(r.confidence))


def swiftf0_detect(x: np.ndarray):
    global _swift
    if _swift is None:
        from swift_f0 import SwiftF0
        _swift = SwiftF0(threads=1, spin=False)
    r = _swift.detect(np.asarray(x, np.float32), E.SR, fmin=E.MIN_F0, fmax=E.MAX_F0)
    return np.asarray(r.timestamps), np.asarray(r.pitch_hz), np.asarray(r.confidence)


def on_grid(x: np.ndarray, ts: np.ndarray, hz: np.ndarray, conf: np.ndarray) -> list[E.Frame]:
    """SwiftF0's 16 ms frames put on the app's 10 ms grid (the iPhone does the same: `SwiftF0Tracker.onGrid`)."""
    out = []
    for time, db in E.loudness_grid(x):
        c = float(np.interp(time, ts, conf))
        k = int(np.argmin(np.abs(ts - time)))
        f0 = float(hz[k]) if c >= 0.5 and hz[k] > 0 else None
        out.append(E.Frame(time, f0, 0.6 * (1 - c), db))
    return out


def guided_frames(x: np.ndarray, near: float = 1.0, extend: int = 0) -> list[E.Frame]:
    """SwiftF0 decides where there is voice and roughly how high; YIN gives the exact pitch when its answer is within
    `near` semitones of SwiftF0's (or exactly an octave off — then folded back), else SwiftF0's pitch stays. YIN follows
    fast movements (40 ms window); SwiftF0 does not fall for creaky voice or noise."""
    yin, sw = E.yin_frames(x), swiftf0_frames(x)
    out = []
    for a, b in zip(yin, sw):
        f0 = b.f0
        if b.f0 is not None and a.f0 is not None:
            d = 12 * math.log2(a.f0 / b.f0)
            for octave in (0.0, 12.0, -12.0):
                if abs(d - octave) <= near:
                    f0 = a.f0 * 2 ** (-octave / 12)
                    break
        out.append(E.Frame(b.time, f0, b.aperiodicity, b.db))
    if extend:
        _extend_edges(out, yin, extend, near)
    return out


def _extend_edges(out: list[E.Frame], yin: list[E.Frame], limit: int, near: float) -> None:
    """Where SwiftF0 hears the voice start late or stop early (the softest first and last few frames), YIN's pitch is kept
    if YIN finds a clear period (the app's aperiodicity limit, 0.3) that continues smoothly (within `near` semitones)
    from the voiced frame next to it — at most `limit` frames at each edge. An octave jump never continues smoothly, so
    creaky voice stays SwiftF0's."""
    def try_extend(order):
        for i in order:
            if out[i].f0 is not None:
                continue
            for j in (i - 1, i + 1):
                if not (0 <= j < len(out)) or out[j].f0 is None:
                    continue
                a = yin[i]
                if a.f0 is None or a.aperiodicity >= 0.3 or abs(12 * math.log2(a.f0 / out[j].f0)) > near:
                    continue
                # how far from SwiftF0's own voice this frame is
                k, steps = j, 1
                while 0 <= k < len(out) and getattr(out[k], "_ext", 0):
                    steps = out[k]._ext + 1
                    k += (j - i)
                if steps > limit:
                    continue
                out[i] = E.Frame(out[i].time, a.f0, a.aperiodicity, out[i].db)
                out[i]._ext = steps
                break
    try_extend(range(len(out)))
    try_extend(range(len(out) - 1, -1, -1))


def frames_for(x: np.ndarray, cond: Condition) -> list[E.Frame]:
    if cond.pitch == "swiftf0":
        return swiftf0_frames(x)
    if cond.pitch == "guided":
        return guided_frames(x)
    if cond.pitch == "guided_edges":
        return guided_frames(x, extend=3)
    if cond.pitch == "fused":
        import fusion
        return fusion.frames(x, swiftf0_detect)
    if cond.pitch.startswith("yin_octave"):
        return E.yin_frames(x, octave_margin=float(cond.pitch.split(":")[1]))
    return E.yin_frames(x)


def segmenter_for(cond: Condition) -> Callable:
    if cond.segmenter == "app":
        return E.segment
    import improvements
    return getattr(improvements, cond.segmenter)


# MARK: - One panel

def speaker_range(spk: S.Speaker, rng: np.random.Generator, cond: Condition) -> Optional[E.SpeakerRange]:
    if cond.normalize == "glide":
        g = S.glide(spk, rng)
        voiced = [p for p in E.track(frames_for(g, cond)) if p is not None]
        return E.SpeakerRange.from_glide(voiced)
    if cond.normalize == "speech":
        x, _ = S.synthesize(spk, CALIBRATION, [t for _, _, t in CALIBRATION], rng, wobble=cond.wobble,
                            room=cond.room, snr_db=cond.snr_db)
        voiced = sorted(p for p in E.track(frames_for(x, cond)) if p is not None)
        if len(voiced) < 40:
            return None
        lo, hi = E.percentile(voiced, 0.05), E.percentile(voiced, 0.95)
        return E.SpeakerRange(lo, hi) if hi - lo >= E.MINIMUM_SPAN else E.SpeakerRange((lo + hi) / 2 - 3, (lo + hi) / 2 + 3)
    raise ValueError(cond.normalize)


def boundary_errors(take: E.ProsodyTake, truth: S.Truth) -> list[float]:
    """Seconds between the app's cut and the true one, for each boundary inside the word (0 when the cut falls in the
    voiceless consonant between the two syllables, where any cut is right)."""
    out = []
    for k in range(len(take.syllables) - 1):
        cut = (take.syllables[k].end + take.syllables[k + 1].start) / 2
        gap = truth.gaps[k + 1]
        if gap is not None and gap[0] - 0.03 <= cut <= gap[1] + 0.03:
            out.append(0.0)
        else:
            out.append(abs(cut - truth.syllable_spans[k + 1][0]))
    return out


def run_panel(args) -> dict:
    cond, seed = args
    rng = np.random.default_rng(seed)
    females = [True, False, bool(rng.random() < 0.5)]          # a woman, a man, and either
    speakers = [S.random_speaker(rng, "ABC"[i], females[i], cond.glide_spread) for i in range(3)]
    for spk in speakers:
        if cond.creak == "none":
            spk.creaky = False
        elif cond.creak == "mild":
            spk.creak_depth = 0.35
    segmenter = segmenter_for(cond)
    takes: list[E.LabTake] = []
    failed = {"right": 0, "changed": 0}
    bounds: list[float] = []
    gross = []
    for spk in speakers:
        rng_range = speaker_range(spk, rng, cond)
        if rng_range is None:
            failed["range"] = failed.get("range", 0) + 1
            continue
        for word, syls in S.WORDS:
            right = [t for _, _, t in syls]
            variants = E.wrong_variants(right)
            for said in [right] + ([variants[0]] if variants else []):
                x, truth = S.synthesize(spk, syls, said, rng, wobble=cond.wobble, room=cond.room, snr_db=cond.snr_db)
                fr = frames_for(x, cond)
                take = E.analyze_frames(fr, len(syls), segmenter=segmenter)
                kind = "right" if said == right else "changed"
                if take is None:
                    failed[kind] += 1
                    continue
                if kind == "right":
                    bounds += boundary_errors(take, truth)
                    for f in fr:
                        i = int(f.time * S.SR)
                        if i < len(truth.f0) and f.f0 and truth.f0[i] > 0:
                            gross.append(abs(12 * math.log2(f.f0 / truth.f0[i])) > 1.0)
                takes.append(E.LabTake(spk.code, word, right, said, rng_range, take))
    summary, results = E.evaluate_other_speakers(takes)
    per_word = {}
    for take, v in results:
        if v is None:
            continue
        d = per_word.setdefault(take.headword, [0, 0, 0, 0])
        if take.is_correct:
            d[0] += 1
            d[1] += v.in_range
        else:
            d[2] += 1
            d[3] += v.detected
    return dict(summary=summary.__dict__, failed=failed, bounds=bounds, gross=float(np.mean(gross)) if gross else None,
                per_word=per_word)


CONDITIONS = {
    "baseline": Condition("baseline"),
    "glide_none": Condition("glide_none", glide_spread="none"),
    "glide_large": Condition("glide_large", glide_spread="large"),
    "speech_norm": Condition("speech_norm", normalize="speech"),
    "fan_yin": Condition("fan_yin", room="fan", snr_db=25),
    "fan_swiftf0": Condition("fan_swiftf0", room="fan", snr_db=25, pitch="swiftf0"),
    "cafe_yin": Condition("cafe_yin", room="cafe", snr_db=12),
    "cafe_swiftf0": Condition("cafe_swiftf0", room="cafe", snr_db=12, pitch="swiftf0"),
    "quiet_swiftf0": Condition("quiet_swiftf0", pitch="swiftf0"),
    "yin_octave_0.1": Condition("yin_octave_0.1", pitch="yin_octave:0.1"),
    "yin_octave_0.2": Condition("yin_octave_0.2", pitch="yin_octave:0.2"),
    "yin_octave_0.3": Condition("yin_octave_0.3", pitch="yin_octave:0.3"),
    "nocreak_yin_octave_0.2": Condition("nocreak_yin_octave_0.2", creak="none", pitch="yin_octave:0.2"),
    "cafe_yin_octave_0.2": Condition("cafe_yin_octave_0.2", room="cafe", snr_db=12, pitch="yin_octave:0.2"),
    "guided": Condition("guided", pitch="guided"),
    "nocreak_guided": Condition("nocreak_guided", creak="none", pitch="guided"),
    "fan_guided": Condition("fan_guided", room="fan", snr_db=25, pitch="guided"),
    "cafe_guided": Condition("cafe_guided", room="cafe", snr_db=12, pitch="guided"),
    "guided_edges": Condition("guided_edges", pitch="guided_edges"),
    "nocreak_guided_edges": Condition("nocreak_guided_edges", creak="none", pitch="guided_edges"),
    "fan_guided_edges": Condition("fan_guided_edges", room="fan", snr_db=25, pitch="guided_edges"),
    "cafe_guided_edges": Condition("cafe_guided_edges", room="cafe", snr_db=12, pitch="guided_edges"),
    "fused": Condition("fused", pitch="fused"),
    "nocreak_fused": Condition("nocreak_fused", creak="none", pitch="fused"),
    "fan_fused": Condition("fan_fused", room="fan", snr_db=25, pitch="fused"),
    "cafe_fused": Condition("cafe_fused", room="cafe", snr_db=12, pitch="fused"),
    "nocreak_yin": Condition("nocreak_yin", creak="none"),
    "nocreak_swiftf0": Condition("nocreak_swiftf0", creak="none", pitch="swiftf0"),
    "mildcreak_yin": Condition("mildcreak_yin", creak="mild"),
    "mildcreak_swiftf0": Condition("mildcreak_swiftf0", creak="mild", pitch="swiftf0"),
}


def run(cond: Condition, panels: int, workers: int = 4) -> dict:
    t0 = time.time()
    with ProcessPoolExecutor(workers) as ex:
        out = list(ex.map(run_panel, [(cond, 1000 + i) for i in range(panels)]))
    agg = E.Summary()
    for o in out:
        for k, v in o["summary"].items():
            setattr(agg, k, getattr(agg, k) + v)
    per_panel_right = [o["summary"]["correct_in_range"] / max(1, o["summary"]["correct"]) for o in out]
    per_panel_det = [o["summary"]["wrong_detected"] / max(1, o["summary"]["wrong"]) for o in out]
    bounds = np.array([b for o in out for b in o["bounds"]])
    failed = {}
    for o in out:
        for k, v in o["failed"].items():
            failed[k] = failed.get(k, 0) + v
    words = {}
    for o in out:
        for w, d in o["per_word"].items():
            acc = words.setdefault(w, [0, 0, 0, 0])
            for i in range(4):
                acc[i] += d[i]
    return dict(
        condition=cond.name, panels=panels, seconds=round(time.time() - t0, 1),
        right=agg.correct, right_in_range=agg.correct_in_range,
        right_rate=round(agg.correct_rate or 0, 3), right_rate_panels=[round(v, 3) for v in per_panel_right],
        changed=agg.wrong, detected=agg.wrong_detected, located=agg.wrong_located,
        detect_rate=round(agg.detect_rate or 0, 3), detect_rate_panels=[round(v, 3) for v in per_panel_det],
        unjudged=agg.unjudged, failed=failed,
        boundary_ms_median=round(float(np.median(bounds)) * 1000, 1) if bounds.size else None,
        boundary_over_50ms=round(float(np.mean(bounds > 0.05)), 3) if bounds.size else None,
        pitch_gross_error=round(float(np.mean([o["gross"] for o in out if o["gross"] is not None])), 4),
        per_word={w: dict(right=f"{d[1]}/{d[0]}", changed=f"{d[3]}/{d[2]}") for w, d in words.items()},
    )


def main() -> None:
    names = [sys.argv[1]] if len(sys.argv) > 1 else list(CONDITIONS)
    panels = int(sys.argv[2]) if len(sys.argv) > 2 else 8
    results = []
    for name in names:
        r = run(CONDITIONS[name], panels)
        results.append(r)
        print(json.dumps({k: v for k, v in r.items() if k != "per_word"}, ensure_ascii=False), flush=True)
    out = Path(__file__).resolve().parent / "results" / f"{'_'.join(names) if len(names) < 3 else 'all'}.json"
    out.parent.mkdir(exist_ok=True)
    out.write_text(json.dumps(results, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
