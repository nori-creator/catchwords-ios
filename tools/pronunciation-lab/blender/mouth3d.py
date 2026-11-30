"""The mouth in 3D for the pronunciation coach: only what shapes a sound — the tongue, the teeth and gums, the hard and
soft palate with the uvula, the lips and the jaw (owner, 2026-11-29: "医学的にすごい細かく書く必要はない…大事な舌の位置…
360度それが見れるように…どのように舌が具体的な形になっているのか、どこの位置にあるのか").

Every part is a mesh (vertices in mm: x left–right, y front–back with the face toward −y, z up; faces as index lists)
with a fixed vertex count and order for any pose, so the poses are morph targets of one mesh. The midline of the
tongue, lips and soft palate comes from `vt2d` (the 2D model on the BodyParts3D skeleton); the arches use average
adult dimensions (crown widths: upper 8.6 6.6 7.6 7.0 6.6 10.2 9.2 mm, lower 5.4 5.9 6.9 7.0 7.2 11.2 10.5 mm from
incisor to second molar; arch depth to the upper first molar ≈ 31 mm) placed on the real incisors and palate.
"""
from __future__ import annotations

import math
from dataclasses import dataclass, field

import numpy as np

import vt2d as V


@dataclass
class Mesh:
    verts: np.ndarray  # (n, 3)
    faces: list  # lists of vertex indices (quads, triangles or one polygon)
    cut: list = field(default_factory=list)  # faces of the midline cut, drawn in the cut colour
    middle: list = field(default_factory=list)  # each closed ring at x = 0 (where a half is cut)


# ---- Geometry helpers ---------------------------------------------------------------------------------------------
def grid_faces(rows: int, cols: int, wrap_cols: bool = False, offset: int = 0) -> list:
    out = []
    cmax = cols if wrap_cols else cols - 1
    for r in range(rows - 1):
        for c in range(cmax):
            c2 = (c + 1) % cols
            a, b = offset + r * cols + c, offset + r * cols + c2
            out.append([a, b, b + cols, a + cols])
    return out


def newell(pts: np.ndarray) -> np.ndarray:
    n = np.zeros(3)
    for i in range(len(pts)):
        a, b = pts[i], pts[(i + 1) % len(pts)]
        n += [(a[1] - b[1]) * (a[2] + b[2]), (a[2] - b[2]) * (a[0] + b[0]), (a[0] - b[0]) * (a[1] + b[1])]
    return n


def sweep(rings: np.ndarray, end_caps: bool = True) -> Mesh:
    """A solid from closed cross-sections: rings (C, K, 3), C along the sweep (odd: the middle one lies at x = 0),
    K around each section. The ends are closed with a fan to the ring's centre."""
    C, K, _ = rings.shape
    verts = list(rings.reshape(-1, 3))
    faces = grid_faces(C, K, wrap_cols=True)
    # Faces point outward: the ring's own normal decides the winding.
    probe = faces[len(faces) // 2]
    centre = rings.reshape(-1, 3).mean(axis=0)
    pv = np.array([verts[i] for i in probe])
    if newell(pv) @ (pv.mean(axis=0) - centre) < 0:
        faces = [f[::-1] for f in faces]
    if end_caps:
        for r, outward in ((0, -1), (C - 1, 1)):
            ring = list(range(r * K, (r + 1) * K))
            c = len(verts)
            verts.append(rings[r].mean(axis=0))
            tris = [[ring[i], ring[(i + 1) % K], c] for i in range(K)]
            along = rings[min(r + 1, C - 1)].mean(axis=0) - rings[max(r - 1, 0)].mean(axis=0)
            tv = np.array([verts[i] for i in tris[0]])
            if newell(tv) @ along * outward < 0:
                tris = [t[::-1] for t in tris]
            faces += tris
    mid = C // 2
    return Mesh(np.array(verts), faces, middle=[list(range(mid * K, (mid + 1) * K))])


def merge(meshes: list[Mesh]) -> Mesh:
    verts, faces, cut, middle, n = [], [], [], [], 0
    for m in meshes:
        verts.append(m.verts)
        faces += [[i + n for i in f] for f in m.faces]
        cut += [[i + n for i in f] for f in m.cut]
        middle += [[i + n for i in f] for f in m.middle]
        n += len(m.verts)
    return Mesh(np.vstack(verts), faces, cut, middle)


def jaw_move(p3: np.ndarray, pose: V.Pose, weight=1.0) -> np.ndarray:
    """Rotate (y, z) with the jaw; x stays."""
    out = p3.copy()
    out[:, 1:] = V.ride_jaw(p3[:, 1:], pose, weight)
    return out


def arch(ctrl_half: np.ndarray, n: int = 400):
    """A symmetric dental arch through control points (front → back on the +x side): returns a function from signed
    arc length s (0 at the midline, + toward +x) to (point, outward normal, tangent) in the x–y plane."""
    full = np.vstack([ctrl_half[::-1] * [-1, 1], ctrl_half[1:]])
    pts = V.catmull_rom(full, n)
    seg = np.linalg.norm(np.diff(pts, axis=0), axis=1)
    s = np.concatenate([[0], np.cumsum(seg)])
    s -= s[len(s) // 2] if len(s) % 2 else 0.5 * (s[len(s) // 2 - 1] + s[len(s) // 2])

    def at(sq: float):
        x = np.interp(sq, s, pts[:, 0])
        y = np.interp(sq, s, pts[:, 1])
        if sq > s[-1] or sq < s[0]:  # past the end: continue straight
            end = (pts[-1], pts[-2]) if sq > s[-1] else (pts[0], pts[1])
            d = (end[0] - end[1]) / np.linalg.norm(end[0] - end[1])
            base = end[0] + d * (abs(sq) - abs(s[-1] if sq > 0 else s[0]))
            x, y = base
        h = 0.6
        x1, y1 = np.interp(sq - h, s, pts[:, 0]), np.interp(sq - h, s, pts[:, 1])
        x2, y2 = np.interp(sq + h, s, pts[:, 0]), np.interp(sq + h, s, pts[:, 1])
        t = np.array([x2 - x1, y2 - y1])
        if np.linalg.norm(t) < 1e-6:  # past an end: the end segment's direction
            t = pts[-1] - pts[-2] if sq > 0 else pts[1] - pts[0]
        t = t / np.linalg.norm(t)
        nrm = np.array([t[1], -t[0]])  # outward (labial/buccal): +x side points to +x, front points to −y
        if nrm @ np.array([x, y + 150.0]) < 0:
            nrm = -nrm
        return np.array([x, y]), nrm, t

    return at


# Tooth-centre lines at the gum (half arch, front → back). Upper: the incisors' labial face on the real gum's front
# (y −181.2), first molar ≈ 30 mm back and 24.5 mm out; lower: 3 mm behind, narrower, the tongue's tip just behind its
# incisors.
UPPER_ARCH = arch(np.array([[0, -177.9], [8.2, -176.3], [14.0, -172.6], [18.0, -167.4], [20.8, -161.8], [22.8, -155.4],
                            [24.4, -148.6], [25.4, -141.4], [26.0, -134.0], [26.2, -128.5]]))
LOWER_ARCH = arch(np.array([[0, -174.8], [6.4, -173.2], [11.6, -169.6], [15.6, -164.4], [18.6, -158.0], [20.8, -152.0],
                            [22.4, -145.6], [23.4, -138.8], [24.0, -131.8], [24.2, -126.0]]))
UPPER_CREST_Z = lambda s: 1462.6 + 2.2 * min(abs(s) / 50.0, 1.0)  # noqa: E731 — the gum margin rises a little to the back
LOWER_CREST_Z = lambda s: 1447.8 + 4.6 * min(abs(s) / 50.0, 1.0) ** 1.6  # noqa: E731 — the curve of Spee

# (kind, mesiodistal width, labiolingual depth, crown height)
UPPER_TEETH = [("incisor", 8.6, 7.0, 10.6), ("incisor", 6.6, 6.0, 9.0), ("canine", 7.6, 8.0, 10.0),
               ("premolar", 7.0, 9.0, 8.2), ("premolar", 6.6, 9.0, 7.8), ("molar", 10.2, 11.0, 7.2),
               ("molar", 9.2, 10.6, 6.8)]
LOWER_TEETH = [("incisor", 5.4, 6.0, 9.0), ("incisor", 5.9, 6.2, 9.2), ("canine", 6.9, 7.6, 10.4),
               ("premolar", 7.0, 7.8, 8.2), ("premolar", 7.2, 8.2, 7.8), ("molar", 11.2, 10.4, 7.4),
               ("molar", 10.5, 10.2, 7.0)]

TOOTH_RINGS, TOOTH_AROUND = 9, 20


def tooth(kind: str, md: float, ll: float, h: float) -> np.ndarray:
    """A crown in its own frame (x mesiodistal, y labiolingual with + labial, z along the axis toward the biting edge),
    from 2.5 mm inside the gum to the edge or cusps. Returns (TOOTH_RINGS*TOOTH_AROUND + 1, 3): rings, then the top."""
    pts = []
    phis = np.linspace(0, 2 * math.pi, TOOTH_AROUND, endpoint=False)
    for r in range(TOOTH_RINGS):
        t = r / (TOOTH_RINGS - 1)  # 0 inside the gum … 1 at the occlusal rim
        z = -2.5 + (h * 0.86 + 2.5) * t
        bulge = 1.0 + 0.10 * math.sin(math.pi * min(t / 0.8, 1.0))  # the crown's height of contour
        a, b = 0.5 * md * bulge * (0.82 + 0.18 * t), 0.5 * ll * bulge * (0.9 + 0.1 * t)
        if kind == "incisor":  # a blade: thin toward the edge
            b *= 1.0 - 0.72 * t ** 1.4
            a *= 1.0 + 0.06 * t
        elif kind == "canine":
            b *= 1.0 - 0.35 * t ** 1.5
        for ph in phis:
            c, s = math.cos(ph), math.sin(ph)
            e = 2.6 if kind in ("premolar", "molar") else 2.2  # superellipse: a rounded box
            k = (abs(c) ** e + abs(s) ** e) ** (-1 / e)
            x, y = a * c * k, b * s * k
            zz = z
            if r == TOOTH_RINGS - 1:
                if kind == "canine":
                    zz += 1.6 * (1 - abs(x) / (a + 1e-6)) ** 1.5  # the cusp's slopes
                elif kind in ("premolar", "molar"):
                    cusps = 2 if kind == "premolar" else 4
                    zz += 0.6 + 0.5 * abs(math.cos(ph * cusps / 2.0))
                elif kind == "incisor":
                    zz += 0.4 * (1 - (x / (a + 1e-6)) ** 2)
            pts.append((x, y, zz))
    top_z = -2.5 + h * 0.86 + 2.5 + (1.4 if kind == "canine" else 0.2 if kind == "incisor" else -0.4)
    pts.append((0.0, 0.0, top_z))
    return np.array(pts)


def tooth_faces(offset: int) -> list:
    f = grid_faces(TOOTH_RINGS, TOOTH_AROUND, wrap_cols=True, offset=offset)
    top = offset + TOOTH_RINGS * TOOTH_AROUND
    last = offset + (TOOTH_RINGS - 1) * TOOTH_AROUND
    f += [[last + i, last + (i + 1) % TOOTH_AROUND, top] for i in range(TOOTH_AROUND)]
    return f


def dentition(upper: bool, pose: V.Pose) -> Mesh:
    at = UPPER_ARCH if upper else LOWER_ARCH
    crest = UPPER_CREST_Z if upper else LOWER_CREST_Z
    specs = UPPER_TEETH if upper else LOWER_TEETH
    verts, faces = [], []
    for side in (1, -1):
        s = 0.0
        for i, (kind, md, ll, h) in enumerate(specs):
            sc = s + md / 2
            s += md
            (x, y), nrm, tan = at(side * sc)
            local = tooth(kind, md, ll, h)
            # Axis: upper teeth point down, lower up; incisors lean forward (upper 8°, lower 30° as in vt2d).
            lean = math.radians({"incisor": 8 if upper else 18, "canine": 6 if upper else 10}.get(kind, 0))
            up = np.array([0, 0, -1.0]) if upper else np.array([0, 0, 1.0])
            axis = up * math.cos(lean) + np.array([nrm[0], nrm[1], 0]) * math.sin(lean)
            mdir = np.array([tan[0], tan[1], 0]) * side
            ldir = np.cross(axis, mdir)
            if ldir @ np.array([nrm[0], nrm[1], 0]) < 0:
                ldir = -ldir
            base = np.array([x, y, crest(side * sc)])
            w = base + local[:, 0:1] * mdir + local[:, 1:2] * ldir + local[:, 2:3] * axis
            faces += tooth_faces(sum(len(v) for v in verts))
            verts.append(w)
    m = Mesh(np.vstack(verts), faces)
    if not upper:
        m.verts = jaw_move(m.verts, pose)
    return m


# ---- Gums and palate ----------------------------------------------------------------------------------------------
GUM_ALONG = 91  # odd: the middle section is the midline cut
# Closed cross-section of the gum ridge: (extra offset, height away from the crest, side) — side +1 is measured from
# the tooth's labial face outward, −1 from its lingual face inward, 0 from the tooth line.
UPPER_GUM = [(1.2, 10.0, 1), (1.6, 7.0, 1), (1.6, 4.0, 1), (1.2, 1.4, 1), (0.4, 0.0, 1), (0.4, 0.0, -1),
             (1.3, 1.6, -1), (2.0, 4.6, -1), (2.6, 7.6, -1), (1.6, 10.6, -1), (0.0, 11.6, 0)]
LOWER_GUM = [(1.2, 10.0, 1), (1.6, 7.0, 1), (1.6, 4.0, 1), (1.2, 1.4, 1), (0.4, 0.0, 1), (0.4, 0.0, -1),
             (1.3, 1.8, -1), (1.8, 5.4, -1), (1.6, 9.6, -1), (0.6, 13.0, -1), (0.0, 14.5, 0), (0.8, 12.5, 1)]


def gum(upper: bool, pose: V.Pose) -> Mesh:
    """A solid ridge along the arch around the teeth's necks, scalloped up between the crowns (the papillae)."""
    at = UPPER_ARCH if upper else LOWER_ARCH
    crest = UPPER_CREST_Z if upper else LOWER_CREST_Z
    specs = UPPER_TEETH if upper else LOWER_TEETH
    prof = UPPER_GUM if upper else LOWER_GUM
    total = sum(t[1] for t in specs) + 1.0
    edges = np.cumsum([0] + [t[1] for t in specs])
    mids = edges[:-1] + np.array([t[1] for t in specs]) / 2
    depth = np.array([t[2] / 2 for t in specs])
    sgn = 1.0 if upper else -1.0  # away from the teeth: up for the upper gum, down for the lower
    rings = []
    for s in np.linspace(-total, total, GUM_ALONG):
        (x, y), nrm, _ = at(s)
        d = np.min(np.abs(np.abs(s) - edges))  # distance to a gap between teeth
        papilla = 1.8 * math.exp(-(d / 1.6) ** 2) if abs(s) < edges[-1] else 0.0
        z0 = crest(s)
        hl = float(np.interp(abs(s), mids, depth))  # half the tooth's labiolingual depth here
        ring = []
        for extra, hgt, side in prof:
            hh = hgt if hgt > 0.5 else hgt - papilla  # the papillae reach down between the crowns
            o = side * (hl + extra) if side else extra
            ring.append((x + nrm[0] * o, y + nrm[1] * o, z0 + sgn * hh))
        rings.append(ring)
    m = sweep(np.array(rings))
    if not upper:
        m.verts = jaw_move(m.verts, pose)
    return m


def palate() -> Mesh:
    """The hard palate: a vault 4.5 mm thick inside the upper arch from behind the incisors to the posterior nasal
    spine; its midline is the real one (`vt2d.PALATE`), its sides come down to the gum's lingual edge."""
    ys = np.linspace(-174.0, -128.5, 24)
    mid = lambda y: np.interp(y, V.PALATE[:, 0], V.PALATE[:, 1])  # noqa: E731
    mids = np.cumsum([0] + [t[1] for t in UPPER_TEETH])[:-1] + np.array([t[1] for t in UPPER_TEETH]) / 2
    depth = np.array([t[2] / 2 for t in UPPER_TEETH])
    edge = []
    for y in ys:  # the gum's lingual top at this depth
        best = None
        for s in np.linspace(0, 70, 300):
            (ax, ay), nrm, _ = UPPER_ARCH(s)
            if best is None or abs(ay - y) < abs(best[1] - y):
                inset = float(np.interp(s, mids, depth)) + 2.4
                best = (ax - nrm[0] * inset, ay, UPPER_CREST_Z(s) + 7.4)
        edge.append((max(best[0], 4.0), best[2], max(mid(y), best[2] + 1.0)))
    rings = []
    for c in np.linspace(-1, 1, 21):
        oral = [(c * w, y, zl + (zm - zl) * (1 - abs(c) ** 2.2) ** 0.7) for y, (w, zl, zm) in zip(ys, edge)]
        nasal = [(x, y, z + 4.5) for x, y, z in oral[::-1]]
        rings.append(oral + nasal)
    return sweep(np.array(rings))


# ---- Soft palate and uvula ----------------------------------------------------------------------------------------
VEL_ACROSS = 17


def soft_palate(pose: V.Pose) -> Mesh:
    """From the hard palate's back edge: the midline profile from `vt2d.velum` swept sideways, its free edge straight
    across the sides with the uvula hanging only in the middle, the sides arching a little down."""
    mid = V.velum(pose)  # closed outline, PNS → nasal side → uvula → oral side → PNS
    pns = V.PNS
    reach_mid = np.max(np.linalg.norm(mid - pns, axis=1))
    rings = []
    for c in np.linspace(-1, 1, VEL_ACROSS):
        w = 14.0 - 3.0 * abs(c) ** 2
        u = np.clip((abs(c) - 0.10) / 0.18, 0, 1)  # 0 at the uvula … 1 beside it
        keep = reach_mid * (1 - 0.35 * u)  # beside the uvula the velum ends sooner
        ring = []
        for k in range(len(mid)):
            d = mid[k] - pns
            r = np.linalg.norm(d)
            if r > keep * 0.7:  # squeeze the far part into the shorter length
                r2 = keep * 0.7 + (r - keep * 0.7) * (keep - keep * 0.7) / max(reach_mid - keep * 0.7, 1e-6)
                d = d * (r2 / r)
            along = min(np.linalg.norm(d) / reach_mid, 1.0)
            y, z = pns + d
            ring.append((c * w, y, z - 5.0 * abs(c) ** 2 * along ** 1.5))  # the sides arch down
        rings.append(ring)
    return sweep(np.array(rings))


# ---- Tongue -------------------------------------------------------------------------------------------------------
TONGUE_ACROSS = 25


def tongue_width(y: float, top: bool) -> float:
    """Half-width (mm) along the tongue: narrow at the tip, filling the lower arch at the body."""
    t = np.clip((y - (-174.0)) / (-150.0 - (-174.0)), 0, 1)  # tip → body
    w = 7.0 + (18.5 - 7.0) * (1 - (1 - t) ** 2)
    back = np.clip((y - (-125.0)) / (-108.0 - (-125.0)), 0, 1)
    w -= 3.0 * back
    return w if top else w * 0.85


def floor_z(y: float, pose: V.Pose) -> float:
    """The floor of the mouth under the tongue (the lower gum's lingual foot), sloping down at the back."""
    z = 1436.0 - 6.0 * np.clip((y - (-125.0)) / (-108.0 - (-125.0)), 0, 1)
    return z


def tongue(pose: V.Pose, outline: np.ndarray | None = None) -> Mesh:
    """The 2D midline outline inflated sideways: each outline point sweeps out to the side, closing in on the tongue's
    core (a shrunken copy of the outline), flat across the top and round underneath. The part under the floor of the
    mouth is not drawn (it sits inside the jaw). [i] raises the sides against the upper molars (a groove down the
    middle), [a] leaves them flat."""
    out = V.tongue(pose) if outline is None else outline  # `phones` passes an outline shaped for a consonant
    n = len(out)
    # The underside: only what shows above the floor of the mouth — a smooth curve from the root's foot forward under
    # the body to the tip (the genioglossus below it sits inside the jaw).
    dors = out[:V.N_DORSUM]
    tip, root = dors[0], dors[-1]
    jaw_w = lambda y: np.clip((y - (-110.0)) / (-170.0 - (-110.0)), 0, 1) * 0.65 + 0.35  # noqa: E731
    fl = lambda y: V.ride_jaw(np.array([[y, floor_z(y, pose)]]), pose, jaw_w(y))[0]  # noqa: E731
    first = fl(root[0] - 7.0) + [0, 1.5]
    first[1] = min(first[1], root[1] + 0.5)  # never climb above the root's foot (the outline would fold)
    under = np.array([root, first, fl(-132.0) + [0, 0.6], fl(-148.0), fl(-160.0) + [0, 1.0],
                      [tip[0] + 6.0, tip[1] - 6.0], [tip[0] + 1.6, tip[1] - 2.6], tip])
    out = np.vstack([dors, V.catmull_rom(under, n - V.N_DORSUM + 2)[1:-1]])
    # The core each surface point closes in on at the side: the medial line, halfway between the dorsum and the base
    # at the same fraction of their lengths (so top and bottom meet in a rounded edge, without a pinch).
    nd, nb = V.N_DORSUM, n - V.N_DORSUM
    dors, base = out[:nd], np.vstack([out[nd:], out[:1]])  # base runs root → tip, closed back to the tip
    fd = np.linspace(0, 1, nd)  # tip 0 → root 1
    fb = np.linspace(1, 0, nb + 1)  # root 1 → tip 0
    base_at = np.stack([np.interp(fd, fb[::-1], base[::-1, j]) for j in (0, 1)], axis=1)
    medial = 0.5 * (dors + base_at)
    core = np.vstack([medial, np.stack([np.interp(fb[:-1], fd, medial[:, j]) for j in (0, 1)], axis=1)])
    # Flat across the top (exponent 0.42), round underneath (0.75), blended smoothly at the tip and the root.
    k = np.arange(n)
    to_base = np.clip(np.minimum(np.abs(k - V.N_DORSUM), np.abs(k - n) % n) / 5.0, 0, 1)
    q = np.where(k < V.N_DORSUM, 0.42, 0.75)
    q = 0.585 + (q - 0.585) * to_base
    groove = 2.6 * pose.tongueHeight * (1 - pose.tongueBack) + 0.8 * pose.tongueHeight * pose.tongueBack
    rings = []
    for c in np.sin(np.linspace(-1, 1, TONGUE_ACROSS) * math.pi / 2):  # denser toward the sides
        th = c * math.pi / 2
        ring = []
        for i in range(n):
            m, cc = out[i], core[i]
            top = i < V.N_DORSUM
            w = tongue_width(m[0], top) * (1 - 0.15 * (1 - to_base[i]) * (0 if top else 1))
            f = math.cos(th) ** q[i]
            y, z = cc + (m - cc) * f
            if top:
                z += groove * math.sin(abs(th)) ** 2 * (1 - abs(c) ** 6)
            ring.append((math.sin(th) * w, y, z))
        rings.append(ring)
    # The side rings close onto the medial line by themselves: no end caps (a fan over a curved line would poke out).
    return sweep(np.array(rings), end_caps=False)


# ---- Lips ---------------------------------------------------------------------------------------------------------
LIP_ACROSS = 31


# The red of the lips at the midline at rest (y, z, free, inner as in vt2d): upper and lower, each a closed outline.
UPPER_RED = np.array([[-185.6, 1457.4, 0.55, 0], [-187.6, 1455.2, 0.7, 0], [-187.6, 1451.6, 0.85, 0],
                      [-186.8, 1448.4, 1.0, 0], [-185.2, 1446.8, 1.0, 0], [-183.6, 1446.9, 1.0, 0.3],
                      [-182.6, 1448.8, 0.9, 1], [-182.4, 1452.4, 0.75, 1], [-182.6, 1456.0, 0.6, 1],
                      [-183.8, 1457.8, 0.55, 0.5]])
LOWER_RED = np.array([[-183.2, 1447.0, 1.0, 0.3], [-184.8, 1446.2, 1.0, 0], [-185.0, 1443.8, 0.9, 0],
                      [-184.0, 1441.0, 0.75, 0], [-182.4, 1438.8, 0.6, 0], [-180.0, 1437.8, 0.5, 0.5],
                      [-178.4, 1439.0, 0.5, 1], [-178.0, 1442.8, 0.7, 1], [-178.6, 1446.2, 0.9, 1],
                      [-180.6, 1447.6, 1.0, 0.5]])
LIP_AROUND = 24


def lip_section(rest: np.ndarray, pose: V.Pose, upper: bool) -> np.ndarray:
    y, z, free, inner = rest[:, 0], rest[:, 1], rest[:, 2], rest[:, 3]
    f = free ** 1.3
    sign = -1.0 if upper else 1.0
    dy = -6.0 * pose.lipRound * f + 2.6 * pose.lipSpread * f * (1 - inner)
    dz = sign * (1.4 * pose.lipRound - 0.9 * pose.lipSpread) * f
    ctrl = np.stack([y + dy, z + dz], axis=1)
    sec = V.catmull_rom(np.vstack([ctrl, ctrl[:1]]), LIP_AROUND + 1)[:-1]
    if not upper:
        sec = V.ride_jaw(sec, pose, 1.0)
    return sec


def lips(pose: V.Pose) -> Mesh:
    """The red of the upper and lower lip, each a tube around the mouth: the midline section shrinking and curving
    back along the arch to the corners. Rounding pulls the corners in and the middle forward; spreading pulls the
    corners out and back; the lower lip rides the jaw."""
    up, lo = lip_section(UPPER_RED, pose, True), lip_section(LOWER_RED, pose, False)
    corner_x = 24.0 - 7.5 * pose.lipRound + 3.5 * pose.lipSpread
    corner_back = 12.0 + 3.0 * pose.lipSpread - 3.0 * pose.lipRound
    stom = (up[:, 1].min() + lo[:, 1].max()) / 2  # where the lips meet at the corners
    meshes = []
    for sec in (up, lo):
        attach = sec.mean(axis=0)
        rings = []
        for c in np.linspace(-1, 1, LIP_ACROSS):
            t = abs(c)
            scale = (1 - t ** 2.2) ** 0.5 * 0.85 + 0.15
            ring = []
            for k in range(len(sec)):
                y, z = attach + (sec[k] - attach) * scale
                z += (stom - attach[1]) * t ** 1.5  # the corners meet at the line between the lips
                ring.append((c * corner_x, y + corner_back * t ** 2, z))
            rings.append(ring)
        meshes.append(sweep(np.array(rings)))
    return merge(meshes)


# ---- All ----------------------------------------------------------------------------------------------------------
def halves(m: Mesh) -> tuple[Mesh, Mesh]:
    """Split a mesh at the midline by each face's centre: (left = +x, right = −x), each closed at x = 0 by its cut face.
    Both keep every vertex, so each half morphs like the whole; the app fades the half that faces the camera."""
    left, right = [], []
    for f in m.faces:
        (left if m.verts[f, 0].mean() >= 0 else right).append(f)
    lc, rc = [], []
    for ring in m.middle:
        nx = newell(m.verts[ring])[0]
        lc.append(ring if nx < 0 else ring[::-1])  # the left half's cut looks toward −x
        rc.append(ring if nx > 0 else ring[::-1])
    return Mesh(m.verts, left, lc), Mesh(m.verts, right, rc)


def build(pose: V.Pose, split: bool = True) -> dict[str, Mesh]:
    parts = {
        "upper_teeth": dentition(True, pose),
        "lower_teeth": dentition(False, pose),
        "upper_gum": gum(True, pose),
        "lower_gum": gum(False, pose),
        "palate": palate(),
        "soft_palate": soft_palate(pose),
        "lips": lips(pose),
    }
    parts["tongue"] = tongue(pose)
    out = {}
    for name, m in parts.items():
        if split:
            out[name + "_L"], out[name + "_R"] = halves(m)
        else:
            out[name] = m
    return out


if __name__ == "__main__":
    for name, m in build(V.VOWELS["rest"]).items():
        print(f"{name:12s} verts {len(m.verts):5d} faces {len(m.faces):5d}")
    counts = {k: len(m.verts) for k, m in build(V.VOWELS["a"]).items()}
    assert counts == {k: len(m.verts) for k, m in build(V.VOWELS["i"]).items()}, "topology must not depend on pose"
    print("same vertex counts for every pose")
