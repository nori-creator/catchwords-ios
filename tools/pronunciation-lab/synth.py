"""Synthetic Taiwanese Mandarin words, closer to real speech than the app's unit-test buzz.

What the unit tests' voice leaves out, and real recordings have (each one a way the engine can go wrong):
  - formants: each vowel colours the harmonics (the pitch tracker's octave errors come from strong F1 harmonics);
  - consonants by kind: aspirated stops (long noise), unaspirated stops (short), fricatives, and VOICED onsets and
    codas (m n l r, -n -ng, y w) that keep the voice going from one syllable into the next (牛奶, 音樂, 中文, 電腦);
  - Taiwan tone shapes with a speaker's own habits and each take's wobble; carry-over from the previous syllable
    (Xu 1997: the onset of a tone starts where the last one ended); a slight fall across the word;
  - creaky voice at the bottom of a low 3rd tone (some speakers), jitter and shimmer, breath noise;
  - a small room's reverberation, and background noise (a quiet room, a fan, a café with other voices).

It is still a model. Its job is to compare the engine with itself under conditions (which change helps, which
hurts) — the lab's real recordings decide the final numbers. Tone shapes on Chao's five levels (Taiwan Mandarin:
T1 high level, T2 a mid start with a small dip then a rise, T3 low falling 21 — 214 only sometimes at the end of a
word, T4 high falling that often stops at 2, the neutral tone short and low after T1/T4, mid after T2/T3).
"""
from __future__ import annotations

import math
from dataclasses import dataclass, field
from typing import Optional

import numpy as np
from scipy import signal

SR = 16_000

# MARK: - The words (the lab's 27, readings from the Ministry of Education's dictionary)

WORDS: list[tuple[str, list[tuple[str, str, int]]]] = [
    ("書", [("sh", "u", 1)]), ("茶", [("ch", "a", 2)]), ("水", [("sh", "uei", 3)]), ("菜", [("c", "ai", 4)]),
    ("飛機", [("f", "ei", 1), ("j", "i", 1)]), ("中文", [("zh", "ong", 1), ("w", "en", 2)]),
    ("鉛筆", [("q", "ian", 1), ("b", "i", 3)]), ("音樂", [("y", "in", 1), ("yu", "ve", 4)]),
    ("時間", [("sh", "ir", 2), ("j", "ian", 1)]), ("銀行", [("y", "in", 2), ("h", "ang", 2)]),
    ("牛奶", [("n", "iou", 2), ("n", "ai", 3)]), ("學校", [("x", "ve", 2), ("x", "iao", 4)]),
    ("老師", [("l", "ao", 3), ("sh", "ir", 1)]), ("小孩", [("x", "iao", 3), ("h", "ai", 2)]),
    ("雨傘", [("yu", "v", 3), ("s", "an", 3)]), ("考試", [("k", "ao", 3), ("sh", "ir", 4)]),
    ("麵包", [("m", "ian", 4), ("b", "ao", 1)]), ("地圖", [("d", "i", 4), ("t", "u", 2)]),
    ("電腦", [("d", "ian", 4), ("n", "ao", 3)]), ("電視", [("d", "ian", 4), ("sh", "ir", 4)]),
    ("桌子", [("zh", "uo", 1), ("z", "iz", 5)]), ("房子", [("f", "ang", 2), ("z", "iz", 5)]),
    ("椅子", [("y", "i", 3), ("z", "iz", 5)]), ("筷子", [("k", "uai", 4), ("z", "iz", 5)]),
    ("捷運站", [("j", "ie", 2), ("yu", "vn", 4), ("zh", "an", 4)]),
    ("珍珠奶茶", [("zh", "en", 1), ("zh", "u", 1), ("n", "ai", 3), ("ch", "a", 2)]),
    ("便利商店", [("b", "ian", 4), ("l", "i", 4), ("sh", "ang", 1), ("d", "ian", 4)]),
]

# Onsets: kind, and for noise the band it lives in (Hz).
ONSETS = {
    "p": ("asp", (600, 4000)), "t": ("asp", (1500, 6000)), "k": ("asp", (800, 4000)), "q": ("asp", (2500, 7000)),
    "ch": ("asp", (2000, 6000)), "c": ("asp", (3500, 7500)),
    "b": ("unasp", (500, 4000)), "d": ("unasp", (1500, 6000)), "g": ("unasp", (800, 4000)), "j": ("unasp", (2500, 7000)),
    "zh": ("unasp", (2000, 6000)), "z": ("unasp", (3500, 7500)),
    "f": ("fric", (1000, 7500)), "s": ("fric", (3800, 7800)), "sh": ("fric", (2200, 6500)), "x": ("fric", (2800, 7000)),
    "h": ("h", (500, 3500)),
    "m": ("nasal", (250, 1000)), "n": ("nasal", (250, 1300)), "l": ("lat", (350, 1100)), "r": ("rhot", (400, 1300)),
    "y": ("glide", (280, 2300)), "w": ("glide", (300, 700)), "yu": ("glide", (280, 1900)), "": ("zero", (0, 0)),
}

# Finals: formant waypoints (time fraction, F1, F2, F3) for a male voice, and a nasal coda.
V = {
    "a": (750, 1300, 2600), "o": (500, 850, 2500), "e": (520, 1250, 2500), "i": (290, 2250, 3000),
    "u": (320, 750, 2400), "v": (290, 1900, 2400), "E": (480, 2000, 2700), "ir": (400, 1500, 1900),
    "iz": (380, 1450, 2600), "ai_end": (420, 1950, 2600), "ao_end": (450, 850, 2400), "ei_end": (330, 2150, 2800),
    "ou_end": (350, 800, 2400), "an": (720, 1450, 2600), "en": (480, 1400, 2500), "ang": (700, 1150, 2500),
}
FINALS: dict[str, tuple[list[tuple[float, tuple]], Optional[str]]] = {
    "a": ([(0, V["a"])], None), "u": ([(0, V["u"])], None), "i": ([(0, V["i"])], None), "v": ([(0, V["v"])], None),
    "ir": ([(0, V["ir"])], None), "iz": ([(0, V["iz"])], None),
    "ai": ([(0, V["a"]), (0.45, V["a"]), (1, V["ai_end"])], None),
    "ao": ([(0, V["a"]), (0.45, V["a"]), (1, V["ao_end"])], None),
    "ei": ([(0, V["e"]), (0.35, V["E"]), (1, V["ei_end"])], None),
    "uei": ([(0, V["u"]), (0.25, V["e"]), (1, V["ei_end"])], None),
    "uo": ([(0, V["u"]), (0.3, V["o"]), (1, V["o"])], None),
    "uai": ([(0, V["u"]), (0.25, V["a"]), (0.55, V["a"]), (1, V["ai_end"])], None),
    "iao": ([(0, V["i"]), (0.25, V["a"]), (0.55, V["a"]), (1, V["ao_end"])], None),
    "iou": ([(0, V["i"]), (0.3, V["o"]), (1, V["ou_end"])], None),
    "ie": ([(0, V["i"]), (0.35, V["E"]), (1, V["E"])], None),
    "ve": ([(0, V["v"]), (0.35, V["E"]), (1, V["E"])], None),
    "ian": ([(0, V["i"]), (0.3, V["E"]), (0.75, V["E"])], "n"),
    "an": ([(0, V["an"]), (0.75, V["an"])], "n"), "en": ([(0, V["en"]), (0.75, V["en"])], "n"),
    "in": ([(0, V["i"]), (0.75, V["i"])], "n"), "vn": ([(0, V["v"]), (0.75, V["v"])], "n"),
    "ang": ([(0, V["ang"]), (0.75, V["ang"])], "ng"), "ong": ([(0, V["o"]), (0.7, V["u"])], "ng"),
}

# Tone shapes on Chao's levels (sampled at even times), Taiwan Mandarin; and relative lengths and loudness.
TONE_SHAPES = {
    1: [4.4, 4.4, 4.4, 4.3],
    2: [3.0, 2.7, 3.0, 3.6, 4.2],
    3: [2.2, 1.7, 1.3, 1.1, 1.0],
    4: [4.8, 4.3, 3.4, 2.5, 1.9],
}
TONE_LENGTH = {1: 0.25, 2: 0.27, 3: 0.29, 4: 0.21}
TONE_GAIN_DB = {1: 0.0, 2: -0.5, 3: -4.0, 4: 1.5, 5: -6.0}


def neutral_shape(prev_tone: int) -> list[float]:
    return {1: [2.4, 2.1], 2: [3.0, 2.6], 3: [2.2, 2.0], 4: [1.8, 1.5]}.get(prev_tone, [2.4, 2.1])


def surface(tones: list[int]) -> list[int]:
    out = list(tones)
    for i in range(len(tones) - 2, -1, -1):
        if tones[i] == 3 and tones[i + 1] == 3:
            out[i] = 2
    return out


# MARK: - Speakers

@dataclass
class Speaker:
    code: str
    female: bool
    low_hz: float                 # level 1 when speaking
    high_hz: float                # level 5 when speaking
    tone_bias: dict = field(default_factory=dict)   # tone → per-point offsets (levels), this speaker's habit
    creaky: bool = False
    creak_depth: float = 0.7      # how strongly creaky pulses alternate (0.7: clear period doubling; 0.35: mild)
    rate: float = 1.0
    glide_below: float = 0.0      # semitones the 「あー」 glide goes under the speech floor (5th percentile)
    glide_above: float = 0.0      # … and over the speech ceiling
    breath: float = 0.02
    formant_scale: float = 1.0

    @property
    def speech_range_st(self) -> tuple[float, float]:
        return 12 * math.log2(self.low_hz / 100), 12 * math.log2(self.high_hz / 100)


def random_speaker(rng: np.random.Generator, code: str, female: Optional[bool] = None, glide_spread: str = "moderate") -> Speaker:
    female = bool(rng.random() < 0.5) if female is None else female
    if female:
        low = rng.uniform(155, 200)
        span = rng.uniform(8, 12)          # semitones from level 1 to level 5 when speaking
    else:
        low = rng.uniform(82, 110)
        span = rng.uniform(8, 12)
    high = low * 2 ** (span / 12)
    bias = {t: list(rng.normal(0, 0.25) + rng.normal(0, 0.12, len(TONE_SHAPES[t]))) for t in TONE_SHAPES}
    below, above = {
        "none": (0.0, 0.0),
        "moderate": (rng.uniform(0, 3), rng.uniform(1, 6)),
        "large": (rng.uniform(0, 5), rng.uniform(1, 10)),
    }[glide_spread]
    return Speaker(code, female, low, high, bias, creaky=bool(rng.random() < 0.4), rate=float(rng.uniform(0.9, 1.15)),
                   glide_below=below, glide_above=above, breath=float(rng.uniform(0.01, 0.04)),
                   formant_scale=float(rng.uniform(1.12, 1.2) if female else rng.uniform(0.95, 1.05)))


# MARK: - Synthesis

@dataclass
class Truth:
    """Where things really are in the synthetic recording."""
    syllable_spans: list[tuple[float, float]]     # voiced part of each syllable (its voiced onset included)
    onsets: list[float]                            # where each syllable's consonant starts
    gaps: list[Optional[tuple[float, float]]]      # the voiceless stretch before each syllable (None: voice runs on)
    f0: np.ndarray                                  # Hz per sample, 0 where voiceless


def _interp(points: list[float], t: np.ndarray) -> np.ndarray:
    x = np.linspace(0, 1, len(points))
    return np.interp(t, x, points)


def _formant_gain(freq: np.ndarray, formants: np.ndarray) -> np.ndarray:
    """|H(f)| of a cascade of resonators (F1..F3, bandwidths 80/100/150 Hz), normalised to 1 at 0 Hz."""
    g = np.ones_like(freq)
    for k, bw in enumerate((80.0, 100.0, 150.0)):
        fk = formants[k]
        g = g / np.sqrt((1 - (freq / fk) ** 2) ** 2 + (freq * bw / fk ** 2) ** 2)
    return g


def _band_noise(rng: np.random.Generator, n: int, band: tuple[float, float]) -> np.ndarray:
    if n <= 0:
        return np.zeros(0)
    lo, hi = max(50.0, band[0]), min(7900.0, band[1])
    b, a = signal.butter(2, [lo / (SR / 2), hi / (SR / 2)], btype="band")
    x = signal.lfilter(b, a, rng.normal(0, 1, n + 400))[400:]
    return x / (np.std(x) + 1e-12)


def synthesize(speaker: Speaker, syllables: list[tuple[str, str, int]], said_tones: list[int],
               rng: np.random.Generator, wobble: float = 0.15, room: str = "quiet", snr_db: float = 45.0,
               reverb: bool | tuple[float, float] = True, shapes: Optional[dict] = None) -> tuple[np.ndarray, Truth]:
    """One take of a word. `said_tones` may differ from the dictionary's (a changed-tone reading). `shapes` gives a
    syllable's own levels (syllable index → Chao levels), e.g. a learner's tone between a mistake and the native form."""
    tones = surface(said_tones)
    rate = speaker.rate * float(rng.uniform(0.92, 1.08))
    lo_st, hi_st = speaker.speech_range_st
    span = hi_st - lo_st

    # The timeline: onset consonants and voiced rhymes.
    lead = float(rng.uniform(0.3, 0.55))
    t = lead
    plan = []
    for k, ((onset, final, _), tone) in enumerate(zip(syllables, tones)):
        kind, band = ONSETS[onset]
        first = k == 0
        if kind == "asp":
            closure = 0.0 if first else rng.uniform(0.04, 0.07)
            noise = rng.uniform(0.055, 0.085)
        elif kind == "unasp":
            closure = 0.0 if first else rng.uniform(0.03, 0.055)
            noise = rng.uniform(0.008, 0.02)
        elif kind == "fric":
            closure, noise = 0.0, rng.uniform(0.09, 0.14)
        elif kind == "h":
            closure, noise = 0.0, rng.uniform(0.06, 0.09)
        else:
            closure, noise = 0.0, 0.0
        voiced_onset = {"nasal": 0.06, "lat": 0.05, "rhot": 0.06, "glide": 0.05}.get(kind, 0.0) * rng.uniform(0.8, 1.2)
        base = TONE_LENGTH.get(tone, 0.13) if tone != 5 else 0.13
        rhyme = base * rate * float(rng.uniform(0.88, 1.12))
        if len(syllables) > 1 and k == len(syllables) - 1:
            rhyme *= 1.15          # the last syllable of a word is longer
        onset_start = t
        t += closure + noise
        voice_start = t
        t += voiced_onset + rhyme
        plan.append(dict(onset=onset, kind=kind, band=band, final=final, tone=tone, onset_start=onset_start,
                         noise_start=onset_start + closure, noise_end=voice_start, voice_start=voice_start,
                         rhyme_start=voice_start + voiced_onset, voice_end=t))
    total = t + 0.75
    n = int(total * SR)
    time = np.arange(n) / SR

    f0 = np.zeros(n)
    amp = np.zeros(n)
    formants = np.zeros((3, n))
    formants[0] += 500
    formants[1] += 1500
    formants[2] += 2500
    creak = np.zeros(n)
    noise_sig = np.zeros(n)

    prev_end_level = None
    for k, p in enumerate(plan):
        tone = p["tone"]
        shape = neutral_shape(tones[k - 1] if k else 1) if tone == 5 else list(TONE_SHAPES[tone])
        if shapes and k in shapes:
            shape = list(shapes[k])
        if tone in speaker.tone_bias:
            bias = speaker.tone_bias[tone]
            shape = [v + bias[i % len(bias)] for i, v in enumerate(shape)]
        shape = [v + float(rng.normal(0, wobble)) for v in shape]
        shape = [v - 0.12 * k for v in shape]                              # a slight fall across the word
        if tone == 3 and k == len(plan) - 1 and rng.random() < 0.3:
            shape = shape + [shape[-1] + 0.9]                              # an occasional final rise (214)
        a, b = int(p["voice_start"] * SR), int(p["voice_end"] * SR)
        seg_t = np.linspace(0, 1, max(1, b - a))
        levels = _interp(shape, seg_t)
        if prev_end_level is not None:                                     # carry-over from the last syllable
            carry = np.exp(-seg_t * (b - a) / SR / 0.035)
            levels = levels + (prev_end_level - levels[0]) * carry * 0.8
        prev_end_level = levels[-1]
        st = lo_st + (levels - 1) / 4 * span
        f0[a:b] = 100 * 2 ** (st / 12)
        # Loudness: rises in, falls off; voiced consonants are softer.
        gain = 10 ** (TONE_GAIN_DB.get(tone, 0) / 20)
        env = np.sin(np.pi * np.clip(seg_t * 1.0, 0, 1)) ** 0.35
        env = np.maximum(env, 0.25)
        amp[a:b] = gain * env
        ra = int(p["rhyme_start"] * SR)
        if ra > a:
            # How much softer a voiced onset is than the vowel: −12…−6 dB for m/n, −4…−1 dB for y/w (varies by
            # speaker and word; the less it dips, the harder the boundary is to hear in the loudness).
            soft = {"nasal": rng.uniform(0.25, 0.5), "lat": rng.uniform(0.4, 0.7), "rhot": rng.uniform(0.45, 0.75),
                    "glide": rng.uniform(0.6, 0.9)}.get(p["kind"], 1.0)
            amp[a:ra] *= soft
        # Formants along the rhyme (and the voiced onset's own colour before it).
        way, coda = FINALS[p["final"]]
        rhyme_n = b - ra
        rt = np.linspace(0, 1, max(1, rhyme_n))
        for j in range(3):
            xs = [w[0] for w in way] + ([1.0] if way[-1][0] < 1 else [])
            ys = [w[1][j] for w in way] + ([way[-1][1][j]] if way[-1][0] < 1 else [])
            formants[j, ra:b] = np.interp(rt, xs, ys) * speaker.formant_scale
        if ra > a:
            lo_b, hi_b = p["band"]
            on_f = (lo_b, hi_b, 2500.0)
            for j in range(3):
                formants[j, a:ra] = on_f[j] * speaker.formant_scale
        if coda:
            ca = ra + int(0.72 * rhyme_n)
            amp[ca:b] *= rng.uniform(0.3, 0.6)
            formants[0, ca:b] = 260 * speaker.formant_scale
            formants[1, ca:b] = (1300 if coda == "n" else 1000) * speaker.formant_scale
        # Creaky voice at the bottom of a low 3rd tone.
        if tone == 3 and speaker.creaky:
            low = levels < 1.5
            creak[a:b][low] = 1.0
            amp[a:b][low] *= 0.6
        # The consonant's noise.
        na, nb = int(p["noise_start"] * SR), int(p["noise_end"] * SR)
        if nb > na:
            burst = np.zeros(nb - na)
            if p["kind"] in ("asp", "unasp"):
                burst[: min(len(burst), 80)] = 1.0
                level = 0.25 if p["kind"] == "asp" else 0.18
            elif p["kind"] == "h":
                level = 0.06
            else:
                level = 0.12 if p["onset"] in ("s", "sh", "x") else 0.05
            ramp = np.minimum(1, np.minimum(np.arange(nb - na), np.arange(nb - na)[::-1]) / (0.01 * SR))
            noise_sig[na:nb] += _band_noise(rng, nb - na, p["band"]) * level * np.maximum(ramp, burst)

    # Smooth the formant tracks (articulators move, they do not jump).
    for j in range(3):
        formants[j] = np.convolve(formants[j], np.ones(160) / 160, mode="same")
        formants[j] = np.maximum(formants[j], 150)
    voiced = f0 > 0
    # Jitter and shimmer.
    jit = signal.lfilter([1], [1, -0.995], rng.normal(0, 1, n)) * 0.0012
    f0_j = np.where(voiced, f0 * (1 + jit + creak * rng.normal(0, 0.06, n)), 0)
    shim = 10 ** (signal.lfilter([1], [1, -0.99], rng.normal(0, 1, n)) * 0.004)
    # Harmonic synthesis: each harmonic shaped by the formants and a −6 dB/octave source+radiation tilt.
    phase = np.cumsum(2 * np.pi * f0_j / SR)
    voice = np.zeros(n)
    fmin = max(60.0, float(np.min(f0_j[voiced]))) if voiced.any() else 100.0
    for h in range(1, int(7600 / fmin) + 1):
        fh = h * f0_j
        ok = voiced & (fh < 7600)
        if not ok.any():
            break
        g = np.zeros(n)
        g[ok] = _formant_gain(fh[ok], formants[:, ok]) / h
        voice += g * np.sin(h * phase)
    # Creak: pulses alternate in strength (subharmonics at f0/2).
    voice *= 1 + creak * speaker.creak_depth * np.sin(phase / 2)
    voice *= amp * shim
    breath = _band_noise(rng, n, (400, 6000)) * speaker.breath * amp
    x = voice / (np.max(np.abs(voice)) + 1e-12) * 0.3 + breath * 0.3 + noise_sig * 0.3
    if reverb:
        rt60 = rng.uniform(*(reverb if isinstance(reverb, tuple) else (0.2, 0.35)))   # a small room unless told
        ir_n = int(rt60 * SR)
        ir = rng.normal(0, 1, ir_n) * np.exp(-6.9 * np.arange(ir_n) / ir_n)
        ir = ir / np.sqrt(np.sum(ir ** 2)) * 10 ** (-9 / 20)
        ir[0] = 1.0
        x = signal.fftconvolve(x, ir)[:n]
    # Background.
    active = x[voiced]
    speech_rms = float(np.sqrt(np.mean(active ** 2))) if active.size else 0.05
    if room == "quiet":
        bg = rng.normal(0, 1, n)
    elif room == "fan":
        bg = signal.lfilter([1], [1, -0.97], rng.normal(0, 1, n))
    elif room == "cafe":
        bg = signal.lfilter([1], [1, -0.97], rng.normal(0, 1, n)) + 2.0 * _babble(rng, n)
    else:
        raise ValueError(room)
    bg = bg / (np.sqrt(np.mean(bg ** 2)) + 1e-12) * speech_rms * 10 ** (-snr_db / 20)
    x = x + bg
    x = x / (np.max(np.abs(x)) + 1e-12) * 0.35

    truth = Truth(
        syllable_spans=[(p["voice_start"], p["voice_end"]) for p in plan],
        onsets=[p["onset_start"] for p in plan],
        gaps=[(p["noise_start"] if p["kind"] in ("asp", "unasp") and k else p["onset_start"], p["voice_start"])
              if p["voice_start"] - p["onset_start"] > 0.015 else None for k, p in enumerate(plan)],
        f0=f0,
    )
    return x.astype(np.float64), truth


def _babble(rng: np.random.Generator, n: int, talkers: int = 4) -> np.ndarray:
    """Other people talking: a few harmonic voices wandering in pitch, switching on and off."""
    out = np.zeros(n)
    t = np.arange(n) / SR
    for _ in range(talkers):
        base = rng.uniform(90, 260)
        wander = signal.lfilter([1], [1, -0.9995], rng.normal(0, 1, n)) * 0.02
        f = base * 2 ** (wander + 0.15 * np.sin(2 * np.pi * rng.uniform(1.5, 4) * t + rng.uniform(0, 6)))
        ph = np.cumsum(2 * np.pi * f / SR)
        v = sum(np.sin(h * ph) / h for h in range(1, 12))
        gate = (signal.lfilter([1], [1, -0.999], rng.normal(0, 1, n)) > 0).astype(float)
        gate = np.convolve(gate, np.ones(400) / 400, mode="same")
        out += v * gate
    return out / (np.std(out) + 1e-12)


def glide(speaker: Speaker, rng: np.random.Generator, seconds: float = 2.2) -> np.ndarray:
    """The 「あー」 from the lowest to the highest comfortable pitch, as the app asks for it."""
    lo_st, hi_st = speaker.speech_range_st
    a, b = lo_st - speaker.glide_below, hi_st + speaker.glide_above
    n = int(seconds * SR)
    st = np.linspace(a, b, n)
    f0 = 100 * 2 ** (st / 12)
    phase = np.cumsum(2 * np.pi * f0 / SR)
    formants = np.array([[750 * speaker.formant_scale] * n, [1300 * speaker.formant_scale] * n, [2600] * n], dtype=float)
    voice = np.zeros(n)
    for h in range(1, int(7600 / f0.min()) + 1):
        fh = h * f0
        ok = fh < 7600
        g = np.zeros(n)
        g[ok] = _formant_gain(fh[ok], formants[:, ok]) / h
        voice += g * np.sin(h * phase)
    env = np.minimum(1, np.minimum(np.arange(n), np.arange(n)[::-1]) / (0.05 * SR))
    x = np.concatenate([np.zeros(int(0.3 * SR)), voice * env, np.zeros(int(0.3 * SR))])
    x = x / np.max(np.abs(x)) * 0.3
    return x + rng.normal(0, 0.0005, len(x))
