"""Render the 3D mouth (`mouth3d`) in Blender for a pose, from several angles.

    venv-blender/bin/python render.py <out prefix> <pose name> [views…] [--no-lips] [--samples N] [--size N]
"""
import math
import sys
from pathlib import Path

import bpy  # noqa: I001 — bpy first
from mathutils import Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import mouth3d as M  # noqa: E402
import vt2d as V  # noqa: E402

args = sys.argv[1:]
OUT, POSE = args[0], args[1]
NO_LIPS = "--no-lips" in args
FLAT = "--flat" in args  # illustration style: flat colours, a soft darker rim, outlines
SAMPLES = int(args[args.index("--samples") + 1]) if "--samples" in args else 48
SIZE = int(args[args.index("--size") + 1]) if "--size" in args else 640
VIEWS = [a for a in args[2:] if not a.startswith("--") and not a.isdigit()] or ["side", "front", "three_quarter",
                                                                                  "below"]
COLORS = {  # base colour, roughness, subsurface, coat
    "tongue": ((0.78, 0.20, 0.25), 0.40, 0.25, 0.5),
    "upper_gum": ((0.96, 0.68, 0.70), 0.45, 0.2, 0.4),
    "lower_gum": ((0.96, 0.68, 0.70), 0.45, 0.2, 0.4),
    "palate": ((0.94, 0.64, 0.67), 0.45, 0.2, 0.4),
    "soft_palate": ((0.90, 0.52, 0.58), 0.45, 0.2, 0.4),
    "upper_teeth": ((0.96, 0.94, 0.88), 0.25, 0.1, 0.6),
    "lower_teeth": ((0.96, 0.94, 0.88), 0.25, 0.1, 0.6),
    "lips": ((0.86, 0.44, 0.46), 0.5, 0.2, 0.2),
}
SMOOTH = {"tongue": 2, "upper_gum": 1, "lower_gum": 1, "palate": 1, "soft_palate": 1, "lips": 1, "upper_teeth": 1,
          "lower_teeth": 1}

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene


def material(name):
    rgb, rough, sss, coat = COLORS[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*rgb, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Subsurface Weight"].default_value = sss
    b.inputs["Subsurface Radius"].default_value = (1.0, 0.4, 0.3)
    b.inputs["Subsurface Scale"].default_value = 1.5
    b.inputs["Coat Weight"].default_value = coat
    b.inputs["Coat Roughness"].default_value = 0.2
    return m


FLAT_SRGB = {  # like a textbook figure (sRGB): tongue coral red, gums and palate light pink, teeth white
    "tongue": (0.90, 0.33, 0.33), "upper_gum": (0.97, 0.72, 0.69), "lower_gum": (0.97, 0.72, 0.69),
    "palate": (0.96, 0.64, 0.61), "soft_palate": (0.93, 0.52, 0.53), "upper_teeth": (1.0, 1.0, 0.98),
    "lower_teeth": (1.0, 1.0, 0.98), "lips": (0.91, 0.47, 0.48),
}
FLAT_COLORS = {k: tuple(c ** 2.2 for c in v) for k, v in FLAT_SRGB.items()}  # the shader works in linear light


def flat_material(name, rgb):
    """Flat colour that ignores the lights, a little darker toward the outline (Layer Weight, facing)."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.remove(nt.nodes["Principled BSDF"])
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.35
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.inputs["A"].default_value = (*rgb, 1)
    mix.inputs["B"].default_value = (*(c * 0.80 for c in rgb), 1)
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(lw.outputs["Facing"], mix.inputs["Factor"])
    nt.links.new(mix.outputs["Result"], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], nt.nodes["Material Output"].inputs["Surface"])
    return m


def cut_material(name):
    """The cut face: flat and lighter, like the section in a textbook figure (bone ivory for the hard palate)."""
    rgb = (0.95, 0.90, 0.82) if name == "palate" else \
        tuple(min(1.0, c * 1.12 + 0.06) for c in COLORS[name][0])
    m = bpy.data.materials.new(name + " cut")
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*rgb, 1)
    b.inputs["Roughness"].default_value = 0.8
    return m


pose = V.VOWELS[POSE]
centre = Vector((0.0, -146.0, 1458.0))
objects = {}
whole = M.build(pose, split=False)
for name, mesh in list(M.build(pose).items()) + [(k + "_W", m) for k, m in whole.items()]:
    base = name[:-2] if name.endswith(("_L", "_R", "_W")) else name
    if NO_LIPS and base == "lips":
        continue
    me = bpy.data.meshes.new(name)
    v = mesh.verts - [centre.x, centre.y, centre.z]
    me.from_pydata([tuple(p) for p in v], [], [list(f) for f in mesh.faces] + [list(f) for f in mesh.cut])
    me.update()
    ob = bpy.data.objects.new(name, me)
    sc.collection.objects.link(ob)
    if FLAT:
        cut_srgb = (1.0, 0.97, 0.90) if base == "palate" else tuple(min(1.0, c * 1.04 + 0.04) for c in FLAT_SRGB[base])
        cut_rgb = tuple(c ** 2.2 for c in cut_srgb)
        ob.data.materials.append(flat_material(base, FLAT_COLORS[base]))
        ob.data.materials.append(flat_material(base + " cut", cut_rgb))
    else:
        ob.data.materials.append(material(base))
        ob.data.materials.append(cut_material(base))
    n_side = len(mesh.faces)
    for i, poly in enumerate(me.polygons):
        poly.use_smooth = i < n_side
        poly.material_index = 0 if i < n_side else 1
    if SMOOTH.get(base) and name.endswith("_W"):  # halves stay unsmoothed: their cut edge must stay sharp
        mod = ob.modifiers.new("smooth", "SUBSURF")
        mod.levels = mod.render_levels = SMOOTH[base]
    objects[name] = ob

world = bpy.data.worlds.new("w")
sc.world = world
world.use_nodes = True
world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.90, 0.93, 0.97, 1)
world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.35
if FLAT:  # a plain light page and outlines
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.985, 0.98, 0.97, 1)
    world.node_tree.nodes["Background"].inputs["Strength"].default_value = 1.0
    sc.render.use_freestyle = True
    sc.render.line_thickness_mode = "ABSOLUTE"
    fs = sc.view_layers[0].freestyle_settings
    ls = fs.linesets[0] if len(fs.linesets) else fs.linesets.new("lines")
    ls.select_by_visibility = True
    ls.select_silhouette, ls.select_border, ls.select_crease = True, False, False
    ls.select_external_contour = True
    if ls.linestyle is None:
        ls.linestyle = bpy.data.linestyles.new("ink")
    ls.linestyle.color = (0.42, 0.20, 0.20)
    ls.linestyle.thickness = 1.6 * SIZE / 600


def area(loc, energy, size):
    bpy.ops.object.light_add(type="AREA", location=loc)
    l = bpy.context.active_object
    l.data.energy, l.data.size = energy, size
    l.rotation_euler = (Vector((0, 0, 0)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()


area((120, -160, 140), 5.5e4, 120)
area((-150, -60, 40), 2.0e4, 160)
area((0, 150, 120), 2.0e4, 160)
area((0, -60, -160), 1.0e4, 160)

CAMS = {"side": (230, 0, 10), "side_cut": (230, 0, 10), "front": (0, -240, 10), "three_quarter": (150, -170, 70), "below": (60, -150, -150),
        "top": (0, -30, 240), "back_three_quarter": (-150, 150, 90)}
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
    cam.data.lens = 80
    sc.camera = cam
    # Fade (here: hide) the half of the shell that faces the camera, and the roof when looking down: the tongue shows.
    cx, cz = CAMS[view][0], CAMS[view][2]
    cut_side = abs(cx) > 40 and view != "top"
    for name, ob in objects.items():
        base = name[:-2]
        tongue_whole = base == "tongue" and view != "side_cut"
        if name.endswith("_W"):
            show = not cut_side or tongue_whole
        else:
            far = (name.endswith("_R") and cx > 0) or (name.endswith("_L") and cx < 0)
            show = cut_side and far and not tongue_whole
        if cz > 150 and base in ("palate", "soft_palate", "upper_gum", "upper_teeth"):
            show = False
        ob.hide_render = not show
    sc.render.filepath = f"{OUT}_{POSE}_{view}.png"
    bpy.ops.render.render(write_still=True)
    print("saved", sc.render.filepath)
