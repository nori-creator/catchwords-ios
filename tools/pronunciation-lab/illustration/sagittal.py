"""The pronunciation illustration: the mouth and throat seen from the side, cut at the midline, drawn as a clean
medical-style picture from data (owner 2026-11-29: "ちゃんとリアルな口のイラスト図…発音の必要な位置とかをどのように
ユーザーが見やすくするか一から設計").

Shapes, all in mm in BodyParts3D's frame (y front–back with the face toward −y, z up):
- the head's profile and the mandible: BodyParts3D's real ones at the midline (`midline_data.json`, CC BY 4.0);
- the tongue, lips, soft palate, incisors and jaw: `vt2d`, the model driven by `ArticulatorPose` (tongue volume
  kept; corner shapes from midsagittal MRI/ultrasound of point vowels);
- the nose's passage, the epiglottis and the larynx: textbook outlines placed on that skeleton.
The air is left in the page's colour, so an open mouth reads as open. On top go the teaching layers: the part of the
tongue that does the work, the place it goes to, how the jaw and lips move, and the muscles that pull.

    python tools/pronunciation-lab/illustration/sagittal.py <out.html>   # a sheet of examples
"""
from __future__ import annotations

import json
import math
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "blender"))
import vt2d as V  # noqa: E402

DATA = json.load(open(HERE / "midline_data.json"))
MOUTH_Z = 1446.0
VIEW = (-216.0, 1362.0, -62.0, 1526.0)  # y0, z0, y1, z1 (mm)
K = 2.6  # px per mm

COL = {  # sRGB; the plate is a light island in both themes
    "plate": "#FBF8F5", "flesh": "#F2C6AE", "flesh2": "#E7AC90", "skin": "#C98468", "tongue": "#DD5F58",
    "tongue2": "#C24846", "tongue_hi": "#F39A8E", "lip": "#D45E5C", "velum": "#E38383", "bone": "#F8F0DE",
    "bone_line": "#D8C59F", "tooth": "#FFFFFF", "tooth_line": "#D2CABC", "root": "#F2E7D2", "mucosa": "#E89A8E",
    "concha": "#E9A897", "ink": "#3B2A26", "key": "#1E6BFF", "force": "#F29A1F", "compare": "#3B2A26",
}


# ---- geometry ---------------------------------------------------------------------------------------------------
def smoothstep(a, b, x):
    t = np.clip((np.asarray(x, float) - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def jaw_w(y, z):
    """How much a midline point turns with the jaw: the chin fully, the tongue's root 0.35, nothing behind the jaw's
    angle or at the bottom of the neck (as `face3d.jaw_weight`)."""
    ap = (0.35 + 0.65 * np.clip((np.asarray(y) + 110.0) / -60.0, 0, 1)) * smoothstep(-86.0, -104.0, y)
    return ap * smoothstep(1386.0, 1414.0, z)


# The lips' profile (the scanned face's lips are thin against the teeth; these follow typical soft-tissue depths:
# the upper lip's red ~12 mm in front of the incisor). (y, z, free): free 0 at the lip's base … 1 at its edge.
UPPER_LIP_PROFILE = np.array([[-193.3, 1476.0, 0.0], [-192.6, 1470.5, 0.15], [-193.0, 1464.5, 0.35],
                              [-194.8, 1458.6, 0.6], [-196.2, 1453.6, 0.8], [-195.4, 1449.4, 0.95],
                              [-191.6, 1446.8, 1.0], [-188.6, 1446.6, 1.0]])
LOWER_LIP_PROFILE = np.array([[-188.6, 1446.2, 1.0], [-192.4, 1445.4, 1.0], [-194.8, 1442.0, 0.9],
                              [-194.4, 1437.8, 0.7], [-190.6, 1434.2, 0.45], [-185.6, 1431.6, 0.2],
                              [-184.0, 1429.0, 0.05], [-184.8, 1425.6, 0.0]])


def lip_profile(p: V.Pose, upper: bool) -> np.ndarray:
    prof = UPPER_LIP_PROFILE if upper else LOWER_LIP_PROFILE
    y, z, free = prof[:, 0], prof[:, 1], prof[:, 2]
    f = free ** 1.2
    dy = -6.0 * p.lipRound * f + 2.6 * p.lipSpread * f
    dz = (-1.0 if upper else 1.0) * (1.4 * p.lipRound - 0.9 * p.lipSpread) * f
    pts = np.stack([y + dy, z + dz], axis=1)
    pts = V.catmull_rom(pts, 26)
    return pts if upper else V.ride_jaw(pts, p, 1.0)


def head(p: V.Pose) -> np.ndarray:
    """The real profile with the lips redrawn; the part below the lips (lower lip, chin, under the chin) turns with
    the jaw."""
    h = np.array(DATA["head"])
    front = h[:, 0] < -150
    lower = front & (h[:, 1] < MOUTH_Z - 0.3) | (~front & (h[:, 1] < 1430) & (h[:, 0] < -110))
    w = np.where(lower, jaw_w(h[:, 0], h[:, 1]), 0.0)
    moved = V.ride_jaw(h, p, w)
    # replace the lips' stretch of the outline (subnasale z 1476 … chin z 1425.6)
    lips = front & (h[:, 1] < 1476.0) & (h[:, 1] > 1425.6)
    idx = np.where(lips)[0]
    if len(idx) == 0:
        return moved
    # the outline runs one way round: find whether the lips' points go down (upper first) or up
    up, lo = lip_profile(p, True), lip_profile(p, False)
    seq = np.vstack([up, lo]) if h[idx[0], 1] > h[idx[-1], 1] else np.vstack([lo[::-1], up[::-1]])
    return np.vstack([moved[:idx[0]], seq, moved[idx[-1] + 1:]])
def mandible(p):
    return V.ride_jaw(np.array(DATA["mandible"]), p, 1.0)


def hyoid(p):
    return V.ride_jaw(np.array(DATA["hyoid"]), p, 0.3)


def tooth(crown: np.ndarray, root_dir: np.ndarray, length: float, upper: bool) -> np.ndarray:
    """Crown (labial cervical → edge → lingual cervical) plus a tapering root into the bone."""
    lab, ling = crown[0], crown[-1]
    mid = 0.5 * (lab + ling)
    apex = mid + root_dir / np.linalg.norm(root_dir) * length
    root = np.array([lab, lab + 0.45 * (apex - lab) + 0.2 * (ling - lab), apex, ling + 0.45 * (apex - ling) + 0.2 * (lab - ling), ling])
    return np.vstack([root[::-1][:-1], crown])  # ling → apex → lab, then the crown back to ling


def upper_tooth():
    c = V.UPPER_INCISOR
    return tooth(c, np.array([0.8, 1.0]), 14.0, True)


def lower_tooth(p):
    c = V.LOWER_INCISOR
    return V.ride_jaw(tooth(c, np.array([0.55, -1.0]), 12.5, False), p, 1.0)


def palate_bone():
    """The hard palate's bone: above the oral mucosa (1.8 mm), up to the nose's floor, and down around the incisor's
    root at the front (the alveolar process)."""
    oral = V.PALATE.copy()
    oral[:, 1] += 1.8
    nasal = V.PALATE[::-1].copy()
    nasal[:, 1] += 6.0
    front = np.array([[-182.6, 1463.6], [-183.4, 1470.0], [-182.0, 1478.5], [-178.0, 1481.5]])
    return np.vstack([oral[2:], [[-128.5, 1480.0]], nasal[:-2], front[::-1][:-1], front[:1] * 0 + [-179.0, 1465.0]])


def upper_gum():
    """Gum and palatal mucosa: from the lip's fold behind the incisor along the palate to the posterior nasal spine."""
    top = V.PALATE.copy()
    top[:, 1] += 1.9
    return np.vstack([[[-182.4, 1462.6], [-181.0, 1466.0]], top[1:], V.PALATE[::-1], [[-177.6, 1462.3]]])


def lower_gum(p):
    g = np.array([[-174.6, 1446.4], [-176.2, 1443.0], [-176.0, 1438.0], [-172.0, 1434.0], [-166.5, 1436.0],
                  [-168.6, 1441.0], [-171.4, 1446.0]])
    return V.ride_jaw(g, p, 1.0)


def airway(p):
    """The air in the mouth and the throat (painted in the page's colour): between the lips, under the palate and the
    soft palate, behind them in the pharynx down to the windpipe, and forward along the floor of the mouth (the
    tongue is drawn over it). The floor and the lower lip ride the jaw."""
    up_edge = lip_profile(p, True)[-1]
    lo_edge = lip_profile(p, False)[0]
    top = [(-240.0, up_edge[1]), (up_edge[0] + 0.5, up_edge[1]), (-184.6, 1448.6), (-182.6, 1451.6),
           (-178.6, 1454.6), (-178.0, 1459.4), (-177.8, 1462.4)]
    top += [tuple(q) for q in V.PALATE[1:]]
    top += [(-121.0, 1480.5), (-114.0, 1488.0), (-108.0, 1496.0)]
    top += [tuple(q) for q in V.PHARYNX_WALL[2:]]
    top += [(-96.0, 1350.0), (-124.0, 1350.0)]
    larynx = [(-124.0, 1380.0), (-125.0, 1392.0), (-122.0, 1404.0), (-118.0, 1414.0), (-113.0, 1424.0), (-111.0, 1429.5)]
    floor = np.array([[-118.0, 1431.0], [-133.0, 1429.0], [-146.0, 1427.4], [-155.0, 1428.0], [-160.5, 1431.0],
                      [-166.0, 1437.5], [-170.4, 1445.0], [-174.0, 1452.0], [-178.0, 1449.0]])
    fw = np.clip((floor[:, 0] - (-118.0)) / (-170.0 - (-118.0)), 0, 1) * 0.65 + 0.35
    floor = V.ride_jaw(floor, p, fw)
    front = [tuple(V.ride_jaw(np.array([[-184.2, 1445.4]]), p, 1.0)[0]), tuple(lo_edge + [0.5, 0.0]),
             (-240.0, lo_edge[1])]
    return np.array(top + larynx + [tuple(q) for q in floor] + front)


def nose_air():
    """The nasal passage beside the septum, as illustrations show it: from the nostril back to the nasopharynx."""
    return np.array([[-194.5, 1480.4], [-189.0, 1479.0], [-180.0, 1481.0], [-168.0, 1481.6], [-150.0, 1482.2],
                     [-132.0, 1483.0], [-121.0, 1481.0], [-112.0, 1489.0], [-108.0, 1496.5], [-116.0, 1500.5],
                     [-130.0, 1507.0], [-148.0, 1511.0], [-166.0, 1509.5], [-180.0, 1503.0], [-188.0, 1495.0],
                     [-193.0, 1486.0]])


CONCHAE = [  # the turbinates seen on the nose's side wall (centre y, z, half-length, half-height, tilt)
    (-150.0, 1486.4, 20.0, 2.6, -4.0), (-146.0, 1495.0, 16.0, 2.3, -6.0), (-140.0, 1502.6, 9.0, 1.8, -8.0)]

EPIGLOTTIS = np.array([[-123.6, 1407.0], [-121.0, 1414.0], [-116.6, 1421.6], [-112.0, 1428.4], [-108.2, 1434.6],
                       [-105.6, 1439.6], [-104.2, 1443.6], [-102.6, 1443.2], [-102.6, 1439.6], [-104.6, 1434.0],
                       [-108.4, 1427.2], [-112.8, 1420.2], [-117.4, 1412.6], [-120.6, 1406.2]])
VOCAL_FOLD = np.array([[-122.5, 1397.6], [-114.0, 1397.4], [-106.6, 1398.4], [-106.8, 1396.2], [-114.0, 1394.8],
                       [-122.3, 1394.4]])

# Parts of the tongue's dorsum (indices into `vt2d.tongue`'s 48 dorsum points, tip → root).
TONGUE_PARTS = {"tip": (0, 4), "blade": (3, 11), "front": (10, 22), "back": (21, 36), "root": (35, 48)}
PART_NAME = {"tip": "舌先", "blade": "舌端", "front": "前舌", "back": "奥舌", "root": "舌根"}


# ---- drawing ----------------------------------------------------------------------------------------------------
def xy(pts):
    pts = np.asarray(pts, float)
    return np.stack([(pts[:, 0] - VIEW[0]) * K, (VIEW[3] - pts[:, 1]) * K], axis=1)


def path(pts, close=True, smooth=True):
    """SVG path through points; smooth = Catmull–Rom as cubic Béziers."""
    p = xy(pts)
    n = len(p)
    if not smooth or n < 3:
        d = "M" + " L".join(f"{a:.1f},{b:.1f}" for a, b in p)
        return d + (" Z" if close else "")
    d = f"M{p[0][0]:.1f},{p[0][1]:.1f}"
    rng = range(n if close else n - 1)
    for i in rng:
        p0 = p[(i - 1) % n] if (close or i > 0) else p[i]
        p1, p2 = p[i], p[(i + 1) % n]
        p3 = p[(i + 2) % n] if (close or i + 2 < n) else p2
        c1 = p1 + (p2 - p0) / 6.0
        c2 = p2 - (p3 - p1) / 6.0
        d += f" C{c1[0]:.1f},{c1[1]:.1f} {c2[0]:.1f},{c2[1]:.1f} {p2[0]:.1f},{p2[1]:.1f}"
    return d + (" Z" if close else "")


def ellipse_pts(cy, cz, a, b, tilt, n=28):
    t = np.linspace(0, 2 * math.pi, n, endpoint=False)
    r = math.radians(tilt)
    x, y = a * np.cos(t), b * np.sin(t)
    return np.stack([cy + x * math.cos(r) - y * math.sin(r), cz + x * math.sin(r) + y * math.cos(r)], axis=1)


def vermilion(lip: np.ndarray, upper: bool) -> np.ndarray:
    """The red of a lip: the part of the lip's outline within 7 mm of its free edge, closed along that line."""
    from shapely.geometry import Polygon, box

    poly = Polygon(lip).buffer(0)
    edge_z = lip[:, 1].min() if upper else lip[:, 1].max()
    band = box(-260, edge_z, -150, edge_z + 8.0) if upper else box(-260, edge_z - 8.5, -150, edge_z)
    front = box(-260, 1300, lip[:, 0].min() + 5.5, 1600)
    red = poly.intersection(band).intersection(front)
    if red.is_empty:
        return lip[:0]
    g = max(getattr(red, "geoms", [red]), key=lambda q: q.area)
    return np.array(g.exterior.coords)


def lip_lines(p: V.Pose):
    """The red of the lips: the free part of each lip's profile."""
    up, lo = lip_profile(p, True), lip_profile(p, False)
    return [up[9:], lo[:17]]


def defs(uid):
    return f"""<defs>
<linearGradient id="fl{uid}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{COL['flesh']}"/><stop offset="1" stop-color="{COL['flesh2']}"/></linearGradient>
<linearGradient id="tg{uid}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{COL['tongue']}"/><stop offset="1" stop-color="{COL['tongue2']}"/></linearGradient>
<linearGradient id="lp{uid}" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#E06C69"/><stop offset="1" stop-color="{COL['lip']}"/></linearGradient>
<radialGradient id="key{uid}"><stop offset="0" stop-color="{COL['key']}" stop-opacity=".55"/><stop offset=".55" stop-color="{COL['key']}" stop-opacity=".22"/><stop offset="1" stop-color="{COL['key']}" stop-opacity="0"/></radialGradient>
<radialGradient id="force{uid}"><stop offset="0" stop-color="{COL['force']}" stop-opacity=".6"/><stop offset="1" stop-color="{COL['force']}" stop-opacity="0"/></radialGradient>
<marker id="ar{uid}" viewBox="0 0 10 10" refX="7" refY="5" markerWidth="5" markerHeight="5" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="{COL['key']}"/></marker>
<marker id="af{uid}" viewBox="0 0 10 10" refX="7" refY="5" markerWidth="5" markerHeight="5" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="{COL['force']}"/></marker>
</defs>"""


def closest(a: np.ndarray, b: np.ndarray):
    d = np.linalg.norm(a[:, None, :] - b[None, :, :], axis=2)
    i, j = np.unravel_index(np.argmin(d), d.shape)
    return a[i], b[j], float(d[i, j])


def passive_line(p: V.Pose) -> np.ndarray:
    """What the tongue moves toward: the incisors' back, the ridge, the hard palate, the soft palate, the pharynx."""
    return np.vstack([V.UPPER_INCISOR[4:7], V.PALATE, V.velum(p)[16:30][::-1], V.PHARYNX_WALL[5:12]])


def label(x, y, text, anchor="start", color=None, size=12, weight=600):
    color = color or COL["ink"]
    return (f'<text x="{x:.1f}" y="{y:.1f}" font-size="{size}" font-weight="{weight}" fill="{color}" '
            f'text-anchor="{anchor}" font-family="Hiragino Sans, Noto Sans JP, sans-serif" '
            f'paint-order="stroke" stroke="{COL["plate"]}" stroke-width="3">{text}</text>')


def sagittal_svg(p: V.Pose, uid: str, focus=None, place_label=None, compare=None, compare_label=None, muscles=(),
                 jaw_arrow=False, width=420) -> str:
    """One illustration. focus: a tongue part to light up; place_label: what to say at the place it goes to;
    compare: another pose drawn as a dashed outline (e.g. the Japanese sound); muscles: [(name, (y, z), (dy, dz))]
    amber glows with a pull arrow."""
    W, H = (VIEW[2] - VIEW[0]) * K, (VIEW[3] - VIEW[1]) * K
    s = [f'<svg viewBox="0 0 {W:.0f} {H:.0f}" width="{width}" role="img" xmlns="http://www.w3.org/2000/svg" '
         f'style="max-width:100%;height:auto;display:block">',
         defs(uid), f'<rect width="{W:.0f}" height="{H:.0f}" fill="{COL["plate"]}"/>']
    from shapely.geometry import Polygon

    hd = head(p)
    head_poly = Polygon(hd).buffer(0)
    air = Polygon(airway(p)).buffer(0).union(Polygon(nose_air()).buffer(0)).intersection(head_poly)
    s.append(f'<path d="{path(hd)}" fill="url(#fl{uid})" stroke="{COL["skin"]}" stroke-width="1.6"/>')
    for g in getattr(air, "geoms", [air]):
        if g.area > 1:
            s.append(f'<path d="{path(np.array(g.exterior.coords)[:-1], smooth=False)}" fill="{COL["plate"]}" '
                     f'stroke="{COL["mucosa"]}" stroke-width="1.2" stroke-linejoin="round"/>')
    s.append(f'<path d="{path(hd)}" fill="none" stroke="{COL["skin"]}" stroke-width="1.6"/>')
    for c in CONCHAE:
        s.append(f'<path d="{path(ellipse_pts(*c))}" fill="{COL["concha"]}" stroke="{COL["mucosa"]}" stroke-width=".8" opacity=".7"/>')
    s.append(f'<path d="{path(palate_bone(), smooth=False)}" fill="{COL["bone"]}" stroke="{COL["bone_line"]}" stroke-width="1"/>')
    s.append(f'<path d="{path(upper_gum(), smooth=False)}" fill="{COL["mucosa"]}" stroke="none" opacity=".9"/>')
    s.append(f'<path d="{path(mandible(p))}" fill="{COL["bone"]}" stroke="{COL["bone_line"]}" stroke-width="1"/>')
    s.append(f'<path d="{path(lower_gum(p))}" fill="{COL["mucosa"]}" opacity=".9"/>')
    s.append(f'<path d="{path(hyoid(p))}" fill="{COL["bone"]}" stroke="{COL["bone_line"]}" stroke-width=".8"/>')
    for t in (upper_tooth(), lower_tooth(p)):
        s.append(f'<path d="{path(t, smooth=False)}" fill="{COL["tooth"]}" stroke="{COL["tooth_line"]}" stroke-width="1" stroke-linejoin="round"/>')
    s.append(f'<path d="{path(EPIGLOTTIS)}" fill="{COL["mucosa"]}" stroke="#C97A70" stroke-width=".8"/>')
    s.append(f'<path d="{path(VOCAL_FOLD)}" fill="{COL["mucosa"]}" stroke="#C97A70" stroke-width=".8"/>')
    s.append(f'<path d="{path(V.velum(p))}" fill="{COL["velum"]}" stroke="#C96B6B" stroke-width="1"/>')
    tg = V.tongue(p)
    s.append(f'<path d="{path(tg)}" fill="url(#tg{uid})" stroke="#B03E3D" stroke-width="1.2"/>')
    s.append(f'<path d="{path(tg[2:V.N_DORSUM - 6], close=False)}" fill="none" stroke="{COL["tongue_hi"]}" '
             f'stroke-width="2" stroke-linecap="round" opacity=".55"/>')
    for seg in lip_lines(p):
        s.append(f'<path d="{path(seg, close=False)}" fill="none" stroke="{COL["lip"]}" stroke-width="6" '
                 f'stroke-linecap="round" stroke-linejoin="round"/>')
    if compare is not None:
        ct = V.tongue(compare)
        s.append(f'<path d="{path(ct[:V.N_DORSUM], close=False)}" fill="none" stroke="{COL["compare"]}" '
                 f'stroke-width="1.6" stroke-dasharray="5 4" opacity=".75"/>')
        if compare_label:
            q = xy(ct[V.N_DORSUM // 4: V.N_DORSUM // 4 + 1])[0]
            s.append(label(q[0] - 4, q[1] - 10, compare_label, anchor="end", size=11, weight=500))
    for name, (cy, cz), (dy, dz) in muscles:
        c = xy([[cy, cz]])[0]
        e = xy([[cy + dy, cz + dz]])[0]
        s.append(f'<circle cx="{c[0]:.1f}" cy="{c[1]:.1f}" r="30" fill="url(#force{uid})"/>')
        s.append(f'<line x1="{c[0]:.1f}" y1="{c[1]:.1f}" x2="{e[0]:.1f}" y2="{e[1]:.1f}" stroke="{COL["force"]}" '
                 f'stroke-width="3" marker-end="url(#af{uid})"/>')
        s.append(label(e[0] + 4, e[1] - 6, name, color="#9A5A00", size=11))
    if focus:
        a, b = TONGUE_PARTS[focus]
        seg = tg[a:b]
        s.append(f'<path d="{path(seg, close=False)}" fill="none" stroke="{COL["key"]}" stroke-width="5" '
                 f'stroke-linecap="round" opacity=".85"/>')
        t_pt, p_pt, gap = closest(seg, passive_line(p))
        c = xy([p_pt])[0]
        s.append(f'<circle cx="{c[0]:.1f}" cy="{c[1]:.1f}" r="26" fill="url(#key{uid})"/>')
        s.append(f'<circle cx="{c[0]:.1f}" cy="{c[1]:.1f}" r="4" fill="{COL["key"]}"/>')
        tp = xy([t_pt])[0]
        s.append(f'<line x1="{tp[0]:.1f}" y1="{tp[1]:.1f}" x2="{c[0]:.1f}" y2="{c[1]:.1f}" stroke="{COL["key"]}" '
                 f'stroke-width="1.4" stroke-dasharray="2 3"/>')
        if place_label:
            s.append(label(c[0] + 10, c[1] - 12, place_label, color=COL["key"]))
        mid = xy([seg[len(seg) // 2]])[0]
        s.append(label(mid[0], mid[1] + 24, PART_NAME[focus], anchor="middle", color=COL["key"], size=12))
    if jaw_arrow:
        c = xy([[-150.0, 1418.0]])[0]
        s.append(f'<line x1="{c[0]:.1f}" y1="{c[1] - 26:.1f}" x2="{c[0]:.1f}" y2="{c[1] + 10:.1f}" stroke="{COL["key"]}" '
                 f'stroke-width="3" marker-end="url(#ar{uid})"/>')
        s.append(label(c[0] + 8, c[1] + 4, "あごを下げる", color=COL["key"], size=11))
    s.append("</svg>")
    return "".join(s)


def lips_svg(p: V.Pose, uid: str, width=150) -> str:
    """The lips from the front: width from the corners, opening from the jaw, rounding pulls in and opens a circle."""
    W, H = 150.0, 96.0
    cx, cy = W / 2, H / 2
    half = 46 - 22 * p.lipRound + 7 * p.lipSpread
    gap = 2.5 + 22 * p.jawOpen * (1 - 0.3 * p.lipRound) + 9 * p.lipRound
    up_t, lo_t = 8 - 2 * p.lipSpread + 5 * p.lipRound, 10 - 2 * p.lipSpread + 5 * p.lipRound

    def lip_path(sign, thick):
        inner, outer = [], []
        for t in np.linspace(-1, 1, 33):
            x = cx + half * t
            k = 2.2 - 0.9 * p.lipRound  # rounded lips: a rounder opening
            shape = max(0.0, 1 - abs(t) ** k) ** (0.5 + 0.4 * p.lipRound)
            yi = cy + sign * (gap / 2) * shape
            yo = yi + sign * thick * (0.3 + 0.7 * (1 - t * t) ** 0.5)
            if sign < 0:  # the upper lip's bow
                yo += 2.0 * math.exp(-(t / 0.12) ** 2) - 1.2 * math.exp(-((abs(t) - 0.24) / 0.1) ** 2)
            inner.append((x, yi))
            outer.append((x, yo))
        pts = inner + outer[::-1]
        return "M" + " L".join(f"{a:.1f},{b:.1f}" for a, b in pts) + " Z"
    mouth = []
    for t in np.linspace(0, 2 * math.pi, 40):
        c, sn = math.cos(t), math.sin(t)
        k = 2.2 - 0.9 * p.lipRound
        mouth.append((cx + half * 0.97 * c, cy + (gap / 2) * sn * max(0.0, 1 - abs(c) ** k) ** 0.5))
    m = "M" + " L".join(f"{a:.1f},{b:.1f}" for a, b in mouth) + " Z"
    return (f'<svg viewBox="0 0 {W:.0f} {H:.0f}" width="{width}" xmlns="http://www.w3.org/2000/svg" role="img" '
            f'style="max-width:100%;height:auto;display:block">'
            f'<rect width="{W}" height="{H}" rx="10" fill="{COL["flesh"]}"/>'
            f'<path d="{m}" fill="#5B2025"/>'
            f'<rect x="{cx - half * 0.5:.1f}" y="{cy - gap / 2 - 1:.1f}" width="{half:.1f}" height="{min(gap * 0.35, 6):.1f}" fill="#FFFFFF" opacity=".9"/>'
            f'<path d="{lip_path(-1, up_t)}" fill="{COL["lip"]}" stroke="#B9504E" stroke-width="1"/>'
            f'<path d="{lip_path(1, lo_t)}" fill="#DA6765" stroke="#B9504E" stroke-width="1"/></svg>')
