"""The face around the mouth for the 3D coach: the real head skin (`head_shell.py`, BodyParts3D) with the lips shaped
on it and a slit between them, moved by the same 0…1 numbers as `ArticulatorPose` (owner 2026-11-29: the lips must
belong to the face — "唇が浮いてるからこれおかしい" — and the cheeks and jaw must move as when speaking).

Every vertex moves by smooth fields, so each pose is a morph target of one mesh:
- jawOpen: the chin, the lower lip and the jaw's skin turn with the mandible (`vt2d.ride_jaw`); the cheeks stretch
  between (weight falling off above the mouth corners, behind the jaw's angle and down the neck).
- lipRound: the lips push forward (up to 6 mm, as `vt2d`) and the corners come in (≈ a third of the mouth's width,
  the range lip-tracking studies report for rounded vs spread vowels).
- lipSpread: the corners go out, back and a little up, and the cheeks lift (zygomaticus / risorius).
The upper and lower lip meet on the slit at rest; the slit opens when the jaw drops or the lips round apart.
"""
from __future__ import annotations

import math
from dataclasses import dataclass

import numpy as np

import vt2d as V

MOUTH_Z = 1446.0  # the line between the lips at the midline (the real profile's stomion)
CORNER_X = 23.5  # half the mouth's width at rest
UPPER_RED = 7.5  # height of the upper lip's red at the middle (mm)
LOWER_RED = 9.0


def load_obj(path: str) -> tuple[np.ndarray, list]:
    verts, faces = [], []
    for line in open(path, encoding="utf-8"):
        if line.startswith("v "):
            verts.append([float(t) for t in line.split()[1:4]])
        elif line.startswith("f "):
            faces.append([int(t.split("/")[0]) - 1 for t in line.split()[1:]])
    return np.array(verts), faces


def smoothstep(a: float, b: float, x):
    t = np.clip((np.asarray(x, float) - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def slit_z(x):
    """The line between the lips: level in the middle, the corners 0.8 mm higher."""
    return MOUTH_Z + 0.8 * np.clip(np.abs(x) / CORNER_X, 0, 1) ** 2


@dataclass
class Face:
    verts: np.ndarray
    faces: list
    lower: np.ndarray  # bool per vertex: below the slit (moves with the jaw fully)
    red: np.ndarray  # 0…1 per vertex: the lips' red (for the colour)
    front: np.ndarray  # bool per vertex: on the face's front around the mouth
    pairs: np.ndarray = None  # (k, 2): each point on the slit's upper side and its copy on the lower side


def build(head_obj: str) -> Face:
    v, f = load_obj(head_obj)
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    front = (y < -150) & (np.abs(x) < 45) & (z > 1415) & (z < 1480)
    zs = slit_z(x)
    inside = np.abs(x) <= CORNER_X
    shape = np.sqrt(np.clip(1 - (x / CORNER_X) ** 2, 0, 1))
    # The lips' red: from the slit up (upper) and down (lower), thinning to the corners.
    up_red = front & inside & (z >= zs) & (z <= zs + UPPER_RED * shape ** 0.6 + 0.4)
    lo_red = front & inside & (z < zs) & (z >= zs - LOWER_RED * shape ** 0.7 - 0.4)
    # Shape the lips: a crease along the slit, the red lips full, a small ridge on the upper lip's border.
    d_up = np.clip((z - zs) / np.maximum(UPPER_RED * shape ** 0.6, 1.0), 0, 1)
    d_lo = np.clip((zs - z) / np.maximum(LOWER_RED * shape ** 0.7, 1.0), 0, 1)
    fall = smoothstep(CORNER_X + 3, CORNER_X - 4, np.abs(x))
    push = np.zeros(len(v))
    push += np.where(up_red, 1.4 * np.sin(np.pi * d_up) * fall, 0)
    push += np.where(lo_red, 1.7 * np.sin(np.pi * d_lo) * fall, 0)
    crease = np.exp(-((z - zs) / 1.1) ** 2) * fall * front
    push -= 1.6 * crease
    border = np.exp(-((z - (zs + UPPER_RED * shape ** 0.6)) / 0.9) ** 2) * fall * front * (z > zs)
    push += 0.5 * border
    v = v.copy()
    v[:, 1] -= push  # forward is −y
    red = np.clip(up_red * 1.0 + lo_red * 1.0, 0, 1) * fall
    # Open a slit: faces are upper or lower by their centre; vertices used by both get a copy for the lower faces.
    centre_z = np.array([v[fc, 2].mean() for fc in f])
    centre_x = np.array([v[fc, 0].mean() for fc in f])
    centre_y = np.array([v[fc, 1].mean() for fc in f])
    in_mouth = (np.abs(centre_x) < CORNER_X - 0.6) & (centre_y < -165) & (np.abs(centre_z - slit_z(centre_x)) < 4)
    lower_face = in_mouth & (centre_z < slit_z(centre_x))
    upper_face = in_mouth & ~lower_face
    used_up = np.zeros(len(v), bool)
    for fi in np.where(upper_face)[0]:
        used_up[f[fi]] = True
    copies = {}
    faces = []
    for fi, fc in enumerate(f):
        if lower_face[fi]:
            new = []
            for vi in fc:
                if used_up[vi]:
                    if vi not in copies:
                        copies[vi] = len(v) + len(copies)
                    new.append(copies[vi])
                else:
                    new.append(vi)
            faces.append(new)
        else:
            faces.append(fc)
    if copies:
        src = np.array(list(copies.keys()))
        v = np.vstack([v, v[src]])
        red = np.concatenate([red, red[src]])
        front = np.concatenate([front, front[src]])
    lower = v[:, 2] < slit_z(v[:, 0])
    if copies:
        lower[len(lower) - len(copies):] = True
        lower[src] = False
    pairs = np.array([[a, b] for a, b in copies.items()], dtype=int).reshape(-1, 2)
    return Face(v, faces, lower, soften(red, faces, len(v)), front, pairs)


def soften(values: np.ndarray, faces: list, n: int, rounds: int = 3) -> np.ndarray:
    """Blur a per-point value over the mesh (each round: half its own, half its neighbours' mean), so the lips' red has
    a soft edge instead of the mesh's stair steps."""
    from scipy.sparse import coo_matrix

    rows, cols = [], []
    for fc in faces:
        for i in range(len(fc)):
            rows += [fc[i], fc[(i + 1) % len(fc)]]
            cols += [fc[(i + 1) % len(fc)], fc[i]]
    adj = coo_matrix((np.ones(len(rows)), (rows, cols)), shape=(n, n)).tocsr()
    adj.data[:] = 1.0
    deg = np.maximum(np.asarray(adj.sum(axis=1)).ravel(), 1.0)
    out = values.astype(float)
    for _ in range(rounds):
        out = 0.5 * out + 0.5 * (adj @ out) / deg
    return out


def jaw_weight(y, z):
    """How much a point at the midline turns with the jaw: fully at the chin, 0.35 at the tongue's root (as the tongue
    in `vt2d`), nothing behind the jaw's angle or at the bottom of the neck."""
    ap = (0.35 + 0.65 * np.clip((np.asarray(y) + 110.0) / -60.0, 0, 1)) * smoothstep(-86.0, -104.0, y)
    return ap * smoothstep(1386.0, 1414.0, z)


def deform(v: np.ndarray, lower: np.ndarray, front: np.ndarray, p: V.Pose) -> np.ndarray:
    """Move points (any mesh around the mouth: the skin, the cut faces) by the pose's fields."""
    v = v.copy()
    x, y, z = v[:, 0], v[:, 1], v[:, 2]
    zc = MOUTH_Z
    # Lips: rounding pushes them forward and brings the corners in; spreading the other way and up.
    r = np.sqrt((x / (CORNER_X + 6)) ** 2 + ((z - zc) / 16.0) ** 2)
    near = np.exp(-(r / 0.9) ** 2) * front
    corner = np.exp(-(((np.abs(x) - CORNER_X) / 9.0) ** 2) - ((z - zc) / 9.0) ** 2) * front
    edge = np.exp(-((z - slit_z(x)) / 3.5) ** 2) * front * (np.abs(x) < CORNER_X + 2)
    # Rounding purses the whole mouth toward the middle: flat across the lips, fading into the cheeks, so the corners
    # come in by about a third (lip-tracking: the mouth ≈ 30–35 mm wide for [u] against ≈ 50 mm spread).
    purse = np.exp(-(np.abs(x) / (CORNER_X + 8)) ** 4 - ((z - zc) / 14.0) ** 2) * front
    dx = -0.45 * x * purse * p.lipRound + 0.13 * x * corner * p.lipSpread
    dy = -6.0 * near * p.lipRound + 2.6 * corner * p.lipSpread
    # Rounded lips leave a small round opening in the middle (≈ 4 mm high, ≈ 15 mm wide for [u]) and stay closed
    # toward the corners; spread lips thin.
    sign = np.where(lower, -1.0, 1.0)
    hole = np.clip(1 - (x / 11.0) ** 2, 0, 1) ** 0.6
    dz = sign * edge * (2.0 * hole * p.lipRound - 0.6 * p.lipSpread) + 1.2 * corner * p.lipSpread
    dy -= 1.2 * edge * p.lipRound
    # Cheeks: lifted by the smile muscles when spreading, drawn in a little when rounding.
    cheek = np.exp(-(((np.abs(x) - 32) / 10.0) ** 2) - ((z - 1462) / 12.0) ** 2) * (y < -120)
    dz += 1.5 * cheek * p.lipSpread
    dx += np.sign(x) * cheek * (0.8 * p.lipSpread - 1.0 * p.lipRound)
    v[:, 0] += dx
    v[:, 1] += dy
    v[:, 2] += dz
    # Jaw: the lower lip and chin turn with the mandible; the cheeks stretch.
    zs = slit_z(v[:, 0])
    # between the corners the slit decides (the upper lip stays, the lower lip goes); beyond them the cheeks blend
    w_vert = np.where(np.abs(v[:, 0]) <= CORNER_X, np.where(lower, 1.0, 0.0), smoothstep(zs + 3, zs - 20, v[:, 2]))
    w = w_vert * jaw_weight(v[:, 1], v[:, 2])
    if p.jawOpen:
        v[:, 1:] = V.ride_jaw(v[:, 1:], p, w)
    return v


def pose_verts(face: Face, p: V.Pose) -> np.ndarray:
    return deform(face.verts, face.lower, face.front, p)


if __name__ == "__main__":
    import sys

    face = build(sys.argv[1])
    print("verts", len(face.verts), "faces", len(face.faces), "lower", int(face.lower.sum()), "red", int((face.red > 0).sum()))
    for name in ("rest", "a", "i", "u"):
        pv = pose_verts(face, V.VOWELS[name])
        mid = (np.abs(pv[:, 0]) < 1.0) & (pv[:, 1] < -175)
        print(name, "moved max mm", round(float(np.linalg.norm(pv - face.verts, axis=1).max()), 1))
