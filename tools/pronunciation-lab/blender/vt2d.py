"""The mouth at the midline, in mm (y front–back, more negative = further forward; z up), as outlines that move with
the same 0…1 numbers the app's `ArticulatorPose` uses (jawOpen, lipRound, lipSpread, tongueHeight, tongueBack,
tongueTip, velum). `mouth3d` builds the 3D mouth from these midlines.

The fixed parts are measured from BodyParts3D (CC BY 4.0; one adult's CT/MRI), cut at x = 0: the hard palate, the
jaw's joint and the tongue's place between the incisors and the hyoid. The tongue, lips and soft palate are drawn onto
that skeleton with textbook dimensions:
- jaw: rotates about a point just under the condyle; 20 mm between the incisors at jawOpen 1 (speech uses 2–18 mm).
- tongue: incompressible — every pose keeps the midline area within ±5 % of rest (`keep_volume`); its dorsum is a
  bilinear blend of four corner shapes (high-front [i], high-back [u], low-front, low-back [ɑ]) in the jaw's frame,
  and the front of the tongue rides on the jaw (weight 1 at the tip, 0.35 at the root). `check()` prints the
  narrowest gaps: [i] ≈ 4.4 mm to the hard palate, [u] ≈ 5.4 mm to the soft palate, [a] ≈ 15 mm with the jaw open.
- lips: rounding pushes them forward up to 6 mm and narrows the opening; spreading pulls them back up to 2.6 mm.
- soft palate: raised for oral sounds (sloping 12° down from the hard palate), swung down for nasals (velum 1).

Every polygon has a fixed number of points in a fixed order, so poses can become morph targets of one mesh.
"""
from __future__ import annotations

import math
from dataclasses import dataclass

import numpy as np

# ---- Fixed anatomy (BodyParts3D midline, mm) ----------------------------------------------------------------------
JAW_CENTER = np.array([-96.0, 1500.0])  # the opening's centre of rotation, just under the condyle
JAW_MAX_DEG = 11.8  # 20 mm at the lower incisor's edge (radius ≈ 98 mm)
JAW_SLIDE = 2.0  # mm forward at full opening (the condyle glides)

# Palate's oral surface, front (behind the upper incisors) to the posterior nasal spine.
PALATE = np.array([[-180.6, 1462.6], [-179.3, 1466.0], [-176.0, 1468.6], [-172.0, 1470.4], [-166.0, 1472.3],
                   [-160.0, 1473.9], [-152.0, 1474.6], [-144.0, 1475.4], [-136.0, 1475.6], [-128.5, 1475.8]])
PNS = np.array([-128.5, 1477.0])
GENIAL = np.array([-159.6, 1429.0])  # the inner face of the chin bone, where genioglossus starts


# The posterior pharyngeal wall (airway side), skull base to below the larynx (for the tongue-root gap check).
PHARYNX_WALL = np.array([[-118.0, 1496.0], [-108.0, 1497.0], [-101.0, 1494.0], [-100.0, 1486.0], [-100.2, 1478.0],
                         [-99.6, 1470.0], [-97.6, 1460.0], [-95.6, 1450.0], [-94.8, 1440.0], [-95.0, 1430.0],
                         [-95.6, 1420.0], [-96.4, 1410.0], [-97.0, 1400.0], [-96.8, 1390.0], [-96.6, 1380.0],
                         [-96.4, 1365.0]])


# ---- Helpers ------------------------------------------------------------------------------------------------------
def rotate(p: np.ndarray, center: np.ndarray, deg: float) -> np.ndarray:
    """Counter-clockwise in (y, z): positive opens the jaw (the chin goes down and back)."""
    a = math.radians(deg)
    c, s = math.cos(a), math.sin(a)
    d = np.atleast_2d(p) - center
    out = np.stack([d[:, 0] * c - d[:, 1] * s, d[:, 0] * s + d[:, 1] * c], axis=1) + center
    return out if np.ndim(p) == 2 else out[0]


def catmull_rom(ctrl: np.ndarray, n: int) -> np.ndarray:
    """n points evenly along a centripetal Catmull–Rom spline through the control points (ends included)."""
    pts = np.vstack([2 * ctrl[0] - ctrl[1], ctrl, 2 * ctrl[-1] - ctrl[-2]])
    dense = []
    for i in range(1, len(pts) - 2):
        p0, p1, p2, p3 = pts[i - 1], pts[i], pts[i + 1], pts[i + 2]
        t0 = 0.0
        t1 = t0 + max(np.linalg.norm(p1 - p0), 1e-6) ** 0.5
        t2 = t1 + max(np.linalg.norm(p2 - p1), 1e-6) ** 0.5
        t3 = t2 + max(np.linalg.norm(p3 - p2), 1e-6) ** 0.5
        for t in np.linspace(t1, t2, 24, endpoint=False):
            a1 = (t1 - t) / (t1 - t0) * p0 + (t - t0) / (t1 - t0) * p1
            a2 = (t2 - t) / (t2 - t1) * p1 + (t - t1) / (t2 - t1) * p2
            a3 = (t3 - t) / (t3 - t2) * p2 + (t - t2) / (t3 - t2) * p3
            b1 = (t2 - t) / (t2 - t0) * a1 + (t - t0) / (t2 - t0) * a2
            b2 = (t3 - t) / (t3 - t1) * a2 + (t - t1) / (t3 - t1) * a3
            dense.append((t2 - t) / (t2 - t1) * b1 + (t - t1) / (t2 - t1) * b2)
    dense.append(ctrl[-1])
    return resample(np.array(dense), n)


def resample(line: np.ndarray, n: int) -> np.ndarray:
    seg = np.linalg.norm(np.diff(line, axis=0), axis=1)
    s = np.concatenate([[0], np.cumsum(seg)])
    t = np.linspace(0, s[-1], n)
    return np.stack([np.interp(t, s, line[:, 0]), np.interp(t, s, line[:, 1])], axis=1)


def area(poly: np.ndarray) -> float:
    x, y = poly[:, 0], poly[:, 1]
    return 0.5 * abs(np.dot(x, np.roll(y, -1)) - np.dot(y, np.roll(x, -1)))


# ---- The pose ------------------------------------------------------------------------------------------------------
@dataclass
class Pose:
    jawOpen: float = 0.3
    lipRound: float = 0.2
    lipSpread: float = 0.2
    tongueHeight: float = 0.5
    tongueBack: float = 0.4
    tongueTip: float = 0.1
    velum: float = 0.0


# The tongue's dorsum, tip → root, in the jaw-closed frame (12 control points each). The tip rests behind the lower
# incisors; the root ends at the vallecula above the hyoid. Corner shapes follow midsagittal MRI/ultrasound tracings of
# point vowels (e.g. Story, Titze & Hoffman 1996; Lee & Zee 2003 for Standard Chinese [i y u a ɤ]): [i] a 3–4 mm channel
# along the hard palate with the root forward (wide pharynx); [u] the back of the tongue up to the soft palate
# (≈ 5 mm) and the front low; low-back [ɑ] the root pulled into the lower pharynx (≈ 8 mm from the wall); low-front
# a flat low dorsum. Mid vowels ([e]=ɤ, [o]) come out of the blend.
CORNERS = {
    "high_front": np.array([[-173.5, 1452.0], [-171.2, 1458.4], [-165.4, 1465.6], [-157.4, 1470.6], [-149.4, 1472.8],
                            [-141.4, 1473.2], [-133.4, 1471.6], [-126.6, 1467.0], [-121.8, 1459.0], [-120.4, 1449.4],
                            [-119.8, 1440.0], [-116.0, 1431.8]]),
    "high_back": np.array([[-167.0, 1447.0], [-163.0, 1450.4], [-156.6, 1453.8], [-149.2, 1458.0], [-141.4, 1464.6],
                           [-133.6, 1470.4], [-125.6, 1473.0], [-118.0, 1471.4], [-112.2, 1464.8], [-108.6, 1453.6],
                           [-107.8, 1441.6], [-109.6, 1431.2]]),
    "low_front": np.array([[-172.0, 1450.5], [-168.5, 1455.6], [-161.5, 1460.2], [-153.5, 1462.6], [-145.5, 1463.2],
                           [-137.5, 1462.6], [-129.5, 1460.6], [-122.5, 1456.4], [-117.5, 1450.0], [-115.4, 1442.0],
                           [-114.8, 1435.4], [-114.2, 1431.4]]),
    "low_back": np.array([[-168.5, 1448.4], [-164.5, 1452.4], [-157.5, 1456.0], [-149.5, 1458.4], [-141.5, 1459.4],
                          [-133.5, 1459.0], [-125.5, 1457.0], [-117.5, 1453.0], [-110.0, 1447.0], [-104.6, 1440.0],
                          [-103.4, 1433.6], [-106.5, 1428.4]]),
}
# Retroflex / apical: the tip and blade lift toward the post-alveolar ridge (zh ch sh r), added on top.
TIP_UP = np.array([[1.5, 13.5], [1.0, 11.0], [0.3, 5.0], [0, 1.6], [0, 0.3], [0, 0], [0, 0], [0, 0], [0, 0], [0, 0],
                   [0, 0], [0, 0]])

N_DORSUM = 48
N_BASE = 24
N_LIP = 28
N_VELUM = 32


def tongue(p: Pose) -> np.ndarray:
    """Closed outline, tip → dorsum → root → floor (genioglossus) → under the tongue → back to the tip."""
    h, b = p.tongueHeight, p.tongueBack
    ctrl = ((1 - h) * (1 - b) * CORNERS["low_front"] + (1 - h) * b * CORNERS["low_back"]
            + h * (1 - b) * CORNERS["high_front"] + h * b * CORNERS["high_back"] + p.tongueTip * TIP_UP)
    dorsum = catmull_rom(ctrl, N_DORSUM)
    root = dorsum[-1]
    floor_ctrl = np.array([root, [-117.0, 1430.4], [-122.0, 1433.0], [-133.0, 1429.0], [-146.0, 1427.4],
                           [-155.0, 1428.0], GENIAL + [-1.2, 2.0]])
    tip = dorsum[0]
    under = GENIAL + [-1.2, 2.0] + np.array([[-2.5, 5.5], [-5.0, 11.0], [-7.0, 15.5]])
    under = under + np.linspace(0.1, 0.85, 3)[:, None] * ((tip - [-171.5, 1450.0]))  # follow the tip up
    base = catmull_rom(np.vstack([floor_ctrl, under, tip]), N_BASE + 2)[1:-1]
    outline = np.vstack([dorsum, base])
    w = np.clip((outline[:, 0] - (-110.0)) / (-170.0 - (-110.0)), 0, 1) * 0.65 + 0.35
    return keep_volume(ride_jaw(outline, p, w))


REST_TONGUE_AREA = None  # set on first use: the rest pose's midline area
AREA_BAND = 0.05  # the midline area may differ ±5 % (the tongue bunches and grooves sideways); beyond that it is pushed


def keep_volume(outline: np.ndarray) -> np.ndarray:
    """The tongue is muscle and water: its volume does not change. Move the dorsum along its normal until the midline
    area is back inside ±5 % of rest (the floor stays where the muscles attach)."""
    global REST_TONGUE_AREA
    if REST_TONGUE_AREA is None:
        return outline
    a = area(outline)
    target = min(max(a, REST_TONGUE_AREA * (1 - AREA_BAND)), REST_TONGUE_AREA * (1 + AREA_BAND))
    if abs(a - target) < 1e-6:
        return outline
    d = outline[:N_DORSUM]
    tangent = np.gradient(d, axis=0)
    normal = np.stack([-tangent[:, 1], tangent[:, 0]], axis=1)  # outward (up) for a dorsum running tip → root
    normal /= np.linalg.norm(normal, axis=1, keepdims=True)
    fade = np.sin(np.linspace(0, np.pi, N_DORSUM)) ** 0.5  # the tip and the root's end stay put
    out = outline.copy()
    for _ in range(3):  # area is nearly linear in the offset: a few Newton steps
        trial = out.copy()
        trial[:N_DORSUM] += normal * fade[:, None]
        slope = area(trial) - area(out)
        delta = (target - area(out)) / slope
        out[:N_DORSUM] += normal * fade[:, None] * delta
    return out


def jaw_angle(p: Pose) -> float:
    return p.jawOpen * JAW_MAX_DEG


def ride_jaw(pts: np.ndarray, p: Pose, weight) -> np.ndarray:
    """Move points with the jaw (weight 1: fully; 0: not at all)."""
    w = np.broadcast_to(np.asarray(weight, float), (len(pts),))
    out = pts.copy()
    for i, wi in enumerate(w):
        if wi:
            out[i] = rotate(pts[i], JAW_CENTER, jaw_angle(p) * wi) + [-JAW_SLIDE * p.jawOpen * wi, 0]
    return out


# Incisors (crown: labial cervical → edge → lingual cervical), at rest, closed: 2 mm overbite and overjet.
UPPER_INCISOR = np.array([[-181.0, 1462.6], [-181.8, 1458.0], [-182.4, 1454.0], [-182.6, 1451.8], [-182.1, 1451.2],
                          [-180.6, 1452.6], [-178.9, 1456.0], [-178.0, 1459.4], [-177.8, 1462.4]])
LOWER_INCISOR = np.array([[-174.4, 1446.6], [-176.2, 1449.6], [-177.9, 1452.2], [-179.0, 1453.6], [-178.6, 1454.1],
                          [-177.2, 1453.0], [-175.2, 1450.4], [-173.2, 1447.8], [-171.6, 1446.2]])


def upper_incisor(p: Pose) -> np.ndarray:
    return UPPER_INCISOR.copy()


def lower_incisor(p: Pose) -> np.ndarray:
    return ride_jaw(LOWER_INCISOR, p, 1.0)


# Lips at rest. Each control point: (y, z, free, inner) — free 0 at the lip's base … 1 at its edge; inner 1 where it
# lies on the teeth or gum (it does not slide back through them when the lips spread).
UPPER_LIP = np.array([
    [-193.3, 1476.0, 0.00, 0], [-191.8, 1474.0, 0.08, 0], [-191.2, 1472.0, 0.15, 0], [-190.9, 1468.0, 0.30, 0],
    [-191.3, 1464.0, 0.45, 0], [-190.0, 1460.0, 0.60, 0], [-187.8, 1458.0, 0.68, 0], [-187.7, 1454.0, 0.82, 0],
    [-187.4, 1450.0, 0.94, 0], [-186.4, 1447.6, 1.00, 0], [-185.0, 1446.6, 1.00, 0], [-183.6, 1446.8, 1.00, 0.3],
    [-182.9, 1448.6, 0.90, 1], [-182.8, 1452.0, 0.75, 1], [-182.5, 1456.0, 0.55, 1], [-181.9, 1461.0, 0.35, 1],
    [-181.6, 1465.0, 0.22, 1], [-181.2, 1469.0, 0.12, 1], [-181.0, 1473.0, 0.05, 1], [-182.4, 1476.6, 0.00, 1],
    [-187.6, 1477.6, 0.00, 0]])
LOWER_LIP = np.array([  # lip edge → outer skin down to under the chin → bone → inner side up the gum and incisor
    [-183.2, 1447.0, 1.00, 0.3], [-184.6, 1446.4, 1.00, 0], [-184.9, 1444.0, 0.92, 0], [-183.5, 1442.0, 0.80, 0],
    [-182.7, 1440.0, 0.68, 0], [-182.0, 1438.0, 0.55, 0], [-180.9, 1436.0, 0.42, 0], [-182.4, 1432.0, 0.25, 0],
    [-184.7, 1430.0, 0.12, 0], [-184.9, 1426.0, 0.05, 0], [-184.0, 1422.0, 0.00, 0], [-183.3, 1420.0, 0.00, 0],
    [-180.3, 1416.0, 0.00, 0], [-177.5, 1414.0, 0.00, 0], [-172.7, 1412.0, 0.00, 0], [-166.0, 1410.6, 0.00, 0],
    [-166.0, 1422.3, 0.00, 1], [-170.5, 1424.5, 0.00, 1], [-172.4, 1428.0, 0.05, 1], [-171.4, 1434.8, 0.15, 1],
    [-171.2, 1438.4, 0.25, 1], [-172.6, 1442.2, 0.45, 1], [-174.4, 1444.8, 0.65, 1], [-175.4, 1447.2, 0.85, 1],
    [-177.4, 1448.2, 0.95, 0.5]])


def _lip(rest: np.ndarray, p: Pose, upper: bool) -> np.ndarray:
    y, z, free, inner = rest[:, 0], rest[:, 1], rest[:, 2], rest[:, 3]
    f = free ** 1.3
    sign = -1.0 if upper else 1.0  # toward the mouth's opening: down for the upper lip, up for the lower
    dy = -6.0 * p.lipRound * f + 2.6 * p.lipSpread * f * (1 - inner)  # rounding forward, spreading back
    dz = sign * (1.4 * p.lipRound - 0.9 * p.lipSpread) * f  # rounding makes the lips longer, spreading thinner
    pout = np.where(free > 0.9, 1.2 * p.lipRound, 0.0)  # the edge curls outward when rounded
    ctrl = np.stack([y + dy - pout, z + dz + sign * 0.3 * pout], axis=1)
    return catmull_rom(np.vstack([ctrl, ctrl[:1]]), N_LIP + 1)[:-1]


def upper_lip(p: Pose) -> np.ndarray:
    return _lip(UPPER_LIP, p, upper=True)


def lower_lip(p: Pose) -> np.ndarray:
    """The lower lip and the chin's soft tissue, riding the jaw."""
    return ride_jaw(_lip(LOWER_LIP, p, upper=False), p, 1.0)


def velum(p: Pose) -> np.ndarray:
    """Soft palate, PNS → nasal side → the uvula → oral side → back to the PNS."""
    nasal = np.array([[-128.5, 1477.4], [-121.0, 1480.6], [-113.0, 1481.8], [-106.0, 1480.6], [-101.0, 1476.4]])
    uvula = np.array([[-99.8, 1471.0], [-101.4, 1467.6], [-104.0, 1468.2]])
    oral = np.array([[-111.0, 1470.8], [-119.0, 1473.4], [-128.5, 1475.4]])
    pts = catmull_rom(np.vstack([nasal, uvula, oral]), N_VELUM)
    # Lowering: the velum swings down about the PNS and lengthens a little toward the tongue. Raised for oral sounds
    # it still slopes down a little from the hard palate (12°), as in midsagittal MRI of vowels.
    tilt = -12.0 - 30.0 * p.velum
    pts = rotate(pts, PNS, tilt)
    d = pts - PNS
    reach = np.clip(np.linalg.norm(d, axis=1) / 30.0, 0, 1)
    return pts + (d * 0.10 * p.velum) * reach[:, None]


def mandible(p: Pose, symphysis: np.ndarray) -> np.ndarray:
    return ride_jaw(symphysis, p, 1.0)


def shapes(p: Pose) -> dict[str, np.ndarray]:
    return {"tongue": tongue(p), "upper_lip": upper_lip(p), "lower_lip": lower_lip(p), "velum": velum(p),
            "upper_incisor": upper_incisor(p), "lower_incisor": lower_incisor(p)}


# Textbook poses (the app's `ArticulatorPose.textbook`), for checks and pictures.
VOWELS = {
    "rest": Pose(jawOpen=0.1, lipRound=0.1, lipSpread=0.1, tongueHeight=0.55, tongueBack=0.45),
    "a": Pose(jawOpen=0.85, tongueHeight=0.1, tongueBack=0.55, lipRound=0.05, lipSpread=0.3),
    "o": Pose(jawOpen=0.45, tongueHeight=0.45, tongueBack=0.9, lipRound=0.75, lipSpread=0.0),
    "e": Pose(jawOpen=0.45, tongueHeight=0.45, tongueBack=0.7, lipRound=0.05, lipSpread=0.3),
    "i": Pose(jawOpen=0.12, tongueHeight=0.95, tongueBack=0.05, lipRound=0.0, lipSpread=0.8),
    # u: the back of the tongue ≈ 4.4 mm from the soft palate's oral side, like i's gap at the hard palate (MRI area
    # functions give the two vowels similar narrowest areas). It was 0.9 (1.5 mm, nearly a fricative) while `check`
    # measured the gap to the velum's nasal side by mistake (fixed 2026-11-30).
    "u": Pose(jawOpen=0.15, tongueHeight=0.68, tongueBack=0.95, lipRound=0.95, lipSpread=0.0),
    "ü": Pose(jawOpen=0.12, tongueHeight=0.92, tongueBack=0.08, lipRound=0.85, lipSpread=0.0),
    "sh": Pose(jawOpen=0.15, tongueHeight=0.7, tongueBack=0.3, tongueTip=0.85, lipRound=0.3),
    "ng": Pose(jawOpen=0.2, tongueHeight=0.85, tongueBack=0.9, velum=1.0),
}


def _set_rest_area():
    global REST_TONGUE_AREA
    REST_TONGUE_AREA = None
    REST_TONGUE_AREA = area(tongue(VOWELS["rest"]))


def check() -> dict:
    """Numbers to keep the model honest: tongue area against rest, the narrowest gaps, the incisor opening."""
    from shapely.geometry import LineString, Polygon

    rest_area = area(tongue(VOWELS["rest"]))
    wall = LineString(PHARYNX_WALL)
    out = {}
    for name, p in VOWELS.items():
        t = tongue(p)
        poly = Polygon(t)
        li, ui = lower_incisor(p), upper_incisor(p)
        vel = velum(p)
        k = int(np.argmin(vel[:, 1]))  # the uvula's tip: the oral side runs from here back to the PNS
        roof = LineString(np.vstack([PALATE, vel[k:][::-1]]))
        out[name] = {
            "tongue_area_vs_rest": round(area(t) / rest_area, 3),
            "palate_gap_mm": round(poly.exterior.distance(roof), 1),
            "pharynx_gap_mm": round(poly.exterior.distance(wall), 1),
            "incisor_gap_mm": round(float(np.linalg.norm(li[3] - ui[3])), 1),
            "valid": poly.is_valid,
        }
    return out


_set_rest_area()


if __name__ == "__main__":
    import json

    print(json.dumps(check(), ensure_ascii=False, indent=1))
