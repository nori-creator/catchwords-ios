"""The mouth from Z-Anatomy and the BodyParts3D skin (`assemble_z.py`), posed by `ArticulatorPose` numbers, with the
midline cut filled like an anatomical half-head model: flesh where there is tissue, open air in the mouth and throat.

Frame: Z-Anatomy's, in mm (x left–right, y front–back with the face toward −y, z up).
- Skin: BodyParts3D's head, fitted onto Z-Anatomy's jaw (`bp3d_to_z.json`), moved by `face3d` (the lips and cheeks),
  its lips and chin thickened to typical soft-tissue depths (upper lip ≈ 11–12 mm and chin ≈ 10–11 mm in front of the
  teeth and bone, cephalometric norms; the scanned face is thinner there than the atlas's teeth allow).
- Jaw: the mandible, lower teeth, lower gum, the floor muscles and the tongue turn about the point under the condyle
  (`vt2d.JAW_CENTER`, mapped), the tongue by `vt2d`'s weights (tip 1 … root 0.35).
- Flesh: in the midline plane, everything inside the head that is not air; the air is the free space inside the
  airway zone (mouth, pharynx, nasopharynx, larynx), found per pose, so the mouth opens and closes with the tongue.
"""
from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np

import face3d as F
import vt2d as V

LOWER_PARTS = ("Mandible", "Lower ", "Geniohyoid", "Mylohyoid", "Anterior belly of digastric", "Mentalis",
               "Depressor labii inferioris", "Depressor anguli oris")


class Scene:
    def __init__(self, parts_dir: str, head_obj: str):
        self.dir = Path(parts_dir)
        fit = json.load(open(self.dir / "bp3d_to_z.json"))
        self.s, self.R, self.t = fit["s"], np.array(fit["R"]), np.array(fit["t"])
        self.parts = {}
        for f in sorted(self.dir.glob("*.npz")):
            if f.stem == "Skin":
                continue
            d = np.load(f)
            self.parts[f.stem] = (d["v"], np.split(d["flat"], np.cumsum(d["lens"])[:-1]))
        self.face = F.build(head_obj)
        gv = self.parts["Gingiva"][0]
        self.gum_split = 0.5 * (self.parts["Upper medial incisor.r"][0][:, 2].min()
                                + self.parts["Lower medial incisor.r"][0][:, 2].max())
        self.jaw_c = self.to_z(np.array([[0.0, *V.JAW_CENTER]]))[0]

    def to_z(self, p):
        return (self.s * (self.R @ np.asarray(p).T)).T + self.t

    def to_bp3d(self, p):
        return ((self.R.T @ (np.asarray(p) - self.t).T) / self.s).T

    # ---- motion ------------------------------------------------------------------------------------------------
    def jaw(self, v, p: V.Pose, weight):
        ang = math.radians(p.jawOpen * V.JAW_MAX_DEG) * np.asarray(weight, float)
        c = self.jaw_c
        dy, dz = v[:, 1] - c[1], v[:, 2] - c[2]
        out = v.copy()
        out[:, 1] = c[1] + dy * np.cos(ang) - dz * np.sin(ang) - V.JAW_SLIDE * p.jawOpen * np.asarray(weight, float)
        out[:, 2] = c[2] + dy * np.sin(ang) + dz * np.cos(ang)
        return out

    def tongue_weight(self, v):
        """`vt2d`'s weights (tip 1, root 0.35) on the Z-Anatomy tongue's own extent."""
        y = v[:, 1]
        front, back = y.min(), y.max()
        return 0.35 + 0.65 * np.clip((y - back) / (front - back), 0, 1)

    def skin(self, p: V.Pose):
        v = self.to_z(F.pose_verts(self.face, p))
        # thicken the lips and chin (forward), fading out to the cheeks, the nose and under the chin
        bp = self.to_bp3d(v)
        x, z = bp[:, 0], bp[:, 2]
        front = bp[:, 1] < -150
        lips = 7.0 * np.exp(-((z - F.MOUTH_Z) / 9.0) ** 2)
        chin = 6.0 * np.exp(-((z - 1426.0) / 9.0) ** 2)
        k = np.maximum(lips, chin) * np.exp(-(x / 30.0) ** 2) * front * F.smoothstep(1404.0, 1414.0, z) \
            * F.smoothstep(1478.0, 1466.0, z)
        v[:, 1] -= k
        return v, self.face.faces

    def tongue_field(self, p: V.Pose):
        """How the tongue moves from rest to this pose: `vt2d`'s midline outline (its shape model, volume kept), mapped
        into this frame, as a displacement at each outline point, spread over the atlas tongue by a thin-plate spline
        (so the atlas's real shape moves the way the model's does)."""
        from scipy.interpolate import RBFInterpolator

        rest = V.tongue(V.VOWELS["rest"])
        pose = V.tongue(p)
        r3 = self.to_z(np.c_[np.zeros(len(rest)), rest])[:, 1:]
        p3 = self.to_z(np.c_[np.zeros(len(pose)), pose])[:, 1:]
        # the outline already includes the jaw's share; anchor the floor of the mouth and the hyoid to move with it
        return RBFInterpolator(r3, p3 - r3, kernel="thin_plate_spline", smoothing=1.0)

    def posed(self, p: V.Pose) -> dict:
        out = {}
        field = self.tongue_field(p)
        for name, (v, faces) in self.parts.items():
            if name == "Tongue" or name.startswith(("Genioglossus", "Hyoglossus")):
                vv = v.copy()
                vv[:, 1:] += field(v[:, 1:])
            elif name == "Gingiva":
                vv = self.jaw(v, p, (v[:, 2] < self.gum_split).astype(float))
            elif name.startswith(LOWER_PARTS):
                vv = self.jaw(v, p, 1.0)
            elif name.startswith(("Orbicularis oris",)):
                vv = self.jaw(v, p, (v[:, 2] < self.gum_split).astype(float))
            elif name == "Hyoid bone":
                vv = self.jaw(v, p, 0.3)
            else:
                vv = v
            out[name] = (vv, faces)
        out["Skin"] = self.skin(p)
        zone = np.array(AIRWAY_ZONE)
        floor = np.zeros(len(zone), bool)
        floor[ZONE_FLOOR] = True
        z3 = np.c_[np.zeros(len(zone)), zone]
        w = np.where(floor, 0.35 + 0.65 * np.clip((zone[:, 0] - (-20.0)) / (-85.0 - (-20.0)), 0, 1), 0.0)
        out["_zone"] = [tuple(q) for q in self.jaw(z3, p, w)[:, 1:]]
        return out


# ---- the midline cut ------------------------------------------------------------------------------------------
def section(v, faces, x0=0.0):
    """Closed polygons and open lines where a mesh crosses the plane x = x0, in (y, z)."""
    from shapely.geometry import LineString, MultiLineString
    from shapely.ops import polygonize, unary_union

    d = v[:, 0] - x0 + 1e-7

    def cross(a, b):
        if a > b:
            a, b = b, a
        t = d[a] / (d[a] - d[b])
        q = v[a] + t * (v[b] - v[a])
        return (round(q[1], 4), round(q[2], 4))

    segs = []
    for fc in faces:
        dd = d[fc]
        if dd.min() > 0 or dd.max() < 0:
            continue
        pts = [cross(fc[i], fc[(i + 1) % len(fc)]) for i in range(len(fc))
               if (d[fc[i]] > 0) != (d[fc[(i + 1) % len(fc)]] > 0)]
        if len(pts) == 2 and pts[0] != pts[1]:
            segs.append(pts)
    if not segs:
        return None, None
    lines = unary_union(MultiLineString([LineString(s) for s in segs]))
    polys = [g for g in polygonize(lines) if g.area > 0.3]
    return (unary_union(polys) if polys else None), lines


# Where air can be at the midline (Z-Anatomy frame, mm): the mouth from behind the incisors to the pharynx, the
# opening between the lips, the nasopharynx above the soft palate, and the pharynx down to the larynx.
AIRWAY_ZONE = [(-86.0, 1530.0), (-84.0, 1541.0), (-70.0, 1545.0),
               (-50.0, 1550.0), (-30.0, 1552.0), (-24.0, 1560.0), (-36.0, 1574.0), (-44.0, 1586.0), (-30.0, 1592.0),
               (-10.0, 1580.0), (2.0, 1560.0), (6.0, 1520.0), (8.0, 1480.0), (4.0, 1455.0), (-12.0, 1452.0),
               (-24.0, 1470.0), (-32.0, 1490.0), (-26.0, 1500.0), (-40.0, 1512.0), (-70.0, 1514.0), (-84.0, 1512.0),
               (-90.0, 1518.0)]
ZONE_FLOOR = slice(len(AIRWAY_ZONE) - 7, len(AIRWAY_ZONE))  # the last points run along the mouth's floor

# Points that are air in every pose: the back of the mouth under the soft palate, the oropharynx behind the tongue,
# the nasopharynx above the soft palate, the laryngopharynx behind the epiglottis.
AIR_SEEDS = [(-62.0, 1546.0), (-40.0, 1549.0), (-28.0, 1548.0), (-15.0, 1530.0), (-13.0, 1505.0), (-32.0, 1566.0),
             (-12.0, 1485.0)]
NOT_TISSUE = ("Skin", "Vomer", "Nasal septal cartilage", "Ethmoid bone", "Sphenoid bone", "Mucosa of nasal cavity")


def behind_wall(posed: dict):
    """The region behind the pharynx's back wall (Z-Anatomy's oropharynx and nasopharynx mucosa at the midline)."""
    from shapely.geometry import Polygon

    pts = []
    for n in ("Oropharynx", "Nasopharynx"):
        _, lines = section(*posed[n])
        if lines is not None:
            pts += [c for g in getattr(lines, "geoms", [lines]) for c in g.coords]
    pts = np.array(pts)
    zs = np.arange(np.floor(pts[:, 1].min()), np.ceil(pts[:, 1].max()) + 1, 1.0)
    wall = []
    for z in zs:
        near = pts[np.abs(pts[:, 1] - z) < 0.8]
        if len(near):
            wall.append((near[:, 0].max() + 0.3, z))
    wall = np.array(wall)
    lo, hi = wall[0], wall[-1]
    ring = [(lo[0], 1400.0)] + [tuple(w) for w in wall] + [(hi[0], 1650.0), (80.0, 1650.0), (80.0, 1400.0)]
    return Polygon(ring).buffer(0)


def flesh_and_air(posed: dict, res: float = 0.25):
    """The flesh (inside the head, not air) and the air at the midline, as shapely geometries."""
    from shapely.geometry import Polygon
    from shapely.ops import unary_union

    head, head_lines = section(*posed["Skin"])
    opened = None
    if head is None:  # the mouth is open: close the outline across the lips
        from shapely.ops import polygonize, linemerge
        from shapely.geometry import LineString
        merged = linemerge(head_lines)
        ends = [g for g in getattr(merged, "geoms", [merged])]
        big = max(ends, key=lambda g: g.length)
        a, b = np.array(big.coords[0]), np.array(big.coords[-1])
        head = Polygon(list(big.coords) + [tuple(a)])
        # the opening (only when the lips are really apart): between the two lip edges and the teeth behind them
        if np.linalg.norm(a - b) > 1.5:
            mid = 0.5 * (a + b) + np.array([12.0, 0.0])
            opened = Polygon([tuple(a), tuple(b), tuple(mid)]).buffer(0.8)
    head = head.buffer(0)
    tissue = []
    walls = []
    for name, item in posed.items():
        if name.startswith("_"):
            continue
        v, faces = item
        if name in NOT_TISSUE or v[:, 0].min() > 0 or v[:, 0].max() < 0:
            continue
        poly, lines = section(v, faces)
        if poly is not None:
            tissue.append(poly)
        elif lines is not None:
            walls.append(lines.buffer(0.6))
    zone = Polygon(posed["_zone"]).difference(behind_wall(posed))
    if opened is not None:  # the lips are apart: the opening in front of the teeth is air too
        zone = zone.union(opened)
    zone = zone.intersection(head)
    blocked = unary_union(tissue + walls).buffer(0.4)
    free = zone.difference(blocked)
    # Air is the free space connected to the mouth, the pharynx or the nasopharynx (pockets behind the pharynx's
    # back wall or between muscles are tissue the atlas leaves out).
    from shapely.geometry import Point
    seeds = [Point(p) for p in AIR_SEEDS]
    if opened is not None:  # the gap between the lips is outside air, whatever the teeth do behind it
        seeds.append(opened.centroid)
    air = [g for g in getattr(free, "geoms", [free]) if g.area > 1.0 and any(g.contains(q) for q in seeds)]
    air = unary_union(air) if air else Polygon()
    flesh = head.difference(air)
    return flesh, air, head


def triangulate(geom):
    """Triangles (vertices in (y, z), faces) of a polygon or multipolygon."""
    import shapely

    tris = shapely.constrained_delaunay_triangles(geom)
    verts, faces, index = [], [], {}
    for tri in getattr(tris, "geoms", [tris]):
        if not tri.intersects(geom) or tri.area < 1e-6:
            continue
        if not geom.buffer(1e-6).contains(tri.representative_point()):
            continue
        f = []
        for c in list(tri.exterior.coords)[:3]:
            key = (round(c[0], 4), round(c[1], 4))
            if key not in index:
                index[key] = len(verts)
                verts.append(key)
            f.append(index[key])
        faces.append(f)
    return np.array(verts), faces
