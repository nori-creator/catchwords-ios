"""A mid-sagittal cutaway of the head from BodyParts3D (CC BY 4.0, real anatomy from CT/MRI of one adult): every part
is cut at the midline (x = 0), the right half kept, and the cut filled with a flat cap — the section a speech-science
figure shows. Rendered with Cycles from the left, face to the left.

    venv-blender/bin/python cutaway.py <obj dir> <out.png> [width] [samples]
"""
import math
import sys
from pathlib import Path

import bpy  # noqa: I001 — bpy first: it makes bmesh and mathutils importable
import bmesh
from mathutils import Vector

OBJ, OUT = Path(sys.argv[1]), sys.argv[2]
WIDTH = int(sys.argv[3]) if len(sys.argv) > 3 else 900
SAMPLES = int(sys.argv[4]) if len(sys.argv) > 4 else 64

# file: (name, kind) — kind picks the material.
PARTS = {
    "FJ2761": ("tongue", "tongue"),
    "FJ2762": ("uvula", "mucosa"),
    "FJ1252": ("upper gum", "gum"),
    "FJ1253": ("lower gum", "gum"),
    "FJ3289": ("mandible", "bone"),
    "FJ2772": ("hyoid", "bone"),
    "FJ3375": ("right maxilla", "bone"),
    "FJ3379": ("right palatine", "bone"),
    "FJ3395": ("nasal septum (bone)", "bone"),
    "FJ2557": ("nasal septum (cartilage)", "cartilage"),
    "FJ3394": ("sphenoid", "bone"),
    "FJ3199": ("ethmoid", "bone"),
    "FJ3309": ("occipital", "bone"),
    "FJ3200": ("frontal", "bone"),
    "FJ3378": ("right nasal bone", "bone"),
    "FJ3369": ("right inferior concha", "bone"),
    "FJ3392": ("right zygomatic", "bone"),
    "FJ3386": ("right temporal", "bone"),
    "FJ3161": ("cervical vertebrae", "bone"),
    "FJ3164": ("cervical vertebrae", "bone"),
    "FJ3167": ("cervical vertebrae", "bone"),
    "FJ3176": ("cervical vertebrae", "bone"),
    "FJ3177": ("cervical vertebrae", "bone"),
    "FJ2810": ("skin", "skin"),
}
SOFT = {"tongue", "mucosa", "gum"}

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene


def principled(name, rgb, rough, sss=0.0, radius=(1.0, 0.35, 0.25), alpha=1.0, coat=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*rgb, 1)
    b.inputs["Roughness"].default_value = rough
    if sss:
        b.inputs["Subsurface Weight"].default_value = sss
        b.inputs["Subsurface Radius"].default_value = radius
        b.inputs["Subsurface Scale"].default_value = 2.0
    if coat:
        b.inputs["Coat Weight"].default_value = coat
        b.inputs["Coat Roughness"].default_value = 0.15
    if alpha < 1:
        b.inputs["Alpha"].default_value = alpha
    return m


def two_sided(name, front, back):
    """Front faces one material, faces seen from behind (the inside of a cut shell) another."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    out = nt.nodes["Material Output"]
    nt.nodes.remove(nt.nodes["Principled BSDF"])
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    mix = nt.nodes.new("ShaderNodeMixShader")
    f = nt.nodes.new("ShaderNodeBsdfPrincipled")
    b = nt.nodes.new("ShaderNodeBsdfPrincipled")
    for node, (rgb, rough, sss) in ((f, front), (b, back)):
        node.inputs["Base Color"].default_value = (*rgb, 1)
        node.inputs["Roughness"].default_value = rough
        if sss:
            node.inputs["Subsurface Weight"].default_value = sss
            node.inputs["Subsurface Radius"].default_value = (1.0, 0.35, 0.25)
            node.inputs["Subsurface Scale"].default_value = 2.0
    nt.links.new(geo.outputs["Backfacing"], mix.inputs["Fac"])
    nt.links.new(f.outputs["BSDF"], mix.inputs[1])
    nt.links.new(b.outputs["BSDF"], mix.inputs[2])
    nt.links.new(mix.outputs["Shader"], out.inputs["Surface"])
    return m


MAT = {
    "bone": principled("bone", (0.86, 0.80, 0.68), 0.55),
    "cartilage": principled("cartilage", (0.78, 0.82, 0.86), 0.35, sss=0.3, radius=(0.6, 0.6, 0.7)),
    "tongue": principled("tongue", (0.78, 0.27, 0.30), 0.35, sss=0.35, coat=0.4),
    "mucosa": principled("mucosa", (0.80, 0.33, 0.38), 0.35, sss=0.3, coat=0.4),
    "gum": principled("gum", (0.86, 0.45, 0.48), 0.4, sss=0.25, coat=0.3),
    "skin": two_sided("skin", ((0.85, 0.62, 0.52), 0.5, 0.3), ((0.42, 0.10, 0.12), 0.6, 0.0)),
}
CAP = {  # the cut face: what the section shows
    "bone": principled("bone cut", (0.93, 0.89, 0.80), 0.8),
    "cartilage": principled("cartilage cut", (0.80, 0.86, 0.90), 0.7),
    "tongue": principled("tongue cut", (0.70, 0.20, 0.24), 0.7, sss=0.2),
    "mucosa": principled("mucosa cut", (0.72, 0.24, 0.30), 0.7),
    "gum": principled("gum cut", (0.80, 0.38, 0.42), 0.7),
}


def import_obj(path):
    bpy.ops.wm.obj_import(filepath=str(path), forward_axis="Y", up_axis="Z")
    return bpy.context.selected_objects[0]


def crop_head(o, zmin=1330.0):
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.co.z < zmin or v.co.y > 60], context="VERTS")
    bm.to_mesh(o.data)
    bm.free()


def cut_at_midline(o, fill):
    """Keep x <= 0 and (for closed parts) close the cut with a flat cap (material slot 1)."""
    bm = bmesh.new()
    bm.from_mesh(o.data)
    geom = bm.verts[:] + bm.edges[:] + bm.faces[:]
    res = bmesh.ops.bisect_plane(bm, geom=geom, dist=1e-4, plane_co=(0, 0, 0), plane_no=(1, 0, 0),
                                 clear_outer=True, clear_inner=False)
    cut_edges = [e for e in res["geom_cut"] if isinstance(e, bmesh.types.BMEdge)]
    if fill and cut_edges:
        made = bmesh.ops.triangle_fill(bm, use_beauty=True, use_dissolve=False, edges=cut_edges, normal=(1, 0, 0))
        for f in made["geom"]:
            if isinstance(f, bmesh.types.BMFace):
                f.material_index = 1
                if f.normal.x < 0:
                    f.normal_flip()
    bm.to_mesh(o.data)
    bm.free()


objs = {}
for fid, (name, kind) in PARTS.items():
    path = OBJ / f"{fid}.obj"
    if not path.exists():
        print("missing", fid, name)
        continue
    o = import_obj(path)
    if kind == "skin":
        crop_head(o)
    o.name = name
    o.data.materials.clear()
    o.data.materials.append(MAT[kind])
    if kind in CAP:
        o.data.materials.append(CAP[kind])
    if name in SOFT:  # the soft parts are coarse in the data: smooth them before cutting
        mod = o.modifiers.new("smooth", "SUBSURF")
        mod.levels = mod.render_levels = 2
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.modifier_apply(modifier="smooth")
    cut_at_midline(o, fill=kind != "skin")
    bpy.context.view_layer.objects.active = o
    o.select_set(True)
    bpy.ops.object.shade_smooth()
    for f in o.data.polygons:  # the flat cap stays flat
        if f.material_index == 1:
            f.use_smooth = False
    o.select_set(False)
    objs[name] = o

# Camera from the left, on the mouth.
look = Vector((0.0, -140.0, 1447.0))
bpy.ops.object.camera_add(location=(look.x + 420, look.y, look.z + 10))
cam = bpy.context.active_object
cam.rotation_euler = (math.radians(90), 0, math.radians(90))
cam.data.lens = 60
cam.data.clip_end = 5000
sc.camera = cam

def area(loc, energy, size, rot):
    bpy.ops.object.light_add(type="AREA", location=loc)
    l = bpy.context.active_object
    l.data.energy, l.data.size = energy, size
    l.rotation_euler = [math.radians(a) for a in rot]
    return l

area((look.x + 350, look.y - 250, look.z + 250), 3.0e6, 350, (55, 0, 125))   # key, front-top-left
area((look.x + 400, look.y + 300, look.z - 50), 1.2e6, 450, (95, 0, 50))     # fill, from behind
area((look.x - 200, look.y + 100, look.z + 400), 1.0e6, 300, (-30, 0, 0))   # rim, from the far side

world = bpy.data.worlds.new("w")
sc.world = world
world.use_nodes = True
world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.012, 0.016, 0.026, 1)
sc.render.engine = "CYCLES"
sc.cycles.device = "CPU"
sc.cycles.samples = SAMPLES
sc.cycles.use_denoising = True
sc.view_settings.view_transform = "AgX"
sc.render.resolution_x, sc.render.resolution_y = WIDTH, WIDTH
sc.render.filepath = OUT
bpy.ops.render.render(write_still=True)
print("rendered", OUT)
