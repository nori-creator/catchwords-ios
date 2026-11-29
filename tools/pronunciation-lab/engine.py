"""The app's pronunciation engine, step for step in Python (PR #76, claude/pronunciation-coach-phase1 at 5dace60).

Ported from:
  ios/CatchWords/Services/Pronunciation/PitchTracker.swift     (YIN pitch, 10 ms frames)
  ios/CatchWords/Services/Pronunciation/ProsodyAnalyzer.swift  (track, runs, segment, resample)
  ios/CatchWords/Services/Pronunciation/SpeakerRange.swift     (the 1…5 scale)
  ios/CatchWords/Services/Pronunciation/ProsodyScore.swift     (NormalizedSyllable, ProsodyBand, ProsodyScore)
  ios/CatchWords/Services/Pronunciation/NativeReference.swift  (NativeBandRule)
  ios/CatchWords/Services/Pronunciation/LabEvaluation.swift    (the accuracy table)
  ios/CatchWords/Services/Pronunciation/LabStore.swift         (WrongTonePlan)

Only what changes a number is ported; the order of every step is kept so a lab export judged here gives the app's
verdicts. Swift rounds halves away from zero; `rnd` does the same. Every knob the experiments turn is a keyword
argument whose default is the app's value, so "baseline" always means the app as it is.
"""
from __future__ import annotations

import math
from dataclasses import dataclass, field, replace
from typing import Callable, Optional, Sequence

import numpy as np

SR = 16_000
WINDOW = 640          # 40 ms
HOP = 160             # 10 ms
MIN_F0 = 65.0
MAX_F0 = 650.0
YIN_THRESHOLD = 0.15
UNVOICED_ABOVE = 0.35
TAU_MAX = int(SR / MIN_F0)
TAU_MIN = int(SR / MAX_F0)
SPAN = WINDOW - TAU_MAX
POINTS = 10
FRAME_SECONDS = HOP / SR


def rnd(x: float) -> int:
    """Swift's `rounded()`: halves away from zero."""
    return int(math.floor(abs(x) + 0.5)) * (1 if x >= 0 else -1)


def semitones(hz: float) -> float:
    return 12 * math.log2(hz / 100)


def hertz(st: float) -> float:
    return 100 * 2 ** (st / 12)


# MARK: - PitchTracker

@dataclass
class Frame:
    time: float
    f0: Optional[float]
    aperiodicity: float
    db: float


def yin_frames(samples: np.ndarray, start: int = 0, end: Optional[int] = None,
               octave_margin: Optional[float] = None) -> list[Frame]:
    """`octave_margin` (not in the app; an experiment): after YIN picks a period, a dip at half that period that is
    within `octave_margin` of it wins — the classic octave check against period doubling (creaky voice)."""
    x = np.asarray(samples, dtype=np.float64)
    end = len(x) if end is None else min(end, len(x))
    if start < 0 or end - start < WINDOW:
        return []
    count = (end - start - WINDOW) // HOP + 1
    out: list[Frame] = []
    taus = np.arange(TAU_MAX + 1, dtype=np.float64)
    for i in range(count):
        s = start + i * HOP
        w = x[s:s + WINDOW]
        time = (s + WINDOW / 2) / SR
        mean_square = float(np.mean(w * w))
        db = 10 * math.log10(mean_square + 1e-10)
        base = w[:SPAN]
        lagged = np.lib.stride_tricks.sliding_window_view(w, SPAN)[1:TAU_MAX + 1]
        d = np.empty(TAU_MAX + 1)
        d[0] = 1.0
        d[1:] = np.sum((base[None, :] - lagged) ** 2, axis=1)
        running = np.cumsum(d[1:])
        with np.errstate(divide="ignore", invalid="ignore"):
            cm = np.where(running > 0, d[1:] * taus[1:] / running, 1.0)
        d[1:] = cm
        best = -1
        below = np.nonzero(d[TAU_MIN:TAU_MAX + 1] < YIN_THRESHOLD)[0]
        if below.size:
            tau = TAU_MIN + int(below[0])
            while tau + 1 <= TAU_MAX and d[tau + 1] < d[tau]:
                tau += 1
            best = tau
        else:
            best = TAU_MIN + int(np.argmin(d[TAU_MIN:TAU_MAX + 1]))
        if octave_margin is not None:
            half = best // 2
            lo, hi = max(TAU_MIN, half - 2), min(TAU_MAX, half + 2)
            if hi > lo:
                h = lo + int(np.argmin(d[lo:hi + 1]))
                if d[h] < d[best] + octave_margin and d[h] < UNVOICED_ABOVE:
                    best = h
        aperiodicity = float(d[best])
        period = float(best)
        if TAU_MIN < best < TAU_MAX:
            y0, y1, y2 = d[best - 1], d[best], d[best + 1]
            den = y0 - 2 * y1 + y2
            if abs(den) > 1e-12:
                period = best + 0.5 * (y0 - y2) / den
        f0 = SR / period if (aperiodicity < UNVOICED_ABOVE and period > 0) else None
        out.append(Frame(time, f0, aperiodicity, db))
    return out


def loudness_grid(samples: np.ndarray, start: int = 0, end: Optional[int] = None) -> list[tuple[float, float]]:
    """The 10 ms grid every pitch source shares: (time, dB) of each frame, exactly as `yin_frames` measures them."""
    x = np.asarray(samples, dtype=np.float64)
    end = len(x) if end is None else min(end, len(x))
    if start < 0 or end - start < WINDOW:
        return []
    count = (end - start - WINDOW) // HOP + 1
    out = []
    for i in range(count):
        s = start + i * HOP
        w = x[s:s + WINDOW]
        out.append(((s + WINDOW / 2) / SR, 10 * math.log10(float(np.mean(w * w)) + 1e-10)))
    return out


# MARK: - ProsodyAnalyzer

@dataclass
class TrackConfig:
    """The app's numbers for cleaning the pitch track."""
    aperiodicity_max: float = 0.3
    gate_above_floor: float = 3.0     # was 10: in a café it dropped soft syllables (軽声 子) — noisy_learner.py
    gate_below_peak: float = 35.0
    octave_far: float = 9.0
    median_frames: int = 5
    min_run_frames: int = 4


def track(frames: Sequence[Frame], cfg: TrackConfig = TrackConfig()) -> list[Optional[float]]:
    if not frames:
        return []
    sorted_db = sorted(f.db for f in frames)
    floor = sorted_db[int(0.1 * (len(sorted_db) - 1))]
    peak = sorted_db[-1]
    gate = max(floor + cfg.gate_above_floor, peak - cfg.gate_below_peak)
    pitch: list[Optional[float]] = [
        semitones(f.f0) if (f.f0 is not None and f.aperiodicity < cfg.aperiodicity_max and f.db > gate) else None
        for f in frames
    ]
    for run in runs(pitch):
        values = sorted(pitch[k] for k in run if pitch[k] is not None)
        if not values:
            continue
        median = values[len(values) // 2]
        for k in run:
            p = pitch[k]
            if p is None or abs(p - median) <= cfg.octave_far:
                continue
            for octave in (12.0, -12.0):
                if abs(p - octave - median) < abs(p - median) - 6:
                    pitch[k] = p - octave
                    break
    half = cfg.median_frames // 2
    smooth = list(pitch)
    for i, p in enumerate(pitch):
        if p is None:
            continue
        near = sorted(v for v in pitch[max(0, i - half):min(len(pitch), i + half + 1)] if v is not None)
        smooth[i] = near[len(near) // 2]
    i = 0
    while i < len(smooth):
        if smooth[i] is None:
            i += 1
            continue
        j = i
        while j < len(smooth) and smooth[j] is not None:
            j += 1
        if j - i < cfg.min_run_frames:
            for k in range(i, j):
                smooth[k] = None
        i = j
    return smooth


def runs(pitch: Sequence[Optional[float]], bridge: int = 2) -> list[range]:
    out: list[range] = []
    i, n = 0, len(pitch)
    while i < n:
        if pitch[i] is None:
            i += 1
            continue
        j, last = i, i
        while j < n:
            if pitch[j] is not None:
                last = j
                j += 1
                continue
            k = j
            while k < n and pitch[k] is None:
                k += 1
            if k < n and k - j <= bridge:
                j = k
                continue
            break
        out.append(range(i, last + 1))
        i = last + 1
    return out


def smoothed(v: Sequence[float]) -> list[float]:
    n = len(v)
    return [sum(v[max(0, i - 2):min(n, i + 3)]) / len(v[max(0, i - 2):min(n, i + 3)]) for i in range(n)]


def segment(pitch: Sequence[Optional[float]], db: Sequence[float], n: int) -> list[tuple[int, int]]:
    """The app's syllable cutting (gaps, then loudness dips ≥ 3 dB, then the middle of the longest stretch)."""
    parts = [[r.start, r.stop - 1] for r in runs(pitch)]
    if n <= 0 or not parts or len(db) != len(pitch):
        return []
    peak = max(db[k] for p in parts for k in range(p[0], p[1] + 1))
    strong = [p for p in parts if not ((p[1] - p[0] + 1 < 6) and max(db[p[0]:p[1] + 1]) < peak - 25)]
    if strong:
        parts = strong
    while len(parts) > n:
        k, smallest = 0, None
        for i in range(len(parts) - 1):
            gap = parts[i + 1][0] - parts[i][1]
            if smallest is None or gap < smallest:
                smallest, k = gap, i
        parts[k] = [parts[k][0], parts[k + 1][1]]
        del parts[k + 1]
    if len(parts) < n:
        sm = smoothed(db)
        dips: list[tuple[float, int]] = []
        for a, b in parts:
            if b - a < 12:
                continue
            for i in range(a + 6, b - 6 + 1):
                if not (sm[i] < sm[i - 1] and sm[i] <= sm[i + 1]):
                    continue
                left = max(sm[a:i]) if i > a else sm[i]
                right = max(sm[i + 1:b + 1]) if b > i else sm[i]
                depth = min(left, right) - sm[i]
                if depth >= 3:
                    dips.append((depth, i))
        cuts: list[int] = []
        for depth, at in sorted(dips, key=lambda d: -d[0]):
            if len(cuts) >= n - len(parts):
                break
            if all(abs(c - at) >= 8 for c in cuts):
                cuts.append(at)
        cuts.sort()
        split = []
        for a, b in parts:
            start = a
            for c in cuts:
                if a < c < b:
                    split.append([start, c - 1])
                    start = c + 1
            split.append([start, b])
        parts = split
        while len(parts) < n:
            k = max(range(len(parts)), key=lambda i: (parts[i][1] - parts[i][0], -i))
            if parts[k][1] - parts[k][0] < 7:
                break
            a, b = parts[k]
            mid = (a + b) // 2
            parts[k:k + 1] = [[a, mid], [mid + 1, b]]
    return [(a, b) for a, b in parts]


def resample(values: Sequence[Optional[float]], a: int, b: int) -> Optional[list[float]]:
    known = [(float(i), values[i]) for i in range(a, b + 1) if values[i] is not None]
    if not known:
        return None
    out = []
    for k in range(POINTS):
        x = a + (b - a) * (0.05 + 0.9 * k / (POINTS - 1))
        if x <= known[0][0]:
            out.append(known[0][1])
            continue
        if x >= known[-1][0]:
            out.append(known[-1][1])
            continue
        j = 1
        while known[j][0] < x:
            j += 1
        (x0, y0), (x1, y1) = known[j - 1], known[j]
        out.append(y1 if x1 == x0 else y0 + (y1 - y0) * (x - x0) / (x1 - x0))
    return out


def percentile(sorted_v: Sequence[float], q: float) -> float:
    if not sorted_v:
        return 0.0
    pos = q * (len(sorted_v) - 1)
    lo = int(math.floor(pos))
    hi = min(len(sorted_v) - 1, lo + 1)
    return sorted_v[lo] + (sorted_v[hi] - sorted_v[lo]) * (pos - lo)


@dataclass
class SyllableProsody:
    pitch: list[float]
    loudness: list[float]
    duration: float
    mean_loudness: float
    start: float
    end: float


@dataclass
class ProsodyTake:
    syllables: list[SyllableProsody]
    pitch_percentiles: list[float]


Segmenter = Callable[[Sequence[Optional[float]], Sequence[float], int], list[tuple[int, int]]]


ECHO_DROP = 15.0     # dB under the last syllable's loudest frame (room_echo.py, 2026-11-29)


def trim_echo(segs: list[tuple[int, int]], db: Sequence[float], drop: float = ECHO_DROP) -> list[tuple[int, int]]:
    """Pull the last syllable's end back to its last frame within `drop` dB of that syllable's loudest frame. After the
    voice stops, a room's echo keeps the last pitch for a while, fading: tracked as voice, it made the word look long
    (a learner in a big room against natives recorded dry: right readings 82.1 % → 91.6 % in range, 「もっと速く」
    shown wrongly 21.6 % → 1.6 %)."""
    if not segs:
        return segs
    a, b = segs[-1]
    peak = max(db[a:b + 1])
    while b > a + 4 and db[b] < peak - drop:
        b -= 1
    return list(segs[:-1]) + [(a, b)]


def analyze_frames(frames: Sequence[Frame], count: int, segmenter: Segmenter = segment,
                   track_cfg: TrackConfig = TrackConfig()) -> Optional[ProsodyTake]:
    if count <= 0 or not frames:
        return None
    pitch = track(frames, track_cfg)
    db = [f.db for f in frames]
    segs = segmenter(pitch, db, count)
    if len(segs) != count:
        return None
    segs = trim_echo(segs, db)
    sm = smoothed(db)
    peak = max(sm)
    relative = [v - peak for v in sm]
    out = []
    for a, b in segs:
        p = resample(pitch, a, b)
        l = resample(relative, a, b)
        if p is None or l is None:
            return None
        mean = sum(sm[k] - peak for k in range(a, b + 1)) / (b - a + 1)
        out.append(SyllableProsody(p, l, (b - a + 1) * FRAME_SECONDS, mean, frames[a].time, frames[b].time))
    voiced = sorted(v for v in pitch if v is not None)
    return ProsodyTake(out, [percentile(voiced, 0.05), percentile(voiced, 0.5), percentile(voiced, 0.95)])


def analyze(samples: np.ndarray, count: int, **kw) -> Optional[ProsodyTake]:
    return analyze_frames(yin_frames(samples), count, **kw)


# MARK: - SpeakerRange

MINIMUM_SPAN = 6.0
SPEECH_TO_GLIDE = 1.25


@dataclass(frozen=True)
class SpeakerRange:
    low: float
    high: float

    def level(self, st: float) -> float:
        return 1 + 4 * (st - self.low) / max(self.high - self.low, MINIMUM_SPAN)

    def semitones_at(self, level: float) -> float:
        return self.low + (level - 1) / 4 * max(self.high - self.low, MINIMUM_SPAN)

    @staticmethod
    def from_glide(pitch: Sequence[float]) -> Optional["SpeakerRange"]:
        s = sorted(pitch)
        if len(s) < 60:
            return None
        low, high = percentile(s, 0.05), percentile(s, 0.95)
        if high - low < MINIMUM_SPAN:
            return None
        return SpeakerRange(low, high)

    @staticmethod
    def from_speech(p05: float, p95: float, widen: float = SPEECH_TO_GLIDE) -> Optional["SpeakerRange"]:
        if p95 <= p05:
            return None
        middle = (p05 + p95) / 2
        half = max((p95 - p05) / 2 * widen, MINIMUM_SPAN / 2)
        return SpeakerRange(middle - half, middle + half)

    @staticmethod
    def hz(low_hz: float, high_hz: float) -> "SpeakerRange":
        return SpeakerRange(semitones(low_hz), semitones(high_hz))


# MARK: - NormalizedSyllable, ProsodyBand, ProsodyScore

@dataclass
class NormSyl:
    levels: list[float]
    loudness: list[float]
    share: float
    duration: float
    mean_loudness: float
    start: float
    end: float

    @property
    def slope(self) -> float:
        if len(self.levels) < 4:
            return 0.0
        return (self.levels[-2] + self.levels[-1]) / 2 - (self.levels[0] + self.levels[1]) / 2


def normalize(take: ProsodyTake, rng: SpeakerRange) -> list[NormSyl]:
    total = max(sum(s.duration for s in take.syllables), 1e-6)
    onset = take.syllables[0].start if take.syllables else 0.0
    return [NormSyl([rng.level(p) for p in s.pitch], list(s.loudness), s.duration / total, s.duration,
                    s.mean_loudness, s.start - onset, s.end - onset) for s in take.syllables]


def word_duration(take: Sequence[NormSyl]) -> float:
    if not take:
        return 0.0
    return max(0.0, take[-1].end - take[0].start)


def sd(v: Sequence[float], mean: float) -> float:
    if len(v) <= 1:
        return 0.0
    return math.sqrt(sum((x - mean) ** 2 for x in v) / (len(v) - 1))


LEVEL_SD_FLOOR = 0.35
LEVEL_SD_SINGLE = 0.5
SHARE_SD_FLOOR = 0.06
LOUDNESS_SD_FLOOR = 3.0


@dataclass
class BandSyl:
    levels: list[float]
    level_sd: list[float]
    loudness: list[float]
    loudness_sd: list[float]
    share: float
    share_sd: float
    duration: float
    mean_loudness: float
    mean_loudness_sd: float
    slope: float
    slope_sd: float
    start: float
    end: float


@dataclass
class Band:
    syllables: list[BandSyl]
    takes: int
    word_duration: float
    word_duration_log2_sd: float


def make_band(takes: Sequence[Sequence[NormSyl]]) -> Optional[Band]:
    if not takes or not takes[0] or any(len(t) != len(takes[0]) for t in takes):
        return None
    n = len(takes)
    pitch_floor = LEVEL_SD_SINGLE if n == 1 else LEVEL_SD_FLOOR
    out = []
    for i in range(len(takes[0])):
        col = [t[i] for t in takes]
        pts = len(col[0].levels)

        def pointwise(pick, floor):
            rows = [pick(c) for c in col]
            mean = [sum(r[k] for r in rows) / n for k in range(pts)]
            dev = [max(floor, sd([r[k] for r in rows], mean[k])) for k in range(pts)]
            return mean, dev

        lv, lv_sd = pointwise(lambda c: c.levels, pitch_floor)
        ld, ld_sd = pointwise(lambda c: c.loudness, LOUDNESS_SD_FLOOR)
        shares = [c.share for c in col]
        slopes = [c.slope for c in col]
        means = [c.mean_loudness for c in col]
        share = sum(shares) / n
        slope = sum(slopes) / n
        mean_loud = sum(means) / n
        out.append(BandSyl(
            lv, lv_sd, ld, ld_sd, share, max(SHARE_SD_FLOOR, sd(shares, share)),
            sum(c.duration for c in col) / n, mean_loud, max(LOUDNESS_SD_FLOOR + 1, sd(means, mean_loud)),
            slope, max(pitch_floor, sd(slopes, slope)),
            sum(c.start for c in col) / n, sum(c.end for c in col) / n,
        ))
    words = [math.log2(max(word_duration(t), 0.05)) for t in takes]
    mean_log = sum(words) / n
    return Band(out, n, 2 ** mean_log, sd(words, mean_log))


GOOD = 85
CLOSE = 65
WEIGHTS = (0.35, 0.35, 0.15, 0.15)
TEMPO_TOLERANCE = 0.45


def soft(d: float, tol: float) -> float:
    d = abs(d)
    if d <= tol:
        return 1.0
    return max(0.0, 1 - (d - tol) / (2 * tol))


@dataclass
class SylScore:
    total: int
    height: float
    movement: float
    length: float
    loudness: float
    height_diff: float
    slope: float
    ref_slope: float


@dataclass
class Score:
    syllables: list[SylScore]
    total: int
    pitch: int
    length: int
    loudness: int


def score(take: Sequence[NormSyl], band: Band) -> Optional[Score]:
    if not take or len(take) != len(band.syllables):
        return None
    many = len(take) > 1
    tempo_diff = math.log2(max(word_duration(take), 0.05) / max(band.word_duration, 0.05))
    tempo = soft(tempo_diff, max(TEMPO_TOLERANCE, 1.5 * band.word_duration_log2_sd))
    rows = []
    for t, r in zip(take, band.syllables):
        mean = sum(t.levels) / len(t.levels)
        ref_mean = sum(r.levels) / len(r.levels)
        mean_sd = sum(r.level_sd) / len(r.level_sd)
        height_diff = mean - ref_mean
        height = soft(height_diff, max(0.5, mean_sd))
        shape_error = math.sqrt(sum(((a - mean) - (b - ref_mean)) ** 2 for a, b in zip(t.levels, r.levels)) / len(t.levels))
        slope_diff = t.slope - r.slope
        movement = min(soft(shape_error, max(0.45, mean_sd)), soft(slope_diff, max(0.45, min(0.8, 1.2 * r.slope_sd))))
        length_diff = (t.share - r.share) if many else math.log2(max(t.duration, 0.01) / max(r.duration, 0.01))
        share_fit = soft(length_diff, max(SHARE_SD_FLOOR, r.share_sd)) if many else soft(length_diff, 0.6)
        length = (share_fit + tempo) / 2 if many else share_fit
        t_mean_db = sum(t.loudness) / len(t.loudness)
        r_mean_db = sum(r.loudness) / len(r.loudness)
        envelope = math.sqrt(sum(((a - t_mean_db) - (b - r_mean_db)) ** 2 for a, b in zip(t.loudness, r.loudness)) / len(t.loudness))
        loud_sd = sum(r.loudness_sd) / len(r.loudness_sd)
        loudness_diff = t.mean_loudness - r.mean_loudness
        loud = soft(envelope, max(LOUDNESS_SD_FLOOR, loud_sd))
        if many:
            loud = 0.5 * loud + 0.5 * soft(loudness_diff, r.mean_loudness_sd)
        w = WEIGHTS
        total = 100 * (w[0] * height + w[1] * movement + w[2] * length + w[3] * loud)
        pitch_floor = min(height, movement)
        if pitch_floor < 0.5:
            total = min(total, 60 + 50 * pitch_floor)
        rows.append(SylScore(rnd(total), height, movement, length, loud, height_diff, t.slope, r.slope))

    def average(v):
        return rnd(100 * sum(v) / len(v))

    return Score(rows, rnd(sum(r.total for r in rows) / len(rows)),
                 average([(r.height + r.movement) / 2 for r in rows]), average([r.length for r in rows]),
                 average([r.loudness for r in rows]))


# MARK: - NativeBandRule and the lab's accuracy table

PATTERN_LIMIT = 24


@dataclass
class Recording:
    speaker: str
    range: SpeakerRange
    take: ProsodyTake
    headword: str


def band_rule(headword: str, n: int, own: Sequence[Recording], pattern: Sequence[Recording]) -> Optional[Band]:
    own = [r for r in own if len(r.take.syllables) == n]
    others = [r for r in pattern if len(r.take.syllables) == n and r.headword != headword]
    if len(own) >= 3:
        chosen = list(own)
    elif len(own) + len(others) >= 2:
        chosen = list(own) + list(others[:PATTERN_LIMIT])
    elif len(own) == 1:
        chosen = list(own)
    else:
        return None
    return make_band([normalize(r.take, r.range) for r in chosen])


def surface(tones: Sequence[int]) -> list[int]:
    out = list(tones)
    for i in range(len(tones) - 2, -1, -1):
        if tones[i] == 3 and tones[i + 1] == 3:
            out[i] = 2
    return out


CONFUSIONS = {1: [4, 2, 3], 2: [3, 1, 4], 3: [2, 4, 1], 4: [1, 2, 3], 5: [3, 1]}


def wrong_variants(tones: Sequence[int]) -> list[list[int]]:
    right = surface(tones)
    out: list[list[int]] = []
    for i in range(len(tones)):
        for t in CONFUSIONS.get(tones[i], []):
            v = list(tones)
            v[i] = t
            new_pair = any(v[k] == 3 and v[k + 1] == 3 and not (tones[k] == 3 and tones[k + 1] == 3)
                           for k in range(len(v) - 1))
            if new_pair or surface(v) == right or v in out:
                continue
            out.append(v)
    return out


@dataclass
class LabTake:
    speaker: str
    headword: str
    correct_tones: list[int]
    said_tones: list[int]
    range: SpeakerRange
    take: ProsodyTake
    meta: dict = field(default_factory=dict)

    @property
    def is_correct(self) -> bool:
        return surface(self.said_tones) == surface(self.correct_tones)

    @property
    def changed(self) -> list[int]:
        said, right = surface(self.said_tones), surface(self.correct_tones)
        return [i for i in range(len(said)) if said[i] != right[i]]

    @property
    def pattern(self) -> Optional[str]:
        if "一" in self.headword or "不" in self.headword:
            return None
        return "-".join(str(t) for t in self.correct_tones)

    def recording(self) -> Recording:
        return Recording(self.speaker, self.range, self.take, self.headword)


@dataclass
class Verdict:
    score: Score
    in_range: bool
    every_syllable: bool
    detected: bool
    located: bool
    strong: bool


def judge(sc: Score, take: LabTake, good: int = GOOD, close: int = CLOSE) -> Verdict:
    rows = sc.syllables
    changed = [i for i in take.changed if i < len(rows)]
    weakest = min(range(len(rows)), key=lambda i: rows[i].total) if rows else None
    detected = any(rows[i].total < good for i in changed)
    return Verdict(sc, sc.total >= good, all(r.total >= good for r in rows), detected,
                   detected and weakest is not None and weakest in changed,
                   any(rows[i].total < close for i in changed))


@dataclass
class Summary:
    correct: int = 0
    correct_in_range: int = 0
    wrong: int = 0
    wrong_detected: int = 0
    wrong_located: int = 0
    unjudged: int = 0

    @property
    def correct_rate(self) -> Optional[float]:
        return self.correct_in_range / self.correct if self.correct else None

    @property
    def detect_rate(self) -> Optional[float]:
        return self.wrong_detected / self.wrong if self.wrong else None


def evaluate_other_speakers(takes: Sequence[LabTake], good: int = GOOD,
                            scorer: Callable = None) -> tuple[Summary, list[tuple[LabTake, Optional[Verdict]]]]:
    """The 「ほかのネイティブ」 column of the accuracy table: the honest test (the judged speaker is never in the band)."""
    scorer = scorer or (lambda take, band: score(normalize(take.take, take.range), band))
    rights = [t for t in takes if t.is_correct]
    summary = Summary()
    results = []
    for take in takes:
        pool = [t for t in rights if t.speaker != take.speaker]
        own = [t.recording() for t in pool if t.headword == take.headword]
        pattern = [t.recording() for t in pool
                   if t.headword != take.headword and t.pattern is not None and t.pattern == take.pattern]
        band = band_rule(take.headword, len(take.take.syllables), own, pattern)
        sc = scorer(take, band) if band is not None else None
        if sc is None:
            summary.unjudged += 1
            results.append((take, None))
            continue
        v = judge(sc, take, good=good)
        results.append((take, v))
        if take.is_correct:
            summary.correct += 1
            summary.correct_in_range += v.in_range
        else:
            summary.wrong += 1
            summary.wrong_detected += v.detected
            summary.wrong_located += v.located
    return summary, results
