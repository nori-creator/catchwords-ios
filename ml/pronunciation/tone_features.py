"""Per-syllable features for a tone classifier — the same measurements the app makes (prosody_ref.py is the Python
twin of ProsodyAnalyzer.swift), put on the speaker's own 1–5 scale (話者正規化) so a low and a high voice give the same
numbers.

One row per syllable:
  10 pitch levels (5 %, 15 %, … 95 % of its voiced part), slope (last two − first two levels), mean level,
  its share of the word's length, log2 duration, mean loudness (dB below the word's loudest), and the neighbours'
  edge levels (previous syllable's last, next syllable's first; 3 when there is none) — 17 numbers.
"""
import math

import numpy as np

FEATURES = 17
MIN_SPAN = 6.0  # semitones, as SpeakerRange.minimumSpan


def speaker_range(pitches):
    """5th and 95th percentile of every voiced pitch (semitones) — the range when no glide was recorded."""
    v = np.array([p for p in pitches if p is not None], float)
    if v.size == 0:
        return None
    return float(np.percentile(v, 5)), float(np.percentile(v, 95))


def level(st, low, high):
    return 1 + 4 * (st - low) / max(high - low, MIN_SPAN)


def syllable_rows(take, low, high):
    """take: list of dicts from prosody_ref.analyze (pitch, db, dur, mean_db). Returns an (n, 17) array, or None when
    a syllable had no voice."""
    if not take or any(s["pitch"] is None for s in take):
        return None
    levels = [[level(p, low, high) for p in s["pitch"]] for s in take]
    total = sum(s["dur"] for s in take) or 1e-6
    rows = []
    for i, s in enumerate(take):
        lv = levels[i]
        slope = (lv[-2] + lv[-1]) / 2 - (lv[0] + lv[1]) / 2
        prev_edge = levels[i - 1][-1] if i > 0 else 3.0
        next_edge = levels[i + 1][0] if i + 1 < len(take) else 3.0
        rows.append(lv + [slope, float(np.mean(lv)), s["dur"] / total, math.log2(max(s["dur"], 0.02)),
                          s["mean_db"], prev_edge, next_edge])
    return np.array(rows, float)
