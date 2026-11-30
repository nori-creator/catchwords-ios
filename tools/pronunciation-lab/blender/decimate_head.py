"""Decimate the head for the web viewer, keeping the face around the mouth and the eyes dense."""
import sys
import bpy  # noqa
import numpy as np
src, out = sys.argv[sys.argv.index("--") + 1:][:2]
bpy.ops.wm.read_factory_settings(use_empty=True)
verts, faces = [], []
for line in open(src):
    if line.startswith("v "):
        verts.append([float(t) for t in line.split()[1:4]])
    elif line.startswith("f "):
        faces.append([int(t.split("/")[0]) - 1 for t in line.split()[1:]])
me = bpy.data.meshes.new("h"); me.from_pydata(verts, [], faces); me.update()
ob = bpy.data.objects.new("h", me); bpy.context.scene.collection.objects.link(ob)
v = np.array(verts)
# keep: the mouth (lips, cheeks) and the front of the face; weight 1 = keep
mouth = np.exp(-((v[:, 0] / 38.0) ** 2 + ((v[:, 2] - 1450.0) / 26.0) ** 2)) * (v[:, 1] < -140)
vg = ob.vertex_groups.new(name="keep")
for i, w in enumerate(mouth):
    if w > 0.02:
        vg.add([i], float(w), "REPLACE")
mod = ob.modifiers.new("dec", "DECIMATE")
mod.ratio = 0.16
mod.vertex_group = "keep"
mod.invert_vertex_group = True
mod.vertex_group_factor = 1.0
bpy.context.view_layer.objects.active = ob
dg = bpy.context.evaluated_depsgraph_get()
em = ob.evaluated_get(dg).to_mesh()
with open(out, "w") as f:
    for p in em.vertices:
        f.write("v %.4f %.4f %.4f\n" % tuple(p.co))
    for poly in em.polygons:
        f.write("f " + " ".join(str(i + 1) for i in poly.vertices) + "\n")
print("verts", len(em.vertices), "faces", len(em.polygons))
