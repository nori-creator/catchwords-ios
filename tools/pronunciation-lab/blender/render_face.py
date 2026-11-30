"""Render the whole mouth in the real face: a see-through ("X-ray") head with the lips as part of the face, and the
tongue, teeth and palates inside, for a pose (`face3d` + `mouth3d`).

    venv-blender/bin/python render_face.py <head.obj> <out prefix> <pose> [views…] [--samples N] [--size N]
"""
import math
import sys
from pathlib import Path

import bpy  # noqa: I001 — bpy first
from mathutils import Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import face3d as F  # noqa: E402
import mouth3d as M  # noqa: E402
import vt2d as V  # noqa: E402

args = sys.argv[1:]
HEAD, OUT, POSE = args[0], args[1], args[2]
SAMPLES = int(args[args.index("--samples") + 1]) if "--samples" in args else 32
SIZE = int(args[args.index("--size") + 1]) if "--size" in args else 600
VIEWS = [a for a in args[3:] if not a.startswith("--") and not a.isdigit()] or ["side", "three_quarter", "front"]

SRGB = {  # illustration colours (sRGB)
    "tongue": (0.90, 0.33, 0.33), "upper_gum": (0.97, 0.70, 0.68), "lower_gum": (0.97, 0.70, 0.68),
    "palate": (0.96, 0.64, 0.61), "soft_palate": (0.93, 0.52, 0.53), "upper_teeth": (1.0, 1.0, 0.98),
    "lower_teeth": (1.0, 1.0, 0.98), "skin": (0.98, 0.84, 0.76), "lips": (0.90, 0.47, 0.48),
}
LIN = {k: tuple(c ** 2.2 for c in v) for k, v in SRGB.items()}

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
centre = Vector((0.0, -150.0, 1455.0))


def soft(name, rgb, glow=0.35):
    """Matte colour that keeps its hue in shadow: a diffuse surface plus a little of its own colour as light."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*rgb, 1)
    b.inputs["Roughness"].default_value = 0.55
    b.inputs["Emission Color"].default_value = (*rgb, 1)
    b.inputs["Emission Strength"].default_value = glow
    return m


def xray_skin():
    """See-through skin, denser at the outline (facing), the lips' red more solid."""
    m = bpy.data.materials.new("skin")
    m.use_nodes = True
    nt = m.node_tree
    out = nt.nodes["Material Output"]
    nt.nodes.remove(nt.nodes["Principled BSDF"])
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.45
    attr = nt.nodes.new("ShaderNodeAttribute")
    attr.attribute_name = "red"
    col = nt.nodes.new("ShaderNodeMix")
    col.data_type = "RGBA"
    col.inputs["A"].default_value = (*LIN["skin"], 1)
    col.inputs["B"].default_value = (*LIN["lips"], 1)
    nt.links.new(attr.outputs["Fac"], col.inputs["Factor"])
    face_shader = nt.nodes.new("ShaderNodeBsdfPrincipled")
    face_shader.inputs["Roughness"].default_value = 0.5
    nt.links.new(col.outputs["Result"], face_shader.inputs["Base Color"])
    nt.links.new(col.outputs["Result"], face_shader.inputs["Emission Color"])
    face_shader.inputs["Emission Strength"].default_value = 0.05
    # opacity = 0.18 in the middle of the face … 0.93 at the outline; the lips at least 0.8
    op = nt.nodes.new("ShaderNodeMath")
    op.operation = "MULTIPLY_ADD"
    op.inputs[1].default_value = 0.75
    op.inputs[2].default_value = 0.18
    nt.links.new(lw.outputs["Facing"], op.inputs[0])
    lipop = nt.nodes.new("ShaderNodeMath")
    lipop.operation = "MAXIMUM"
    lipmul = nt.nodes.new("ShaderNodeMath")
    lipmul.operation = "MULTIPLY"
    lipmul.inputs[1].default_value = 0.8
    nt.links.new(attr.outputs["Fac"], lipmul.inputs[0])
    nt.links.new(op.outputs[0], lipop.inputs[0])
    nt.links.new(lipmul.outputs[0], lipop.inputs[1])
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(lipop.outputs[0], mix.inputs["Fac"])
    nt.links.new(tr.outputs["BSDF"], mix.inputs[1])
    nt.links.new(face_shader.outputs["BSDF"], mix.inputs[2])
    nt.links.new(mix.outputs["Shader"], out.inputs["Surface"])
    return m


def add_mesh(name, verts, faces, mat, smooth_levels=0, attr=None):
    me = bpy.data.meshes.new(name)
    vv = verts - [centre.x, centre.y, centre.z]
    me.from_pydata([tuple(p) for p in vv], [], [list(f) for f in faces])
    me.update()
    if attr is not None:
        a = me.attributes.new(name="red", type="FLOAT", domain="POINT")
        a.data.foreach_set("value", attr.astype(np.float32))
    ob = bpy.data.objects.new(name, me)
    sc.collection.objects.link(ob)
    ob.data.materials.append(mat)
    for poly in me.polygons:
        poly.use_smooth = True
    if smooth_levels:
        mod = ob.modifiers.new("smooth", "SUBSURF")
        mod.levels = mod.render_levels = smooth_levels
    return ob


import numpy as np  # noqa: E402

pose = V.VOWELS[POSE]
face = F.build(HEAD)
add_mesh("head", F.pose_verts(face, pose), face.faces, xray_skin(), attr=face.red)
for name, mesh in M.build(pose, split=False).items():
    if name == "lips":
        continue  # the lips are the face's own now
    add_mesh(name, mesh.verts, mesh.faces + mesh.cut, soft(name, LIN[name]),
             smooth_levels={"tongue": 2, "upper_teeth": 1, "lower_teeth": 1}.get(name, 1))

world = bpy.data.worlds.new("w")
sc.world = world
world.use_nodes = True
world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.80, 0.84, 0.90, 1)
world.node_tree.nodes["Background"].inputs["Strength"].default_value = 1.0


def area(loc, energy, size):
    bpy.ops.object.light_add(type="AREA", location=loc)
    lt = bpy.context.active_object
    lt.data.energy, lt.data.size = energy, size
    lt.rotation_euler = (Vector((0, 0, 0)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()


area((200, -260, 220), 2.5e5, 250)
area((-260, -120, 60), 8e4, 300)
area((0, 300, 200), 6e4, 300)

CAMS = {"side": (420, 0, 20), "three_quarter": (300, -300, 110), "front": (0, -430, 20), "below": (120, -330, -200),
        "side_close": (230, -20, 5), "front_close": (0, -260, 5)}
sc.render.engine = "CYCLES"
sc.cycles.device = "CPU"
sc.cycles.samples = SAMPLES
sc.cycles.use_denoising = True
sc.cycles.transparent_max_bounces = 16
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
