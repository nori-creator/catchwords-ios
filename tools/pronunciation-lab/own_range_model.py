"""The model in the learner's own pitch range (the redesign's own-voice option A, 2026-12-08): does moving a model
recording into another speaker's range with the app's TD-PSOLA keep its tones as the judge hears them, and how close does
the pitch land on where it was sent?

Each 全字庫 syllable (數位發展部，CNS11643中文標準交換碼全字庫網站) of one voice is moved into the other voice's range — the
woman's into the man's, the man's into the woman's — level for level (a pitch at level 4 of the woman's range goes to
level 4 of the man's). The moved recording is measured again as the app measures, on the range it was moved into, and
judged by the app's tone judge (`ToneJudge.json`). Compared with the original recording on its own range: the judge's
top tone and the share over the review's line (0.05). Also how far the measured pitch lands from the target
(semitones, median over voiced frames).

TD-PSOLA keeps the voice's own timbre (the formants), so a woman's voice moved an octave down still sounds like a woman
speaking low — whether that helps a learner is for the ear, not this table. A few moved clips are written as WAV for
listening (`--wav <dir>`).

    python -I own_range_model.py <Voice.zip> [per voice] [--wav <dir>]
"""
from __future__ import annotations

import json
import sys
import wave
from collections import Counter, defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import engine as E  # noqa: E402
import improvement as I  # noqa: E402
import cv_tone_judge as T  # noqa: E402
from citation_eval import AppJudge, padded, tone_of, voices  # noqa: E402

SR = 16_000
UNVOICED_STEP = 80
LINE = 0.05


def shifted(x: np.ndarray, src: E.SpeakerRange, dst: E.SpeakerRange) -> np.ndarray:
    """TD-PSOLA as `GoldenVoice.remake` with no change of length: each voiced moment's pitch moved from its level on
    `src` to the same level on `dst` (smoothed over ±4 frames, the frame's own wobble kept up to ±0.6 st)."""
    fr = I.frames(x)
    pitch = np.array([np.nan if p is None else p for p in E.track(fr)])
    first = fr[0].time
    step = fr[1].time - fr[0].time if len(fr) > 1 else 0.01
    n = len(x)

    def frame(sample):
        return int(round((sample / SR - first) / step))

    def own(sample):
        i = frame(sample)
        return pitch[i] if 0 <= i < len(pitch) and not np.isnan(pitch[i]) else None

    def target(sample):
        i = frame(sample)
        o = own(sample)
        if o is None:
            return None
        near = pitch[max(0, i - 4):i + 5]
        near = near[~np.isnan(near)]
        tr = float(near.mean()) if len(near) else o
        moved = dst.semitones_at(src.level(tr))
        return moved + float(np.clip(o - tr, -0.6, 0.6))

    marks = []
    s = 0
    while s < n:
        st = own(s)
        if st is None:
            marks.append((s, UNVOICED_STEP, False))
            s += UNVOICED_STEP
            continue
        period = max(20, int(SR / E.hertz(st)))
        lo, hi = max(0, s - period // 3), min(n, s + period // 3 + 1)
        if hi > lo:
            s = lo + int(np.argmax(np.abs(x[lo:hi])))
        marks.append((s, period, True))
        s += period
    at = np.array([m[0] for m in marks], float)
    y = np.zeros(n + 2048)
    w = np.zeros(n + 2048)
    t = 0.0
    while t < n:
        j = int(np.argmin(np.abs(at - t)))
        m_at, period, voiced = marks[j]
        new_period = float(UNVOICED_STEP)
        if voiced:
            original = SR / period
            hz = original
            tg = target(int(t))
            if tg is not None:
                hz = E.hertz(tg)
            hz = min(max(hz, original / 2), original * 2)
            new_period = SR / hz
        half = period
        origin = int(round(t)) - half
        src_i = np.arange(m_at - half, m_at + half)
        dst_i = origin + np.arange(2 * half)
        ok = (src_i >= 0) & (src_i < n) & (dst_i >= 0) & (dst_i < len(y))
        win = 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(2 * half) / (2 * half))
        np.add.at(y, dst_i[ok], x[src_i[ok]] * win[ok])
        np.add.at(w, dst_i[ok], win[ok])
        t += max(new_period, 20)
    return (y[:n] / np.maximum(w[:n], 0.3)).astype(np.float32)


def landing(x_moved: np.ndarray, x: np.ndarray, src: E.SpeakerRange, dst: E.SpeakerRange) -> float | None:
    """Median |measured − target| over the frames voiced in both (semitones)."""
    a = E.track(I.frames(x))
    b = E.track(I.frames(x_moved))
    gaps = [abs(q - dst.semitones_at(src.level(p))) for p, q in zip(a, b) if p is not None and q is not None]
    return float(np.median(gaps)) if gaps else None


def write_wav(path: Path, x: np.ndarray):
    with wave.open(str(path), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(SR)
        f.writeframes((np.clip(x, -1, 1) * 32767).astype(np.int16).tobytes())


def main():
    zip_path = Path(sys.argv[1])
    args = [a for a in sys.argv[2:] if not a.startswith("--")]
    per_voice = int(args[0]) if args and args[0].isdigit() else 300
    wav_dir = Path(sys.argv[sys.argv.index("--wav") + 1]) if "--wav" in sys.argv else None
    judge = AppJudge(HERE.parents[1] / "ios" / "CatchWords" / "Resources" / "Pronunciation" / "ToneJudge.json")
    rng = np.random.default_rng(5)
    data = voices(zip_path)
    ranges = {}
    for voice, items in data.items():
        pitches = []
        for _, x in items:
            pitches += [p for p in E.track(I.frames(padded(x))) if p is not None]
        p = sorted(pitches)
        ranges[voice] = E.SpeakerRange.from_speech(E.percentile(p, 0.05), E.percentile(p, 0.95))
        print(f"voice {voice}: {E.hertz(ranges[voice].low):.0f}–{E.hertz(ranges[voice].high):.0f} Hz", flush=True)
    table = {}
    for voice, items in data.items():
        other = "M" if voice == "F" else "F"
        src, dst = ranges[voice], ranges[other]
        pick = [items[i] for i in rng.choice(len(items), size=min(per_voice, len(items)), replace=False)]
        count = Counter()
        tops = defaultdict(Counter)
        gaps = []
        written = 0
        for stem, x in pick:
            tone = tone_of(stem)
            if tone == 5:
                continue
            xp = padded(x)
            take0 = E.analyze_frames(I.frames(xp), 1)
            moved = shifted(xp, src, dst)
            take1 = E.analyze_frames(I.frames(moved), 1)
            if take0 is None or take1 is None:
                count["unmeasured"] += 1
                continue
            c0 = judge.chances(T.features(E.normalize(take0, src), [tone], 0))
            c1 = judge.chances(T.features(E.normalize(take1, dst), [tone], 0))
            count["n"] += 1
            count["top0"] += max(c0, key=c0.get) == tone
            count["top1"] += max(c1, key=c1.get) == tone
            count["pass0"] += c0[tone] >= LINE
            count["pass1"] += c1[tone] >= LINE
            count["same_top"] += max(c0, key=c0.get) == max(c1, key=c1.get)
            tops[tone][max(c1, key=c1.get)] += 1
            g = landing(moved, xp, src, dst)
            if g is not None:
                gaps.append(g)
            if wav_dir is not None and written < 4 and tone in (2, 3, 4) and c1[tone] >= 0.5:
                wav_dir.mkdir(parents=True, exist_ok=True)
                write_wav(wav_dir / f"{voice}_{stem}_original.wav", xp)
                write_wav(wav_dir / f"{voice}_{stem}_in_{other}_range.wav", moved)
                written += 1
        n = max(count["n"], 1)
        table[f"{voice}_to_{other}"] = dict(
            n=count["n"], unmeasured=count["unmeasured"],
            top_original=round(count["top0"] / n, 3), top_moved=round(count["top1"] / n, 3),
            pass_original=round(count["pass0"] / n, 3), pass_moved=round(count["pass1"] / n, 3),
            same_top=round(count["same_top"] / n, 3),
            landing_median_st=round(float(np.median(gaps)), 2) if gaps else None,
            landing_p90_st=round(float(np.percentile(gaps, 90)), 2) if gaps else None,
            shift_st=round((dst.low + dst.high) / 2 - (src.low + src.high) / 2, 1))
        print(voice, "→", other, table[f"{voice}_to_{other}"], flush=True)
    (HERE / "own_range_model.json").write_text(json.dumps(table, indent=1) + "\n")


if __name__ == "__main__":
    main()
