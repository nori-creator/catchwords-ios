"""Stage 6 (子音・母音) measures, on the phone's own data (a recording and the app's syllable cut), nothing sent out.

1. Aspiration (有気・無気): the voice-onset time of a stop or affricate — from the burst to the first voicing. Mandarin
   unaspirated stops are short-lag (≈ 0–30 ms), aspirated long-lag (> 40 ms; Taiwan Mandarin's fall between slightly
   aspirated and aspirated, ≈ 50–90 ms — Lee 2015, NCCU; Cho & Ladefoged's categories). Japanese speakers aspirate a
   word-initial voiceless stop but hardly a medial one (藤本 2023) — 地圖 dì-tú, 考試 kǎo-shì: the medial t/sh is where
   to look.
2. Place of a fricative (zh ch sh vs z c s vs j q x): the centre of gravity of the frication noise. A retroflex is lower
   (≈ 4–5 kHz) than a dental/alveolar; Taiwan speakers range from a clear contrast to a full merger (Lee-Kim & Chou 2022),
   so this is taught in a 「標準」 mode and forgiven in conversation. NOTE: the app keeps audio at 16 kHz, so nothing above
   8 kHz is seen; an /s/ peaks around 6–8 kHz and above — measure fricatives on the microphone's own rate (44.1/48 kHz).
3. Vowels (ü vs i vs u; e): formants F1–F3 by linear prediction on the middle of the syllable. ü differs from i by
   rounding: F2 and above all F3 drop.

These are the measuring steps only. What counts as right is decided on the lab's recordings (natives reading right and
with changed consonants/vowels), the same way the tone judge was.
"""
from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Optional, Sequence

import numpy as np
from scipy import signal  # only for the formant pre-emphasis

SR = 16_000

# Zhuyin initials → (pinyin, kind): stop/affricate aspirated or not, fricative, sonorant.
INITIALS = {
    "ㄅ": ("b", "unasp"), "ㄆ": ("p", "asp"), "ㄉ": ("d", "unasp"), "ㄊ": ("t", "asp"), "ㄍ": ("g", "unasp"),
    "ㄎ": ("k", "asp"), "ㄐ": ("j", "unasp"), "ㄑ": ("q", "asp"), "ㄓ": ("zh", "unasp"), "ㄔ": ("ch", "asp"),
    "ㄗ": ("z", "unasp"), "ㄘ": ("c", "asp"), "ㄈ": ("f", "fric"), "ㄙ": ("s", "fric"), "ㄕ": ("sh", "fric"),
    "ㄒ": ("x", "fric"), "ㄏ": ("h", "fric"), "ㄇ": ("m", "son"), "ㄋ": ("n", "son"), "ㄌ": ("l", "son"),
    "ㄖ": ("r", "son"),
}
SIBILANT_PLACE = {"zh": "retroflex", "ch": "retroflex", "sh": "retroflex", "z": "dental", "c": "dental", "s": "dental",
                  "j": "palatal", "q": "palatal", "x": "palatal"}


VOICING_AFTER_WINDOW = True   # refine_voicing never looks before the previous syllable's end
ENV_HOP = 32        # 2 ms
ENV_WIN = 80        # 5 ms
ENV_FFT = 128


def _envelope_db(x: np.ndarray, band: tuple[float, float], hop: int = ENV_HOP, win: int = ENV_WIN) -> np.ndarray:
    """Energy in a band, dB, every 2 ms over 5 ms: a Hann window, a 128-point FFT, the bins inside the band summed
    (the phone does the same with Accelerate)."""
    n = max(0, (len(x) - win) // hop + 1)
    if n == 0:
        return np.zeros(0)
    window = np.hanning(win + 2)[1:-1]
    f = np.fft.rfftfreq(ENV_FFT, 1 / SR)
    keep = (f >= band[0]) & (f <= band[1])
    frames = np.stack([x[i * hop:i * hop + win] * window for i in range(n)])
    power = np.abs(np.fft.rfft(frames, ENV_FFT, axis=1)) ** 2
    return 10 * np.log10(power[:, keep].sum(axis=1) / ENV_FFT + 1e-12)


@dataclass
class Onset:
    burst: Optional[float]          # s, where the noise of the consonant begins
    voicing: float                  # s, where the syllable's voice begins
    vot_ms: Optional[float]         # burst → voicing
    centroid_hz: Optional[float]    # centre of gravity of the noise
    noise_ms: Optional[float]


def onset(x: np.ndarray, window_start: float, voice_start: float) -> Onset:
    """The consonant before a syllable's voice: `window_start` is where the previous syllable's voice ended (or the
    recording's start), `voice_start` where this syllable's voice begins (the app's cut, refined here to 2 ms)."""
    voice_start = refine_voicing(x, voice_start, earliest=window_start if VOICING_AFTER_WINDOW else 0.0)
    a, b = int(max(0.0, window_start) * SR), int(voice_start * SR)
    if b - a < int(0.008 * SR):
        return Onset(None, voice_start, None, None, None)
    seg = x[a:b]
    hf = _envelope_db(np.concatenate([seg, np.zeros(80)]), (1500, 7900))
    if hf.size == 0:
        return Onset(None, voice_start, None, None, None)
    floor = float(np.percentile(hf, 10))
    peak = float(hf.max())
    if peak - floor < 10:                      # no noise worth the name: a sonorant or a glide
        return Onset(None, voice_start, None, None, None)
    above = np.nonzero(hf > floor + 0.5 * (peak - floor))[0]
    burst = (a + above[0] * 32) / SR
    noise = x[int(burst * SR):b]
    return Onset(burst, voice_start, (voice_start - burst) * 1000, centroid(noise), len(noise) / SR * 1000)


def refine_voicing(x: np.ndarray, coarse: float, search: float = 0.03, earliest: float = 0.0) -> float:
    """Where periodic voicing really starts near the app's 10 ms cut: the first 2 ms step from `coarse − search` on
    (not before `earliest`, where the previous syllable's voice ended) where the low band (< 500 Hz) is within 15 dB
    of the syllable's and the signal repeats itself (normalised autocorrelation ≥ 0.5 at a pitch lag). Without
    `earliest`, a medial syllable's search could start inside the previous vowel's last periods and take them for
    this syllable's voice."""
    lo = _envelope_db(x, (60, 500))
    start = max(0, int((coarse - search) / 0.002), int(np.ceil(earliest / 0.002 - 1e-9)))
    end = min(len(lo), int((coarse + search) / 0.002))
    if end <= start:
        return coarse
    target = float(np.max(lo[start:min(len(lo), end + 25)]))
    for i in range(start, end):
        if lo[i] < target - 15:
            continue
        s = i * 32
        w = x[s:s + 400]
        if len(w) < 400:
            break
        w = w - w.mean()
        ac = np.correlate(w, w, "full")[len(w) - 1:]
        if ac[0] <= 0:
            continue
        ac = ac / ac[0]
        if ac[int(SR / 400):int(SR / 65)].max() >= 0.5:
            return i * 0.002
    return coarse


def centroid(noise: np.ndarray, lo: float = 1000.0) -> Optional[float]:
    """Centre of gravity of the middle 60 % of a noise, above `lo` Hz."""
    n = len(noise)
    if n < 160:
        return None
    mid = noise[int(0.2 * n):int(0.8 * n)]
    spec = np.abs(np.fft.rfft(mid * np.hanning(len(mid)), 1024)) ** 2
    f = np.fft.rfftfreq(1024, 1 / SR)
    keep = f >= lo
    p = spec[keep]
    return float(np.sum(f[keep] * p) / np.sum(p)) if p.sum() > 0 else None


def formants(x: np.ndarray, start: float, end: float, order: int = 14, sr: int = SR) -> Optional[tuple[float, float, float]]:
    """F1–F3 of the middle 40 % of a voiced stretch: linear prediction (autocorrelation, Levinson), the peaks of its
    envelope (no root finding — the phone does the same with a grid)."""
    a, b = int(start * sr), int(end * sr)
    a, b = a + int(0.3 * (b - a)), b - int(0.3 * (b - a))
    w = x[a:b]
    if len(w) < int(0.025 * sr):
        return None
    w = signal.lfilter([1, -0.97], [1], w) * np.hamming(len(w))
    r = np.correlate(w, w, "full")[len(w) - 1:len(w) + order]
    if r[0] <= 0:
        return None
    lpc = levinson(r, order)
    freqs = np.arange(90, min(5000, sr / 2), 10.0)
    z = np.exp(-1j * 2 * np.pi * freqs / sr)
    den = np.polyval(lpc[::-1], z)            # A(z) = 1 + a1 z^-1 + …
    env = -20 * np.log10(np.abs(den) + 1e-12)
    peaks = [i for i in range(1, len(env) - 1) if env[i] > env[i - 1] and env[i] >= env[i + 1]]
    hz = [float(freqs[i]) for i in peaks if freqs[i] > 150]
    if len(hz) < 3:
        return None
    return hz[0], hz[1], hz[2]


def formants_roots(x: np.ndarray, start: float, end: float, order: int = 18, sr: int = SR,
                   max_bandwidth: float = 400.0) -> Optional[tuple[float, float, float]]:
    """F1–F3 from the roots of the prediction polynomial (each formant is a pole pair; its angle is the frequency, its
    radius the bandwidth). Two formants close together (F1 and F2 of u, o) stay two poles where the envelope shows one
    peak. Poles wider than `max_bandwidth` Hz are not formants."""
    a, b = int(start * sr), int(end * sr)
    a, b = a + int(0.3 * (b - a)), b - int(0.3 * (b - a))
    w = x[a:b]
    if len(w) < int(0.025 * sr):
        return None
    w = signal.lfilter([1, -0.97], [1], w) * np.hamming(len(w))
    r = np.correlate(w, w, "full")[len(w) - 1:len(w) + order]
    if r[0] <= 0:
        return None
    lpc = levinson(r, order)
    roots = np.roots(lpc)
    roots = roots[np.imag(roots) > 0]
    freqs = np.angle(roots) * sr / (2 * np.pi)
    bws = -np.log(np.abs(roots)) * sr / np.pi
    keep = sorted(f for f, bw in zip(freqs, bws) if 150 < f < sr / 2 - 100 and bw < max_bandwidth)
    if len(keep) < 3:
        return None
    return float(keep[0]), float(keep[1]), float(keep[2])


FORMANT_RANGES = ((200.0, 1100.0), (550.0, 3000.0), (1700.0, 4200.0))


def formant_track(x: np.ndarray, start: float, end: float, order: int = 18, sr: int = SR,
                  max_bandwidth: float = 700.0) -> Optional[tuple[float, float, float]]:
    """F1–F3 of the middle half of a voiced stretch, robustly: every 10 ms a 25 ms window, the prediction polynomial's
    roots (pole pairs: angle = frequency, radius = bandwidth), each formant the lowest pole inside its range above the
    one before it; the median over the windows. One window's spurious or missing pole does not decide."""
    a, b = int(start * sr), int(end * sr)
    a, b = a + int(0.25 * (b - a)), b - int(0.25 * (b - a))
    win, hop = int(0.025 * sr), int(0.010 * sr)
    tracks: list[tuple[float, float, float]] = []
    for s in range(a, max(a, b - win) + 1, hop):
        w = x[s:s + win]
        if len(w) < win:
            break
        w = signal.lfilter([1, -0.97], [1], w) * np.hamming(win)
        r = np.correlate(w, w, "full")[win - 1:win + order]
        if r[0] <= 0:
            continue
        roots = np.roots(levinson(r, order))
        roots = roots[np.imag(roots) > 0]
        poles = sorted((float(np.angle(z) * sr / (2 * np.pi)), float(-np.log(np.abs(z)) * sr / np.pi)) for z in roots)
        picked: list[float] = []
        for lo, hi in FORMANT_RANGES:
            floor = max(lo, picked[-1] + 150 if picked else lo)
            cand = [f for f, bw in poles if floor <= f <= hi and bw < max_bandwidth]
            if not cand:
                break
            picked.append(cand[0])
        if len(picked) == 3:
            tracks.append((picked[0], picked[1], picked[2]))
    if len(tracks) < 2:
        return None
    m = np.median(np.array(tracks), axis=0)
    return float(m[0]), float(m[1]), float(m[2])


def levinson(r: Sequence[float], order: int) -> np.ndarray:
    a = np.zeros(order + 1)
    a[0] = 1.0
    e = float(r[0])
    for i in range(1, order + 1):
        acc = r[i] + sum(a[j] * r[i - j] for j in range(1, i))
        k = -acc / e
        a_new = a.copy()
        for j in range(1, i):
            a_new[j] = a[j] + k * a[i - j]
        a_new[i] = k
        a = a_new
        e *= (1 - k * k)
        if e <= 0:
            break
    return a
