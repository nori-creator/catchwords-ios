"""The head's skin from BodyParts3D (FJ2810, CC BY 4.0 — one adult's real face): cropped above the neck, closed,
re-meshed evenly and smoothed, saved as an OBJ for `face3d.py`.

    venv-blender/bin/python head_shell.py <FJ2810.obj> <out.obj> [voxel mm]
"""
import sys

import bpy  # noqa: I001 — bpy first
import bmesh

SRC, OUT = sys.argv[1], sys.argv[2]
VOXEL = float(sys.argv[3]) if len(sys.argv) > 3 else 1.3
NECK_Z = 1365.0

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.wm.obj_import(filepath=SRC, forward_axis="Y", up_axis="Z")
o = bpy.context.selected_objects[0]
bm = bmesh.new()
bm.from_mesh(o.data)
bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.co.z < NECK_Z], context="VERTS")
edges = [e for e in bm.edges if e.is_boundary]
bmesh.ops.holes_fill(bm, edges=edges, sides=0)
bm.to_mesh(o.data)
bm.free()
bpy.context.view_layer.objects.active = o
o.select_set(True)
mod = o.modifiers.new("remesh", "REMESH")
mod.mode = "VOXEL"
mod.voxel_size = VOXEL
bpy.ops.object.modifier_apply(modifier="remesh")
mod = o.modifiers.new("smooth", "CORRECTIVE_SMOOTH")  # keeps the shape, evens the voxel steps
mod.iterations = 6
mod.smooth_type = "LENGTH_WEIGHTED"
mod.use_only_smooth = True
bpy.ops.object.modifier_apply(modifier="smooth")
bm = bmesh.new()
bm.from_mesh(o.data)
bmesh.ops.delete(bm, geom=[f for f in bm.faces if all(v.co.z < NECK_Z + 1.5 for v in f.verts)], context="FACES")
bm.to_mesh(o.data)
bm.free()
print("verts", len(o.data.vertices), "faces", len(o.data.polygons))
bpy.ops.wm.obj_export(filepath=OUT, export_selected_objects=True, export_materials=False, export_normals=False,
                      export_uv=False, forward_axis="Y", up_axis="Z")
