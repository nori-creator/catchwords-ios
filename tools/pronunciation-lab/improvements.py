"""Candidate syllable cutters for noisy rooms (experiments.py `Condition(segmenter=...)`, noisy_learner.py).

Each takes the app's tracked pitch (None = no voice) and loudness per 10 ms frame and returns the frames' (start, end)
per syllable, like engine.segment. They only remove voiced stretches that are not the learner's word — the other
people's voices in a café — and hand the rest to the app's own cutter.
"""
from __future__ import annotations

from typing import Optional, Sequence

import engine as E


def _without(pitch: Sequence[Optional[float]], keep: list[range]) -> list[Optional[float]]:
    out: list[Optional[float]] = [None] * len(pitch)
    for r in keep:
        for i in r:
            out[i] = pitch[i]
    return out


def _loudest(db: Sequence[float], r: range) -> float:
    return max(db[i] for i in r)


def trim_quiet(pitch, db, n, margin: float = 15.0):
    """Drop every voiced stretch whose loudest frame is `margin` dB under the loudest frame of the recording."""
    runs = E.runs(pitch)
    if not runs:
        return []
    peak = max(_loudest(db, r) for r in runs)
    keep = [r for r in runs if _loudest(db, r) >= peak - margin]
    return E.segment(_without(pitch, keep), db, n)


def loud_core(pitch, db, n, margin: float = 15.0, max_gap: int = 25):
    """Keep the loudest voiced stretch and the stretches joined to it in a chain — each within `max_gap` frames of the
    last one kept and no more than `margin` dB under the peak; a word's syllables are never far apart, the room's
    voices are wherever."""
    runs = E.runs(pitch)
    if not runs:
        return []
    peak = max(_loudest(db, r) for r in runs)
    core = max(range(len(runs)), key=lambda i: _loudest(db, runs[i]))
    lo = hi = core
    while lo > 0 and runs[lo].start - runs[lo - 1].stop <= max_gap and _loudest(db, runs[lo - 1]) >= peak - margin:
        lo -= 1
    while hi < len(runs) - 1 and runs[hi + 1].start - runs[hi].stop <= max_gap and \
            _loudest(db, runs[hi + 1]) >= peak - margin:
        hi += 1
    return E.segment(_without(pitch, runs[lo:hi + 1]), db, n)


def trim_quiet_10(pitch, db, n):
    return trim_quiet(pitch, db, n, margin=10.0)


def trim_quiet_20(pitch, db, n):
    return trim_quiet(pitch, db, n, margin=20.0)


def loud_core_10(pitch, db, n):
    return loud_core(pitch, db, n, margin=10.0)


def loud_core_20(pitch, db, n):
    return loud_core(pitch, db, n, margin=20.0)


# MARK: - The room's echo after the word

def _trim_tail(segs, db, drop: float):
    """Pull the last syllable's end back to its last frame within `drop` dB of that syllable's loudest frame: after the
    voice stops, a room's echo keeps the same pitch for a while, fading — tracked as voice it makes the word look long."""
    if not segs:
        return segs
    a, b = segs[-1]
    peak = max(db[a:b + 1])
    while b > a + 4 and db[b] < peak - drop:
        b -= 1
    return segs[:-1] + [(a, b)]


def echo_trim_10(pitch, db, n):
    return _trim_tail(E.segment(pitch, db, n), db, 10.0)


def echo_trim_12(pitch, db, n):
    return _trim_tail(E.segment(pitch, db, n), db, 12.0)


def echo_trim_15(pitch, db, n):
    return _trim_tail(E.segment(pitch, db, n), db, 15.0)


def echo_trim_20(pitch, db, n):
    return _trim_tail(E.segment(pitch, db, n), db, 20.0)
