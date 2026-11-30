"""The mouth from published anatomy, not hand-made shapes (owner 2026-11-29: "一から全部自分で作るんじゃなくて、元の…
データとか画像とかを資料を参考して作って"): the teeth, gums, jaw, palate, soft palate, uvula, tongue, pharynx and the
muscles of the lips, cheeks and tongue are Z-Anatomy's (CC BY-SA 4.0, built on BodyParts3D); the skin is BodyParts3D's
head (`head_shell.py`), fitted onto Z-Anatomy by matching the same person's mandible and maxillae (similarity
transform by ICP: scale 0.957, 5.2°, median gap 1.8 mm).

    venv-blender/bin/python assemble_z.py <Z-Anatomy Startup.blend> <BP3D obj dir> <head.obj> <out dir>

writes <out dir>/<part>.npz (v in mm in Z-Anatomy's frame, faces) and bp3d_to_z.json.
"""
import json
import os
import sys

import bpy  # noqa: I001 — bpy first
import numpy as np

BLEND, BP3D, HEAD, OUT = sys.argv[1:5]
os.makedirs(OUT, exist_ok=True)

TEETH = [f"{jaw} {name}{side}" for jaw in ("Upper", "Lower") for side in (".r", ".l") for name in
         ("medial incisor", "lateral incisor", "canine", "first premolar", "second premolar", "first molar tooth",
          "second molar tooth")]
PARTS = ["Mandible", "Maxilla.r", "Maxilla.l", "Palatine bone.r", "Palatine bone.l", "Gingiva", "Soft palate",
         "Uvula of palate", "Tongue", "Hyoid bone", "Epiglottis", "Oropharynx", "Nasopharynx"] + TEETH
MUSCLES = [f"{m}{side}" for side in (".r", ".l") for m in (
    "Orbicularis oris muscle", "Bucinator", "Risorius muscle", "Zygomaticus major muscle", "Zygomaticus minor muscle",
    "Depressor anguli oris", "Depressor labii inferioris", "Mentalis muscle", "Levator labii superioris",
    "Levator anguli oris", "Genioglossus muscle", "Hyoglossus muscle", "Superficial part of masseter",
    "Anterior belly of digastric muscle", "Mylohyoid muscle")]


def save(name, v, faces):
    flat = np.array([i for f in faces for i in f], np.int32)
    lens = np.array([len(f) for f in faces], np.int32)
    np.savez(os.path.join(OUT, name + ".npz"), v=v, flat=flat, lens=lens)


def load_obj(path):
    v, f = [], []
    for line in open(path, encoding="latin-1"):
        if line.startswith("v "):
            v.append([float(t) for t in line.split()[1:4]])
        elif line.startswith("f "):
            f.append([int(t.split("/")[0]) - 1 for t in line.split()[1:]])
    return np.array(v), f


bpy.ops.wm.open_mainfile(filepath=BLEND, load_ui=False, use_scripts=False)
dg = bpy.context.evaluated_depsgraph_get()
got = {}
for n in PARTS + MUSCLES:
    o = bpy.data.objects.get(n)
    if o is None:
        print("missing", n)
        continue
    ev = o.evaluated_get(dg)
    me = ev.to_mesh()
    mw = np.array(o.matrix_world)
    v = np.array([tuple(x.co) for x in me.vertices], float)
    v = (np.c_[v, np.ones(len(v))] @ mw.T)[:, :3] * 1000.0
    faces = [list(p.vertices) for p in me.polygons]
    ev.to_mesh_clear()
    save(n, v, faces)
    got[n] = v

# Fit BodyParts3D onto Z-Anatomy with the same person's mandible and maxillae.
from scipy.spatial import cKDTree  # noqa: E402


def umeyama(a, b):
    ma, mb = a.mean(0), b.mean(0)
    a0, b0 = a - ma, b - mb
    u, sv, vt = np.linalg.svd(b0.T @ a0 / len(a))
    d = np.eye(3)
    d[2, 2] = np.sign(np.linalg.det(u @ vt))
    r = u @ d @ vt
    s = np.trace(np.diag(sv) @ d) / (a0 ** 2).sum(1).mean()
    return s, r, mb - s * r @ ma


src = np.vstack([load_obj(os.path.join(BP3D, f + ".obj"))[0] for f in ("FJ3289", "FJ3375", "FJ3269")])
dst = np.vstack([got["Mandible"], got["Maxilla.r"], got["Maxilla.l"]])
tree = cKDTree(dst)
s, r, t = 1.0, np.eye(3), dst.mean(0) - src.mean(0)
for _ in range(60):
    d, idx = tree.query((s * (r @ src.T)).T + t)
    keep = d < np.percentile(d, 90)
    s, r, t = umeyama(src[keep], dst[idx[keep]])
d, _ = tree.query((s * (r @ src.T)).T + t)
fit = {"s": s, "R": r.tolist(), "t": t.tolist(), "median_mm": float(np.median(d))}
json.dump(fit, open(os.path.join(OUT, "bp3d_to_z.json"), "w"), indent=1)
hv, hf = load_obj(HEAD)
save("Skin", (s * (r @ hv.T)).T + t, hf)
print("fit", {k: (round(v, 4) if isinstance(v, float) else v) for k, v in fit.items() if k != "R"})
