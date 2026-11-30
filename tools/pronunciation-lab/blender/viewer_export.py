"""Export the 3D pronunciation viewer's data: every clip of `phones` as poses of one set of meshes.

All in the BodyParts3D frame (mm; x left, y back, z up), stored as int16 hundredths of a mm around CENTER:
- face: the head skin (decimated, the mouth kept dense) with the slit between the lips; per pose only the points that
  move (lips, cheeks, jaw). b p m close the slit; f tucks the lower lip under the upper incisors.
- tongue: `mouth3d`'s tongue from each pose's outline (`phones`: the vowel's shape, or the consonant's constriction),
  plus a per-point `fade` so the root in the throat is not drawn (the part people feel is the part in the mouth).
- soft palate per pose (it lowers for m n ng); the hard palate, the back wall of the throat, the teeth (crowns only —
  the roots fade out; no gums), the eyes: fixed (the lower teeth turn with the jaw in the viewer).
- air: per pose the route through the mouth and the route through the nose (`air2d`), with the half-width along it.
- clips: each syllable as keys (pose, move ms, hold ms, what the air does, voiced or not) and a one-line description.

    python viewer_export.py <Z-Anatomy parts dir> <head.obj (full)> <head_web.obj (decimated)> <out dir>
"""
from __future__ import annotations

import json
import sys
from dataclasses import asdict, replace
from pathlib import Path

import numpy as np

import air2d as A
import face3d as F
import mouth3d as M
import phones as PH
import vt2d as V

CENTER = np.array([0.0, -150.0, 1450.0])
TEETH_SHIFT = np.array([0.0, 4.3, -6.6])  # Z-Anatomy's incisors (fitted by bone) onto vt2d's incisors: 4.3 mm back,
# 6.6 mm down — the atlas teeth sat higher and further forward than this face's own (BodyParts3D) incisors
EYES = [np.array([31.5, -146.0, 1519.0]), np.array([-31.5, -146.0, 1519.0])]
EYE_R = 11.5


def q16(v) -> bytes:
    return np.round((np.asarray(v, float) - CENTER) * 100).astype("<i2").tobytes()


def tris(faces) -> np.ndarray:
    out = []
    for f in faces:
        for i in range(1, len(f) - 1):
            out.append((f[0], f[i], f[i + 1]))
    return np.array(out, dtype="<u4")


# ---- Japanese descriptions ---------------------------------------------------------------------------------------
PLACE_JA = {"dental": "上の前歯の裏", "alveolar": "上の歯ぐき（前歯のすぐ後ろ）", "postalveolar": "歯ぐきの少し後ろ",
            "alveolopalatal": "上あごの前の方", "velar": "やわらかい上あご（軟口蓋）"}
PART_JA = {"tip": "舌先", "blade": "舌の先の平らな所", "front": "舌の前の方", "back": "舌の奥"}
VOWEL_JA = {"a": "口を大きく開け、舌は低く平らに", "o": "唇を丸め、舌の奥を少し上げる",
            "e": "唇は丸めず、舌の奥を中くらいの高さに（「お」の舌のまま唇をゆるめる）",
            "i": "舌の前を上あごに近づけ（すき間 約4 mm）、唇は横に", "u": "舌の奥を軟口蓋に近づけ（すき間 約5 mm）、唇を丸めて前へ",
            "ü": "舌は i と同じ、唇は u の形", "er": "舌先を少し持ち上げ、舌の奥も中くらいに"}


def describe(ini: str | None, label: str) -> str:
    if ini is None:
        return VOWEL_JA.get(label, "")
    g = PH.INITIAL[ini]
    if g.lips == "close":
        how = {"stop": "両唇を閉じて、ぱっと開く", "nasal": "両唇を閉じたまま、鼻から声を出す"}[g.manner]
    elif g.lips == "labiodental":
        how = "下唇を上の前歯の先に軽く当て、すき間から息をこする"
    else:
        where = f"{PART_JA[g.part]}を{PLACE_JA[g.place]}に"
        how = {"stop": f"{where}つけてふさぎ、ぱっと離す", "affricate": f"{where}つけてふさぎ、すき間をこすりながら離す",
               "fricative": f"{where}近づけ、約1 mmのすき間で息をこする", "nasal": f"{where}つけたまま、鼻から声を出す",
               "lateral": f"{where}つけたまま、舌の両脇から声を出す",
               "approximant": f"{where}近づけ、すき間を少しあけて声を出す"}[g.manner]
    if g.manner in ("stop", "affricate"):
        how += "。離した瞬間に強い息（約0.09秒）" if g.aspirated else "。息はほとんど出さない"
    if g.place == "postalveolar":
        how += "。台湾では舌先をあまり反らさない"
    return how


# The lower jaw's front at the midline (the chin bone behind the lip, holding the lower incisors' roots) and the floor
# of the mouth under the tongue (BodyParts3D midline, mm), for the cut faces.
SYMPHYSIS = np.array([[-166.0, 1410.6], [-166.0, 1422.3], [-170.5, 1424.5], [-172.4, 1428.0], [-171.4, 1434.8],
                      [-171.2, 1438.4], [-172.6, 1442.2], [-174.4, 1444.8], [-175.4, 1447.2], [-177.4, 1448.2],
                      [-173.2, 1447.8], [-171.6, 1446.2], [-170.0, 1442.0], [-166.5, 1436.0], [-159.6, 1429.0],
                      [-157.0, 1420.0], [-158.0, 1412.0], [-162.0, 1408.5]])
FLOOR = np.array([[-158.8, 1431.0], [-155.0, 1428.0], [-146.0, 1427.4], [-133.0, 1429.0], [-122.0, 1433.0],
                  [-117.0, 1430.4], [-116.0, 1424.0], [-118.0, 1410.0], [-124.0, 1402.0], [-140.0, 1400.0],
                  [-152.0, 1402.0], [-158.0, 1410.0], [-159.6, 1422.0]])


def tongue_gap(outline: np.ndarray, p: V.Pose) -> list[float]:
    """Where the tongue comes closest to the roof of the mouth (the middle of the gap, y and z) and the gap (mm)."""
    roof = PH.upper_surface(p)
    d = outline[:V.N_DORSUM]
    dist = np.linalg.norm(roof[:, None, :] - d[None, :, :], axis=2)
    i, j = np.unravel_index(int(np.argmin(dist)), dist.shape)
    mid = 0.5 * (roof[i] + d[j])
    return [round(float(mid[0]), 2), round(float(mid[1]), 2), round(float(dist[i, j]), 2)]


def profile(fv: np.ndarray, face) -> list[np.ndarray]:
    """The face's outline at the midline (the cut's edge): the upper part from the forehead to the upper lip and the
    lower part from the lower lip to the neck, each as 160 points."""
    from shapely.ops import linemerge

    import zmouth as Z

    _, lines = Z.section(fv, face.faces)
    merged = linemerge(lines)
    pieces = []
    for g in getattr(merged, "geoms", [merged]):
        c = np.array(g.coords)
        keep = (c[:, 0] < -112.0) & (c[:, 1] > 1392.0) & (c[:, 1] < 1625.0)
        run = []
        for q, k in zip(c, keep):
            if k:
                run.append(q)
            elif len(run) > 3:
                pieces.append(np.array(run))
                run = []
            else:
                run = []
        if len(run) > 3:
            pieces.append(np.array(run))
    pieces = [p for p in pieces if np.linalg.norm(np.diff(p, axis=0), axis=1).sum() > 15.0]
    upper = max(pieces, key=lambda p: p[:, 1].max())
    lower = min(pieces, key=lambda p: p[:, 1].min())
    out = []
    for p, top_first in ((upper, True), (lower, True)):
        if (p[0, 1] < p[-1, 1]) == top_first:
            p = p[::-1]
        out.append(V.resample(p, 160))
    return out


# ---- Export --------------------------------------------------------------------------------------------------------
def main(parts_dir: str, head_full: str, head_web: str, out_dir: str) -> None:
    import zmouth as Z

    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    scene = Z.Scene(parts_dir, head_full)  # for the Z-Anatomy teeth and the fit into the BodyParts3D frame
    face = F.build(head_web)
    face_idx = tris(face.faces)

    # Teeth: crowns only (the roots fade over 3 mm below/above the crown's height), upper fixed, lower with the jaw.
    teeth = {"upper": [], "lower": []}
    for name, (v, faces) in scene.parts.items():
        if not name.startswith(("Upper", "Lower")) or not any(k in name for k in ("incisor", "canine", "molar")):
            continue
        b = scene.to_bp3d(v) + TEETH_SHIFT
        upper = name.startswith("Upper")
        crown = 10.0 if ("incisor" in name or "canine" in name) else (8.5 if "premolar" in name else 7.5)
        h = (b[:, 2] - b[:, 2].min()) if upper else (b[:, 2].max() - b[:, 2])
        w = 1.0 - np.clip((h - (crown - 1.5)) / 3.0, 0, 1)
        t = tris(faces)
        keep = w[t].max(axis=1) > 0.02
        teeth["upper" if upper else "lower"].append((b, w, t[keep]))

    def pack_teeth(lst):
        pos, wt, idx, off = [], [], [], 0
        for b, w, t in lst:
            used = np.unique(t)
            remap = -np.ones(len(b), int)
            remap[used] = np.arange(len(used)) + off
            pos.append(b[used])
            wt.append(w[used])
            idx.append(remap[t])
            off += len(used)
        return np.vstack(pos), np.concatenate(wt), np.vstack(idx).astype("<u4")

    files = {}

    def write(name, data: bytes):
        (out / name).write_bytes(data)
        files[name] = len(data)

    for side in ("upper", "lower"):
        pos, wt, idx = pack_teeth(teeth[side])
        write(f"teeth_{side}_pos.bin", q16(pos))
        write(f"teeth_{side}_crown.bin", np.round(wt * 255).astype("u1").tobytes())
        write(f"teeth_{side}_idx.bin", idx.tobytes())

    pal = M.palate()
    write("palate_pos.bin", q16(pal.verts))
    write("palate_idx.bin", tris(pal.faces).tobytes())

    # The back wall of the throat: a shallow half-tube along `vt2d.PHARYNX_WALL`, open to the front.
    wall = V.resample(V.PHARYNX_WALL[V.PHARYNX_WALL[:, 1] >= 1384.0], 40)
    ang = np.radians(np.linspace(-80, 80, 17))
    R = 15.0
    wv = np.array([[R * np.sin(a), y - R * (1 - np.cos(a)), z] for (y, z) in wall for a in ang])
    write("pharynx_pos.bin", q16(wv))
    write("pharynx_idx.bin", tris(M.grid_faces(len(wall), len(ang))).tobytes())

    # ---- the midline cut, as flat shapes (filled pink in the viewer, like a half-head model) ----
    from shapely.geometry import Polygon, box

    slab = np.array([[-181.0, 1462.6], [-177.8, 1462.4], [-177.5, 1465.0]] + [list(q) for q in V.PALATE[2:]]
                    + [[-128.5, 1477.0], [-128.5, 1484.0], [-140.0, 1483.5], [-155.0, 1482.5], [-168.0, 1481.5],
                       [-178.0, 1480.0], [-182.4, 1476.6], [-181.0, 1473.0]])
    wall = V.PHARYNX_WALL[V.PHARYNX_WALL[:, 1] >= 1386.0]
    back = np.vstack([wall, (wall + [10.0, 0.0])[::-1]])
    cavity = Polygon(A.ENVELOPE).intersection(box(-179.0, 1380.0, -90.0, 1520.0))
    backdrop = np.array(cavity.exterior.coords)[:-1]
    static_cut = {"palate": slab.round(2).tolist(), "wall": back.round(2).tolist(), "backdrop": backdrop.round(2).tolist()}

    # ---- poses ----
    clips = PH.clips()
    poses, pose_ids = [], {}
    for c in clips:
        for k in c.keys:
            key = json.dumps([asdict(k.pose), asdict(k.gesture) if k.gesture else None], sort_keys=True)
            if key not in pose_ids:
                pose_ids[key] = len(poses)
                poses.append((k.pose, k.gesture, k.name))
            k.pose_id = pose_ids[key]
    print(len(clips), "clips,", len(poses), "poses")

    face_frames, tongue_frames, velum_frames, routes, cut_frames, profiles, gaps = [], [], [], [], [], [], []
    rest_tongue = None
    for p, g, name in poses:
        outline = PH.outline_for(p, g)
        tm = M.tongue(p, outline)
        tv = tm.verts.copy()
        if g is not None and g.manner == "lateral":  # l: the sides of the front of the tongue drop (air goes round)
            side = np.clip((np.abs(tv[:, 0]) - 5.0) / 9.0, 0, 1)
            front = np.clip((-tv[:, 1] - 145.0) / 15.0, 0, 1)
            tv[:, 2] -= 3.5 * side * front
        if rest_tongue is None:
            rest_tongue = (tv, tm.faces)
        tongue_frames.append(tv)
        velum_frames.append(M.soft_palate(p).verts)
        fv = F.deform(face.verts, face.lower, face.front, p)
        if g is not None and g.lips == "close":  # b p m: the lips meet along the whole slit
            a, b2 = face.pairs[:, 0], face.pairs[:, 1]
            mid = 0.5 * (fv[a] + fv[b2])
            fv[a], fv[b2] = mid, mid
        if g is not None and g.lips == "labiodental":  # f: the lower lip up and back under the upper incisors
            near = np.exp(-(fv[:, 0] / 20.0) ** 4 - ((fv[:, 2] - (F.MOUTH_Z - 5.0)) / 8.0) ** 2) * face.lower * face.front
            fv[:, 1] += 5.0 * near
            fv[:, 2] += 2.5 * near
        face_frames.append(fv)
        lips = g.lips if g is not None else None
        oral = A.route(p, outline, lips, nasal=False)
        if g is not None and g.manner == "lateral":
            oral.closure = -1
            oral.half = np.maximum(oral.half, 1.0)
        nasal = A.route(p, outline, lips, nasal=True)
        routes.append({"oral": oral, "nasal": nasal})
        _, up, lo = A.solids(p, outline, lips)
        cut_frames.append({"upper_lip": up, "lower_lip": lo, "velum": V.velum(p),
                           "jaw": V.ride_jaw(SYMPHYSIS, p, 1.0),
                           "floor": V.ride_jaw(FLOOR, p, np.clip((FLOOR[:, 0] - (-110.0)) / (-170.0 - (-110.0)), 0, 1) * 0.65
                                               + 0.35)})
        profiles.append(profile(fv, face))
        gaps.append(tongue_gap(outline, p))

    # The face moves in the viewer by the same fields as `face3d.deform` (ported to JS), from each pose's jaw and lip
    # numbers, so it needs only the rest shape, which points are below the slit / on the front, and the slit's pairs.
    base = face.verts
    write("face_pos.bin", q16(base))
    write("face_idx.bin", face_idx.tobytes())
    write("face_lower.bin", face.lower.astype("u1").tobytes())
    write("face_front.bin", face.front.astype("u1").tobytes())
    write("face_pairs.bin", face.pairs.astype("<u4").tobytes())
    tv0, tf0 = rest_tongue
    write("tongue_idx.bin", tris(tf0).tobytes())
    write("tongue_frames.bin", b"".join(q16(tv) for tv in tongue_frames))
    # the root in the throat fades out (behind the soft palate's end and below the floor of the mouth's level)
    root = np.clip((tv0[:, 1] - (-126.0)) / 10.0, 0, 1) * np.clip((1458.0 - tv0[:, 2]) / 10.0, 0, 1)
    write("tongue_fade.bin", np.round((1.0 - 0.95 * root) * 255).astype("u1").tobytes())
    vel0 = M.soft_palate(V.VOWELS["rest"])
    write("velum_idx.bin", tris(vel0.faces).tobytes())
    write("velum_frames.bin", b"".join(q16(vv) for vv in velum_frames))

    def route_json(r: A.Route):
        return {"p": np.round(r.points, 1).tolist(), "h": np.round(r.half, 2).tolist(), "closure": r.closure,
                "narrow": r.narrow, "exit": r.exit}

    meta = {
        "center": CENTER.tolist(),
        "counts": {"face": len(base), "tongue": len(tv0), "velum": len(vel0.verts)},
        "jaw": {"center": V.JAW_CENTER.tolist(), "max_deg": V.JAW_MAX_DEG, "slide": V.JAW_SLIDE},
        "eyes": [e.tolist() for e in EYES], "eye_r": EYE_R, "glottis": A.GLOTTIS.tolist(),
        "mouth": {"z": F.MOUTH_Z, "corner": F.CORNER_X},
        "poses": [{"name": n, "jaw": p.jawOpen, "round": p.lipRound, "spread": p.lipSpread, "velum": p.velum, "gap": gp,
                   "lips": (g.lips if g is not None and g.lips else ""),
                   "lateral": bool(g is not None and g.manner == "lateral"),
                   "oral": route_json(r["oral"]), "nasal": route_json(r["nasal"])}
                  for (p, g, n), r, gp in zip(poses, routes, gaps)],
        "clips": [],
        "files": files,
        "cut_static": static_cut,
        "cut": [{k: np.round(v, 2).tolist() for k, v in c.items()} for c in cut_frames],
        "profile": [[np.round(q, 2).tolist() for q in pr] for pr in profiles],
    }
    for c in clips:
        ini = next((i for i in PH.INITIAL if c.label.startswith(i) and c.label != i
                    and c.keys[1].name.split("·")[0] == i), None)
        meta["clips"].append({
            "label": c.label, "hanzi": c.hanzi, "group": "initial" if ini else "final", "initial": ini,
            "text": describe(ini, c.label),
            "keys": [{"pose": k.pose_id, "name": k.name, "move": k.move, "hold": k.hold, "air": k.air,
                      "voiced": k.voiced} for k in c.keys],
        })
    (out / "meta.json").write_text(json.dumps(meta, ensure_ascii=False, separators=(",", ":")))
    # artifacts serve no raw binary: all the arrays go in one JSON file as base64
    import base64

    packed = {name: base64.b64encode((out / name).read_bytes()).decode() for name in files}
    (out / "geometry.json").write_text(json.dumps(packed, separators=(",", ":")))
    for name in files:
        (out / name).unlink()
    total = (out / "geometry.json").stat().st_size + (out / "meta.json").stat().st_size
    print("written", len(files) + 1, "files,", round(total / 1e6, 2), "MB")


if __name__ == "__main__":
    main(*sys.argv[1:5])
