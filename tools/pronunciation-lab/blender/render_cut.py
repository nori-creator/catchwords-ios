"""Render the half-head cut at the midline (`zmouth`): the right half of the head kept, the cut filled with flesh,
the mouth and throat open, the far side of the mouth (teeth, gums, the tongue's side) visible through the air.

    venv-blender/bin/python render_cut.py <parts dir> <head.obj> <out prefix> <pose> [views…] [--samples N] [--size N]
"""
import sys
from pathlib import Path

import bpy  # noqa: I001 — bpy first
import bmesh
import numpy as np
from mathutils import Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import vt2d as V  # noqa: E402
import zmouth as Z  # noqa: E402

args = sys.argv[1:]
PARTS, HEAD, OUT, POSE = args[0], args[1], args[2], args[3]
SAMPLES = int(args[args.index("--samples") + 1]) if "--samples" in args else 32
SIZE = int(args[args.index("--size") + 1]) if "--size" in args else 600
VIEWS = [a for a in args[4:] if not a.startswith("--") and not a.isdigit()] or ["side", "three_quarter"]

SRGB = {"tongue": (0.90, 0.34, 0.34), "gum": (0.96, 0.64, 0.64), "bone": (0.98, 0.95, 0.88),
        "soft": (0.92, 0.50, 0.52), "tooth": (1.0, 0.99, 0.96), "skin": (0.98, 0.82, 0.72),
        "flesh": (0.96, 0.72, 0.62), "air": (0.42, 0.10, 0.14), "lips": (0.90, 0.45, 0.46)}
LIN = {k: tuple(c ** 2.2 for c in v) for k, v in SRGB.items()}
SHOW = {"Tongue": "tongue", "Gingiva": "gum", "Mandible": "bone", "Maxilla.r": "bone", "Maxilla.l": "bone",
        "Palatine bone.r": "bone", "Palatine bone.l": "bone", "Soft palate": "soft", "Uvula of palate": "soft",
        "Epiglottis": "soft"}

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
CENTRE = np.array([0.0, -55.0, 1525.0])


def mat(name, rgb, glow=0.25, rough=0.55):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*rgb, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Emission Color"].default_value = (*rgb, 1)
    b.inputs["Emission Strength"].default_value = glow
    return m


def skin_mat():
    """Skin with the lips' red from the face's mask (a point attribute)."""
    m = bpy.data.materials.new("skin")
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes["Principled BSDF"]
    attr = nt.nodes.new("ShaderNodeAttribute")
    attr.attribute_name = "red"
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.inputs["A"].default_value = (*LIN["skin"], 1)
    mix.inputs["B"].default_value = (*LIN["lips"], 1)
    nt.links.new(attr.outputs["Fac"], mix.inputs["Factor"])
    nt.links.new(mix.outputs["Result"], b.inputs["Base Color"])
    b.inputs["Roughness"].default_value = 0.5
    b.inputs["Subsurface Weight"].default_value = 0.2
    b.inputs["Subsurface Radius"].default_value = (1.0, 0.4, 0.3)
    return m


def mesh_obj(name, v, faces, materials, red=None, cut=False, cap=True, smooth=0):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(p) for p in (np.asarray(v) - CENTRE)], [], [list(f) for f in faces])
    me.update()
    if red is not None:
        a = me.attributes.new(name="red", type="FLOAT", domain="POINT")
        a.data.foreach_set("value", np.asarray(red, np.float32))
    for m in materials:
        me.materials.append(m)
    for p in me.polygons:
        p.use_smooth = True
    if cut:
        bm = bmesh.new()
        bm.from_mesh(me)
        res = bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], dist=1e-4,
                                     plane_co=(-CENTRE[0], 0, 0), plane_no=(1, 0, 0), clear_outer=True)
        edges = [e for e in res["geom_cut"] if isinstance(e, bmesh.types.BMEdge)]
        if cap and edges:
            made = bmesh.ops.triangle_fill(bm, use_beauty=True, edges=edges, normal=(1, 0, 0))
            for f in made["geom"]:
                if isinstance(f, bmesh.types.BMFace):
                    f.material_index = 1
                    f.smooth = False
        bm.to_mesh(me)
        bm.free()
    ob = bpy.data.objects.new(name, me)
    sc.collection.objects.link(ob)
    if smooth:
        mod = ob.modifiers.new("smooth", "SUBSURF")
        mod.levels = mod.render_levels = smooth
    return ob


def plane(name, yz, faces, x, material):
    v = np.c_[np.full(len(yz), x), yz]
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(p) for p in (v - CENTRE)], [], [list(f) for f in faces])
    me.update()
    me.materials.append(material)
    ob = bpy.data.objects.new(name, me)
    sc.collection.objects.link(ob)
    return ob


scene = Z.Scene(PARTS, HEAD)
pose = V.VOWELS[POSE]
posed = scene.posed(pose)
flesh, air, head = Z.flesh_and_air(posed)

# The skin: the right half, open at the cut (the flesh plane closes it).
sv, sf = posed["Skin"]
mesh_obj("Skin", sv, sf, [skin_mat()], red=scene.face.red, cut=True, cap=False)
for name, kind in SHOW.items():
    v, faces = posed[name]
    mesh_obj(name, v, faces, [mat(name, LIN[kind])], cut=True, cap=False, smooth=1 if kind in ("tongue", "soft") else 0)
    # the cut face, from the exact midline section (more robust than filling the mesh's cut)
    sec, _ = Z.section(v, faces)
    if sec is not None and not sec.is_empty:
        cy, cf = Z.triangulate(sec.buffer(0))
        plane(name + " cut", cy, cf, 0.03, mat(name + " cut", LIN[kind], 0.45, 0.8))
for name, item in posed.items():
    if name.startswith(("Upper", "Lower")) and ("incisor" in name or "canine" in name or "molar" in name):
        v, faces = item
        if v[:, 0].mean() < 0:  # the right half's teeth
            mesh_obj(name, v, faces, [mat(name, LIN["tooth"], 0.2, 0.3)])

# The cut face: flesh, and behind the air the far wall of the mouth and throat.
fy, ff = Z.triangulate(flesh)
plane("Flesh", fy, ff, -0.05, mat("flesh", LIN["flesh"], 0.35, 0.8))
far, _ = Z.section(sv, sf, x0=-26.0)
if far is not None and not air.is_empty:
    back = air.buffer(2.0).intersection(far)
    if not back.is_empty:
        by, bf = Z.triangulate(back)
        plane("Air wall", by, bf, -26.0, mat("air", LIN["air"], 0.15, 0.7))

world = bpy.data.worlds.new("w")
sc.world = world
world.use_nodes = True
world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.93, 0.95, 0.98, 1)
world.node_tree.nodes["Background"].inputs["Strength"].default_value = 1.0


def area(loc, energy, size):
    bpy.ops.object.light_add(type="AREA", location=loc)
    lt = bpy.context.active_object
    lt.data.energy, lt.data.size = energy, size
    lt.rotation_euler = (Vector((0, 0, 0)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()


area((260, -200, 200), 2.2e5, 260)
area((300, 150, 0), 1.0e5, 300)
area((-200, -250, 80), 6e4, 300)

CAMS = {"side": (330, 0, 10), "three_quarter": (250, -230, 60), "front_left": (120, -330, 30)}
sc.render.engine = "CYCLES"
sc.cycles.device = "CPU"
sc.cycles.samples = SAMPLES
sc.cycles.use_denoising = True
sc.view_settings.view_transform = "Standard"
sc.render.resolution_x = sc.render.resolution_y = SIZE
for view in VIEWS:
    bpy.ops.object.camera_add(location=CAMS[view])
    cam = bpy.context.active_object
    cam.rotation_euler = (Vector((0, 0, 0)) - Vector(CAMS[view])).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = 70
    sc.camera = cam
    sc.render.filepath = f"{OUT}_{POSE}_{view}.png"
    bpy.ops.render.render(write_still=True)
    print("saved", sc.render.filepath)
