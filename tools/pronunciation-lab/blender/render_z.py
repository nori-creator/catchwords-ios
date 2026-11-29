"""Preview the Z-Anatomy mouth in the real head (`assemble_z.py` output): see-through ("xray") or cut at the midline
("cut", the right half kept, the face to the left).

    venv-blender/bin/python render_z.py <parts dir> <out prefix> <xray|cut> [views…] [--muscles] [--samples N] [--size N]
"""
import math
import sys
from pathlib import Path

import bpy  # noqa: I001 — bpy first
import bmesh
import numpy as np
from mathutils import Vector

args = sys.argv[1:]
PARTS, OUT, MODE = Path(args[0]), args[1], args[2]
MUSCLES = "--muscles" in args
SAMPLES = int(args[args.index("--samples") + 1]) if "--samples" in args else 32
SIZE = int(args[args.index("--size") + 1]) if "--size" in args else 600
VIEWS = [a for a in args[3:] if not a.startswith("--") and not a.isdigit()] or ["side", "three_quarter"]

SRGB = {"tongue": (0.90, 0.33, 0.33), "gum": (0.96, 0.62, 0.62), "bone": (0.97, 0.93, 0.84),
        "soft": (0.90, 0.45, 0.48), "tooth": (1.0, 0.99, 0.95), "skin": (0.98, 0.83, 0.74),
        "muscle": (0.80, 0.30, 0.30), "pharynx": (0.92, 0.55, 0.55)}
LIN = {k: tuple(c ** 2.2 for c in v) for k, v in SRGB.items()}


def kind(name):
    if "incisor" in name or "canine" in name or "premolar" in name or "molar" in name:
        return "tooth"
    if name in ("Mandible", "Hyoid bone") or name.startswith(("Maxilla", "Palatine")):
        return "bone"
    if name == "Gingiva":
        return "gum"
    if name in ("Soft palate", "Uvula of palate", "Epiglottis"):
        return "soft"
    if name == "Tongue":
        return "tongue"
    if name in ("Oropharynx", "Nasopharynx"):
        return "pharynx"
    if name == "Skin":
        return "skin"
    return "muscle"


bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene


def soft_mat(name, rgb, glow=0.3, alpha=1.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*rgb, 1)
    b.inputs["Roughness"].default_value = 0.5
    b.inputs["Emission Color"].default_value = (*rgb, 1)
    b.inputs["Emission Strength"].default_value = glow
    b.inputs["Alpha"].default_value = alpha
    return m


def xray_mat():
    m = bpy.data.materials.new("skin xray")
    m.use_nodes = True
    nt = m.node_tree
    out = nt.nodes["Material Output"]
    nt.nodes.remove(nt.nodes["Principled BSDF"])
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.45
    sh = nt.nodes.new("ShaderNodeBsdfPrincipled")
    sh.inputs["Base Color"].default_value = (*LIN["skin"], 1)
    sh.inputs["Roughness"].default_value = 0.5
    op = nt.nodes.new("ShaderNodeMath")
    op.operation = "MULTIPLY_ADD"
    op.inputs[1].default_value = 0.8
    op.inputs[2].default_value = 0.12
    nt.links.new(lw.outputs["Facing"], op.inputs[0])
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(op.outputs[0], mix.inputs["Fac"])
    nt.links.new(tr.outputs["BSDF"], mix.inputs[1])
    nt.links.new(sh.outputs["BSDF"], mix.inputs[2])
    nt.links.new(mix.outputs["Shader"], out.inputs["Surface"])
    return m


centre = None
objects = []
for f in sorted(PARTS.glob("*.npz")):
    name = f.stem
    k = kind(name)
    if k == "muscle" and not MUSCLES:
        continue
    if k == "pharynx":
        continue
    d = np.load(f)
    v, flat, lens = d["v"], d["flat"], d["lens"]
    faces = np.split(flat, np.cumsum(lens)[:-1])
    if centre is None:
        centre = np.array([0.0, -60.0, 1530.0])
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(p) for p in (v - centre)], [], [list(x) for x in faces])
    me.update()
    ob = bpy.data.objects.new(name, me)
    sc.collection.objects.link(ob)
    if k == "skin":
        ob.data.materials.append(xray_mat() if MODE == "xray" else soft_mat("skin", LIN["skin"], 0.15))
    else:
        ob.data.materials.append(soft_mat(name, LIN[k], 0.3 if k != "muscle" else 0.2,
                                          alpha=1.0 if k != "muscle" else 0.55))
    ob.data.materials.append(soft_mat(name + " cut", tuple(min(1, c * 1.1 + 0.05) for c in LIN[k]), 0.5))
    for p in me.polygons:
        p.use_smooth = True
    if MODE == "cut":
        bm = bmesh.new()
        bm.from_mesh(me)
        res = bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], dist=1e-4,
                                     plane_co=(0, 0, 0), plane_no=(1, 0, 0), clear_outer=True)
        cut = [e for e in res["geom_cut"] if isinstance(e, bmesh.types.BMEdge)]
        if cut and k != "skin":
            made = bmesh.ops.triangle_fill(bm, use_beauty=True, edges=cut, normal=(1, 0, 0))
            for fc in made["geom"]:
                if isinstance(fc, bmesh.types.BMFace):
                    fc.material_index = 1
                    fc.smooth = False
        bm.to_mesh(me)
        bm.free()
    if k in ("tongue", "soft", "gum"):
        mod = ob.modifiers.new("smooth", "SUBSURF")
        mod.levels = mod.render_levels = 1 if MODE == "cut" else 2
    objects.append(ob)

world = bpy.data.worlds.new("w")
sc.world = world
world.use_nodes = True
world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.86, 0.89, 0.93, 1)
world.node_tree.nodes["Background"].inputs["Strength"].default_value = 1.0


def area(loc, energy, size):
    bpy.ops.object.light_add(type="AREA", location=loc)
    lt = bpy.context.active_object
    lt.data.energy, lt.data.size = energy, size
    lt.rotation_euler = (Vector((0, 0, 0)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()


area((220, -260, 220), 2.5e5, 250)
area((300, 100, 60), 1.2e5, 300)
area((-260, -120, 60), 6e4, 300)

CAMS = {"side": (380, 10, 15), "three_quarter": (270, -270, 90), "front": (0, -400, 15),
        "side_close": (210, 0, 5), "top": (60, -60, 300)}
sc.render.engine = "CYCLES"
sc.cycles.device = "CPU"
sc.cycles.samples = SAMPLES
sc.cycles.use_denoising = True
sc.cycles.transparent_max_bounces = 24
sc.view_settings.view_transform = "Standard"
sc.render.resolution_x = sc.render.resolution_y = SIZE
for view in VIEWS:
    bpy.ops.object.camera_add(location=CAMS[view])
    cam = bpy.context.active_object
    cam.rotation_euler = (Vector((0, 0, 0)) - Vector(CAMS[view])).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = 70
    sc.camera = cam
    sc.render.filepath = f"{OUT}_{MODE}_{view}.png"
    bpy.ops.render.render(write_still=True)
    print("saved", sc.render.filepath)
