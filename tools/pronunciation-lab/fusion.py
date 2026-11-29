"""The pitch the app measures with (proposed): SwiftF0 decides where there is voice and roughly how high, YIN gives the
exact pitch near it. The rule is local — every frame depends only on its neighbours up to `EDGE` frames away — so a
recording analysed while it comes in and analysed whole give the same frames. The iPhone runs the same rule
(`PitchFusion` in ios/CatchWords/Services/Pronunciation/SwiftF0.swift).

For each 10 ms frame i (`engine.loudness_grid`):
  1. SwiftF0 hears voice (confidence ≥ 0.5): the pitch is YIN's when YIN's is within NEAR semitones of SwiftF0's, or an
     octave off within NEAR (then folded back by the octave); otherwise SwiftF0's. Aperiodicity = 0.6 × (1 − confidence).
  2. SwiftF0 hears no voice, but the frame is at most EDGE frames from a frame of step 1, YIN finds a clear period on
     every frame between (aperiodicity < 0.3), and the pitch moves smoothly (≤ NEAR semitones per frame, starting from
     the step-1 frame's pitch): YIN's pitch and aperiodicity. SwiftF0 hears the softest first and last frames of a voice
     late, YIN does not; an octave slip never moves smoothly, so creaky voice is not let back in.
  3. Otherwise no voice (aperiodicity = 0.6 × (1 − confidence)).
"""
from __future__ import annotations

import math
from typing import Optional, Sequence

import numpy as np

import engine as E

NEAR = 1.0
EDGE = 3
CLEAR = 0.3


def st(hz: float) -> float:
    return 12 * math.log2(hz / 100)


def on_grid(samples: np.ndarray, ts: np.ndarray, hz: np.ndarray, conf: np.ndarray) -> list[tuple[float, float, Optional[float], float]]:
    """(time, dB, SwiftF0 Hz or None, confidence) on the 10 ms grid: the confidence linearly between SwiftF0's 16 ms
    frames, the Hz of the nearest frame (the earlier one on a tie)."""
    out = []
    for time, db in E.loudness_grid(samples):
        c = float(np.interp(time, ts, conf))
        k0 = min(max(int(math.floor(time / 0.016)), 0), len(ts) - 1)
        k1 = min(k0 + 1, len(ts) - 1)
        k = k1 if abs(ts[k1] - time) < abs(ts[k0] - time) else k0
        out.append((time, db, float(hz[k]) if (c >= 0.5 and hz[k] > 0) else None, c))
    return out


def fuse(grid: Sequence[tuple[float, float, Optional[float], float]], yin: Sequence[E.Frame]) -> list[E.Frame]:
    n = min(len(grid), len(yin))
    core: list[Optional[float]] = []
    for i in range(n):
        _, _, s_hz, _ = grid[i]
        y = yin[i]
        f0 = s_hz
        if s_hz is not None and y.f0 is not None:
            d = st(y.f0) - st(s_hz)
            for octave in (0.0, 12.0, -12.0):
                if abs(d - octave) <= NEAR:
                    f0 = y.f0 * 2 ** (-octave / 12)
                    break
        core.append(f0)
    out = []
    for i in range(n):
        time, db, s_hz, c = grid[i]
        if core[i] is not None:
            out.append(E.Frame(time, core[i], 0.6 * (1 - c), db))
            continue
        if _reaches_voice(i, core, yin, n):
            out.append(E.Frame(time, yin[i].f0, yin[i].aperiodicity, db))
        else:
            out.append(E.Frame(time, None, 0.6 * (1 - c), db))
    return out


def _clear(y: E.Frame) -> bool:
    return y.f0 is not None and y.aperiodicity < CLEAR


def _reaches_voice(i: int, core: Sequence[Optional[float]], yin: Sequence[E.Frame], n: int) -> bool:
    if not _clear(yin[i]):
        return False
    for step in (-1, 1):
        # walk from i towards a step-1 frame at most EDGE frames away; every frame on the way (i included) is clear
        # YIN and each neighbour pair moves smoothly
        prev = yin[i].f0
        for d in range(1, EDGE + 1):
            j = i + step * d
            if not (0 <= j < n):
                break
            if core[j] is not None:
                if abs(st(prev) - st(core[j])) <= NEAR:
                    return True
                break
            if not _clear(yin[j]) or abs(st(prev) - st(yin[j].f0)) > NEAR:
                break
            prev = yin[j].f0
    return False


def frames(samples: np.ndarray, detector) -> list[E.Frame]:
    """`detector(samples) -> (timestamps, hz, confidence)` (the swift_f0 package, or `swiftf0_ref`)."""
    ts, hz, conf = detector(samples)
    return fuse(on_grid(samples, ts, hz, conf), E.yin_frames(samples))
