"""Every sound of Taiwan Mandarin as articulator shapes and air events, built on `vt2d`'s midline model.

Vowels use `vt2d`'s textbook poses (corner shapes fitted to midsagittal MRI/ultrasound of vowels; Lee & Zee 2003 for
Standard Chinese). Consonants start from the neighbouring vowel's pose (the tongue does not reset between sounds:
coarticulation) and add a *constriction*: the named part of the tongue is brought to the named place on the roof of the
mouth, to the gap its manner needs —

    place (where):   dental  alveolar  postalveolar  alveolopalatal  palatal  velar          (on the upper surface)
    part (with):     tip  blade  front  back                                               (on the tongue's dorsum)
    gap (how much):  stop / affricate closure 0 mm · fricative ≈ 1 mm · approximant ≈ 2.5–3 mm

Places follow the IPA descriptions of Standard Chinese (Lee & Zee 2003; Duanmu 2007): b p m bilabial; f labiodental;
d t n l alveolar (apical); z c s dental-alveolar (laminal); zh ch sh r postalveolar — in Taiwan Mandarin produced with
less tip-raising than in Beijing (deretroflexion; Chou & Lee-Kim, cited in docs/pronunciation-articulation.md), so the
place sits between alveolar and postalveolar and the tip lifts less; j q x alveolopalatal (blade + front, tip down
behind the lower teeth); g k h velar (h is the velar fricative [x]); -n alveolar, -ng velar nasal codas.

Timings (ms) for the clips: aspirated stops/affricates have a long breathy release (VOT ≈ 90 ms, docs: native VOT
90–100 ms), unaspirated ones a short one (≈ 15 ms); fricatives ≈ 160 ms; vowels ≈ 320 ms. They are for showing the
gesture at a readable pace (the viewer also slows them), not measurements of one speaker.

    python phones.py      # prints each consonant's achieved gap at its place (the check that the shapes are right)
"""
from __future__ import annotations

from dataclasses import dataclass, field, replace

import numpy as np

import vt2d as V

P = V.Pose

# ---- Vowel targets (finals and the off-glides of diphthongs) ----------------------------------------------------
VOWEL = dict(V.VOWELS)
VOWEL.update({
    "a_front": P(jawOpen=0.80, tongueHeight=0.10, tongueBack=0.30, lipRound=0.0, lipSpread=0.30),  # ai, an
    "a_back": P(jawOpen=0.85, tongueHeight=0.05, tongueBack=0.82, lipRound=0.10, lipSpread=0.10),  # ao, ang
    "ê": P(jawOpen=0.35, tongueHeight=0.62, tongueBack=0.10, lipRound=0.0, lipSpread=0.45),  # ie, üe, ei
    "schwa": P(jawOpen=0.30, tongueHeight=0.50, tongueBack=0.45, lipRound=0.05, lipSpread=0.15),  # en, eng
    "er": P(jawOpen=0.35, tongueHeight=0.50, tongueBack=0.50, tongueTip=0.55, lipRound=0.20),  # er (rhotic)
    "I": P(jawOpen=0.20, tongueHeight=0.80, tongueBack=0.12, lipRound=0.0, lipSpread=0.50),  # ai/ei off-glide
    "U": P(jawOpen=0.20, tongueHeight=0.80, tongueBack=0.85, lipRound=0.70, lipSpread=0.0),  # ao/ou off-glide
    "o_back": P(jawOpen=0.40, tongueHeight=0.50, tongueBack=0.90, lipRound=0.65),  # ong, ou start
})


# ---- The roof of the mouth, front → back ------------------------------------------------------------------------
def upper_surface(p: V.Pose) -> np.ndarray:
    """Upper incisor's back (edge → gum), the alveolar ridge, the hard palate (`vt2d.PALATE`), the soft palate's oral
    side down to the uvula."""
    ui = V.upper_incisor(p)
    lingual = ui[4:]  # edge → lingual cervical
    hard = V.PALATE[V.PALATE[:, 0] > lingual[-1][0] + 0.5]
    vel = V.velum(p)
    k = int(np.argmin(vel[:, 1]))  # the uvula's tip
    oral = vel[k:][::-1]  # PNS → uvula along the oral side
    pts = np.vstack([lingual, [[-177.5, 1465.0]], hard, oral[1:]])
    return V.resample(pts, 160)


def arclength(line: np.ndarray) -> np.ndarray:
    return np.r_[0, np.cumsum(np.linalg.norm(np.diff(line, axis=0), axis=1))]


def inward_normals(line: np.ndarray) -> np.ndarray:
    """Unit normals of the roof pointing down into the mouth."""
    t = np.gradient(line, axis=0)
    t /= np.linalg.norm(t, axis=1, keepdims=True)
    return np.stack([t[:, 1], -t[:, 0]], axis=1)


# Where each place sits on the roof (BP3D midline, mm). Dental: the back of the upper incisors; alveolar: the ridge
# just behind them; postalveolar (Taiwan): a little behind the ridge; alveolopalatal: the front of the hard palate;
# palatal: the middle of the hard palate; velar: the soft palate.
PLACE_POINT = {
    "dental": np.array([-179.6, 1458.5]),
    "alveolar": np.array([-177.5, 1465.0]),
    "postalveolar": np.array([-173.5, 1469.8]),
    "alveolopalatal": np.array([-165.0, 1472.6]),
    "palatal": np.array([-150.0, 1474.8]),
    "velar": None,  # on the soft palate: depends on the pose (it moves)
}

# The parts of the dorsum (indices on `vt2d.tongue`'s 48 dorsum points, tip → root) and how far a move spreads (mm).
PART = {"tip": (0, 3, 7.0), "blade": (2, 9, 9.0), "front": (8, 18, 12.0), "back": (18, 32, 14.0)}


def place_point(place: str, p: V.Pose) -> tuple[np.ndarray, np.ndarray]:
    roof = upper_surface(p)
    n = inward_normals(roof)
    if place == "velar":
        vel = V.velum(p)
        k = int(np.argmin(vel[:, 1]))
        oral = vel[k:][::-1]
        target = oral[int(len(oral) * 0.45)]  # the middle of the soft palate's oral side
    else:
        target = PLACE_POINT[place]
    i = int(np.argmin(np.linalg.norm(roof - target, axis=1)))
    return roof[i], n[i]


def constrict(outline: np.ndarray, p: V.Pose, place: str, part: str, gap: float) -> np.ndarray:
    """Bring `part` of the tongue to `place` with the given gap (0 = contact), spreading the move smoothly over the
    tongue (Gaussian in mm around the contact point); the floor of the mouth stays put; nothing goes through the roof."""
    i0, i1, sigma = PART[part]
    roof_pt, n_in = place_point(place, p)
    target = roof_pt + n_in * max(gap, 0.0)
    d = outline[:V.N_DORSUM]
    seg = d[i0:i1]
    k = i0 + int(np.argmin(np.linalg.norm(seg - target, axis=1)))
    move = target - d[k]
    dist = np.linalg.norm(outline - d[k], axis=1)
    w = np.exp(-(dist / sigma) ** 2)
    if part == "tip":  # the tip moves as a whole with the point that touches
        w[:k + 1] = 1.0
        w[-6:] = np.maximum(w[-6:], np.linspace(0.3, 1.0, 6))  # the underside just behind the tip follows
    floor = outline[:, 1] < 1436.0
    w[floor] *= 0.15
    out = outline + w[:, None] * move
    out = clear_roof(out, p, gap if gap > 0 else 0.0, around=d[k] + move, radius=sigma * 1.6)
    return keep_volume_away(out, w)


def keep_volume_away(outline: np.ndarray, held: np.ndarray) -> np.ndarray:
    """The tongue's volume does not change: after a constriction pushes part of it up, let the rest of the dorsum
    settle down (along its normal) until the midline area is back within ±5 % of rest. The part that makes the
    constriction (`held` ≈ 1) stays where it is."""
    rest = V.REST_TONGUE_AREA
    a = V.area(outline)
    hi, lo = rest * (1 + V.AREA_BAND), rest * (1 - V.AREA_BAND)
    if lo <= a <= hi:
        return outline
    target = min(max(a, lo), hi)
    n = V.N_DORSUM
    d = outline[:n]
    tangent = np.gradient(d, axis=0)
    normal = np.stack([-tangent[:, 1], tangent[:, 0]], axis=1)
    normal /= np.maximum(np.linalg.norm(normal, axis=1, keepdims=True), 1e-9)
    fade = np.sin(np.linspace(0, np.pi, n)) ** 0.5 * np.clip(1.0 - 1.6 * held[:n], 0, 1)
    out = outline.copy()
    for _ in range(4):
        trial = out.copy()
        trial[:n] += normal * fade[:, None]
        slope = V.area(trial) - V.area(out)
        if abs(slope) < 1e-9:
            break
        out[:n] += normal * fade[:, None] * (target - V.area(out)) / slope
    return out


def clear_roof(outline: np.ndarray, p: V.Pose, gap: float, around=None, radius=10.0) -> np.ndarray:
    """No dorsum point above the roof: put any that went through back on it (a seal along the contact for gap 0)."""
    roof = upper_surface(p)
    n = inward_normals(roof)
    out = outline.copy()
    for j in range(V.N_DORSUM):
        q = out[j]
        i = int(np.argmin(np.linalg.norm(roof - q, axis=1)))
        depth = float(np.dot(q - roof[i], n[i]))  # > 0: below the roof (in the mouth)
        near = around is not None and np.linalg.norm(q - around) < radius
        limit = gap if near else 0.6
        if depth < limit and (near or depth < 0.0):
            out[j] = roof[i] + n[i] * limit
    return out


def gap_at(outline: np.ndarray, p: V.Pose, place: str) -> float:
    roof_pt, n_in = place_point(place, p)
    d = outline[:V.N_DORSUM]
    return float(np.min(np.linalg.norm(d - roof_pt, axis=1)))


# ---- Sounds ------------------------------------------------------------------------------------------------------
@dataclass
class Gesture:
    """A consonant: where, with what, how, and the lips."""
    place: str | None  # None for lips-only sounds
    part: str | None
    manner: str  # stop, affricate, fricative, nasal, lateral, approximant
    aspirated: bool = False
    voiced: bool = False
    lips: str | None = None  # "close" (b p m), "labiodental" (f)
    jaw: float | None = None  # the jaw for this consonant (high for sibilants)
    gap: float = 0.0  # the narrowest gap in mm at the place (stops 0, fricatives ≈ 1)


C = Gesture
INITIAL = {
    "b": C(None, None, "stop", lips="close", jaw=0.05),
    "p": C(None, None, "stop", aspirated=True, lips="close", jaw=0.05),
    "m": C(None, None, "nasal", voiced=True, lips="close", jaw=0.05),
    "f": C(None, None, "fricative", lips="labiodental", jaw=0.08),
    "d": C("alveolar", "tip", "stop", jaw=0.12),
    "t": C("alveolar", "tip", "stop", aspirated=True, jaw=0.12),
    "n": C("alveolar", "tip", "nasal", voiced=True, jaw=0.12),
    "l": C("alveolar", "tip", "lateral", voiced=True, jaw=0.15),
    "g": C("velar", "back", "stop", jaw=0.18),
    "k": C("velar", "back", "stop", aspirated=True, jaw=0.18),
    "h": C("velar", "back", "fricative", jaw=0.20, gap=1.0),
    "j": C("alveolopalatal", "blade", "affricate", jaw=0.06),
    "q": C("alveolopalatal", "blade", "affricate", aspirated=True, jaw=0.06),
    "x": C("alveolopalatal", "blade", "fricative", jaw=0.06, gap=1.0),
    "zh": C("postalveolar", "tip", "affricate", jaw=0.08),
    "ch": C("postalveolar", "tip", "affricate", aspirated=True, jaw=0.08),
    "sh": C("postalveolar", "tip", "fricative", jaw=0.08, gap=1.0),
    "r": C("postalveolar", "tip", "approximant", voiced=True, jaw=0.10, gap=2.5),
    "z": C("dental", "blade", "affricate", jaw=0.05),
    "c": C("dental", "blade", "affricate", aspirated=True, jaw=0.05),
    "s": C("dental", "blade", "fricative", jaw=0.05, gap=1.0),
}
CODA = {"n": C("alveolar", "tip", "nasal", voiced=True, jaw=0.15), "ng": C("velar", "back", "nasal", voiced=True)}


def consonant_pose(g: Gesture, base: V.Pose) -> V.Pose:
    p = replace(base)
    if g.jaw is not None:
        p = replace(p, jawOpen=g.jaw)
    if g.lips == "close":
        p = replace(p, lipRound=min(p.lipRound, 0.3), lipSpread=0.05)
    if g.lips == "labiodental":
        p = replace(p, lipRound=0.0, lipSpread=0.25)
    if g.manner == "nasal":
        p = replace(p, velum=1.0)
    if g.place in ("postalveolar",):  # Taiwan: the tip lifts, but less than a Beijing retroflex
        p = replace(p, tongueTip=max(p.tongueTip, 0.35))
    if g.place == "alveolopalatal":  # tip down behind the lower teeth, the body forward and high
        p = replace(p, tongueTip=0.0, tongueBack=min(p.tongueBack, 0.1), tongueHeight=max(p.tongueHeight, 0.85))
    if g.place == "velar":
        p = replace(p, tongueBack=max(p.tongueBack, 0.85), tongueHeight=max(p.tongueHeight, 0.8))
    return p


def outline_for(p: V.Pose, g: Gesture | None) -> np.ndarray:
    t = V.tongue(p)
    if g is None or g.place is None:
        return t
    gap = g.gap if g.manner in ("fricative", "approximant") else 0.0
    return constrict(t, p, g.place, g.part, gap)


# ---- Syllables: the clips --------------------------------------------------------------------------------------
@dataclass
class Key:
    """One target in a clip: a pose (and its tongue outline), held for `hold` ms after a `move` ms transition."""
    name: str
    pose: V.Pose
    gesture: Gesture | None
    move: float
    hold: float
    air: str  # none, build, burst, aspirate, frication, voice, nasal, lateral
    voiced: bool


@dataclass
class Clip:
    label: str  # pinyin
    hanzi: str
    keys: list[Key] = field(default_factory=list)


def finals_keys(final: str) -> list[tuple[str, float, float]]:
    """A final as vowel targets with move/hold times (ms)."""
    v = 320
    plan = {
        "a": [("a", 120, v)], "o": [("o", 120, v)], "e": [("e", 120, v)], "i": [("i", 120, v)],
        "u": [("u", 120, v)], "ü": [("ü", 120, v)], "er": [("er", 140, v)],
        "ai": [("a_front", 120, 140), ("I", 200, 120)], "ei": [("ê", 120, 140), ("I", 200, 120)],
        "ao": [("a_back", 120, 140), ("U", 220, 120)], "ou": [("o_back", 120, 140), ("U", 200, 120)],
        "an": [("a_front", 120, 200), ("-n", 140, 160)], "en": [("schwa", 120, 200), ("-n", 140, 160)],
        "ang": [("a_back", 120, 200), ("-ng", 160, 160)], "eng": [("schwa", 120, 200), ("-ng", 160, 160)],
        "ong": [("o_back", 120, 200), ("-ng", 160, 160)],
        "ia": [("i", 100, 60), ("a", 160, 260)], "ie": [("i", 100, 60), ("ê", 140, 260)],
        "iao": [("i", 100, 60), ("a_back", 160, 120), ("U", 200, 120)], "iu": [("i", 100, 60), ("o_back", 150, 100),
                                                                                ("U", 180, 120)],
        "ian": [("i", 100, 60), ("ê", 150, 160), ("-n", 140, 160)], "in": [("i", 120, 220), ("-n", 140, 160)],
        "iang": [("i", 100, 60), ("a_back", 160, 180), ("-ng", 160, 160)], "ing": [("i", 120, 220), ("-ng", 180, 160)],
        "iong": [("ü", 100, 60), ("o_back", 160, 160), ("-ng", 160, 160)],
        "ua": [("u", 100, 60), ("a", 160, 260)], "uo": [("u", 100, 60), ("o", 140, 260)],
        "uai": [("u", 100, 60), ("a_front", 150, 120), ("I", 200, 120)], "ui": [("u", 100, 60), ("ê", 150, 100),
                                                                                 ("I", 180, 140)],
        "uan": [("u", 100, 60), ("a_front", 150, 160), ("-n", 140, 160)], "un": [("u", 100, 80), ("schwa", 140, 120),
                                                                                  ("-n", 140, 160)],
        "uang": [("u", 100, 60), ("a_back", 160, 180), ("-ng", 160, 160)],
        "üe": [("ü", 100, 60), ("ê", 150, 260)], "üan": [("ü", 100, 60), ("ê", 150, 160), ("-n", 140, 160)],
        "ün": [("ü", 120, 200), ("-n", 140, 160)],
    }
    return plan[final]


# The apical vowel after z c s (and zh ch sh r): the tongue stays where the consonant was, a little more open, voiced.
APICAL = {"z": "dental", "c": "dental", "s": "dental", "zh": "postalveolar", "ch": "postalveolar", "sh": "postalveolar",
          "r": "postalveolar"}

# The syllables taught for each initial (the 注音 / pinyin chart's reading vowel) and every final on its own.
INITIAL_SYLLABLE = {"b": ("o", "波"), "p": ("o", "坡"), "m": ("o", "摸"), "f": ("o", "佛"), "d": ("e", "得"),
                    "t": ("e", "特"), "n": ("e", "訥"), "l": ("e", "勒"), "g": ("e", "哥"), "k": ("e", "科"),
                    "h": ("e", "喝"), "j": ("i", "基"), "q": ("i", "欺"), "x": ("i", "希"), "zh": ("-i", "知"),
                    "ch": ("-i", "吃"), "sh": ("-i", "詩"), "r": ("-i", "日"), "z": ("-i", "資"), "c": ("-i", "雌"),
                    "s": ("-i", "思")}
FINAL_HANZI = {"a": "啊", "o": "喔", "e": "鵝", "i": "衣", "u": "烏", "ü": "迂", "er": "兒", "ai": "哀", "ei": "欸",
               "ao": "熬", "ou": "歐", "an": "安", "en": "恩", "ang": "昂", "eng": "鞥", "ong": "翁", "ia": "呀",
               "ie": "耶", "iao": "腰", "iu": "憂", "ian": "煙", "in": "因", "iang": "央", "ing": "英", "iong": "雍",
               "ua": "蛙", "uo": "窩", "uai": "歪", "ui": "威", "uan": "彎", "un": "溫", "uang": "汪", "ueng": "翁",
               "üe": "約", "üan": "冤", "ün": "暈"}


def vowel_key(name: str, move: float, hold: float, prev: V.Pose) -> Key:
    if name in ("-n", "-ng"):
        g = CODA[name[1:]]
        pose = consonant_pose(g, prev)
        return Key(name, pose, g, move, hold, "nasal", True)
    return Key(name, VOWEL[name], None, move, hold, "voice", True)


def consonant_keys(ini: str, vowel_pose: V.Pose) -> list[Key]:
    g = INITIAL[ini]
    pose = consonant_pose(g, vowel_pose)
    rest = VOWEL["rest"]
    keys = [Key("rest", rest, None, 0, 200, "none", False)]
    if g.manner in ("stop", "affricate"):
        keys.append(Key(ini, pose, g, 140, 110, "build", False))  # closure: the air builds behind it
        if g.manner == "stop":
            keys.append(Key(ini + "·burst", pose, g, 0, 25, "burst", False))
        else:  # the stop opens into the fricative
            fric = replace(g, manner="fricative", gap=1.0)
            keys.append(Key(ini + "·fric", pose, fric, 30, 80 if not g.aspirated else 130, "frication", False))
        if g.aspirated:
            keys.append(Key(ini + "·asp", vowel_pose, None, 60, 70, "aspirate", False))
    elif g.manner == "fricative":
        keys.append(Key(ini, pose, g, 140, 170, "frication", False))
    elif g.manner == "nasal":
        keys.append(Key(ini, pose, g, 140, 120, "nasal", True))
    elif g.manner == "lateral":
        keys.append(Key(ini, pose, g, 140, 90, "lateral", True))
    elif g.manner == "approximant":
        keys.append(Key(ini, pose, g, 140, 120, "voice", True))
    return keys


def clips() -> list[Clip]:
    out = []
    for ini, (fin, hz) in INITIAL_SYLLABLE.items():
        if fin == "-i":  # zhi chi shi ri zi ci si: hold the consonant's place, opened to ≈ 2.5 mm, voiced
            g = INITIAL[ini]
            base = VOWEL["i"] if APICAL[ini] == "dental" else VOWEL["schwa"]
            vpose = consonant_pose(g, base)
            vg = replace(g, manner="approximant", gap=2.6 if APICAL[ini] == "dental" else 3.0, voiced=True)
            vkeys = [Key("-i", vpose, vg, 120, 320, "voice", True)]
        else:
            vkeys = [vowel_key(n, m, h, VOWEL[n]) for n, m, h in finals_keys(fin)]
        c = Clip(ini + ("i" if fin == "-i" else fin), hz)
        c.keys = consonant_keys(ini, vkeys[0].pose) + vkeys + [Key("rest", VOWEL["rest"], None, 220, 160, "none",
                                                                     False)]
        out.append(c)
    for fin, hz in FINAL_HANZI.items():
        if fin == "ueng":
            continue
        c = Clip(fin, hz)
        prev = VOWEL["rest"]
        ks = [Key("rest", prev, None, 0, 200, "none", False)]
        for n, m, h in finals_keys(fin):
            k = vowel_key(n, m, h, prev)
            ks.append(k)
            prev = k.pose
        c.keys = ks + [Key("rest", VOWEL["rest"], None, 220, 160, "none", False)]
        out.append(c)
    return out


if __name__ == "__main__":
    for ini, g in INITIAL.items():
        if g.place is None:
            print(f"{ini:3s} lips: {g.lips}")
            continue
        base = VOWEL["e"]
        p = consonant_pose(g, base)
        t = outline_for(p, g)
        want = g.gap if g.manner in ("fricative", "approximant") else 0.0
        print(f"{ini:3s} {g.place:15s} {g.part:6s} gap {gap_at(t, p, g.place):4.1f} mm (want {want})  "
              f"area {V.area(t) / V.REST_TONGUE_AREA:4.2f}× rest")
    print(len(clips()), "clips")
