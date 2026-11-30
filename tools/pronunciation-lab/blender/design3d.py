"""Design studies for the 3D pronunciation view (owner 2026-11-30: a native speaker's mouth seen from outside and through
the skin, turning 360°, with the tongue, teeth, lips, cheeks and the breath moving for each sound — not the usual
cut-away diagram, and not so real it is creepy; several looks to choose from).

The geometry and motion are the same in every look — Z-Anatomy's tongue, teeth, gums, jaw and palate in the real
BodyParts3D head (`zmouth`), posed by `vt2d`'s numbers, the lips and cheeks by `face3d`, the breath by `airflow` — only
the materials change:

- glass:  the face as frosted glass in the app's blue-white, the tongue solid pink, the breath a white-blue stream
- clay:   a white model, only what matters for the sound coloured (tongue, breath, the working muscle)
- holo:   dark, the face a glowing wire mesh like the camera's face tracking, the inside lit from within
- soft:   true colours, the skin made see-through, the facial muscles shown

    venv-blender/bin/python design3d.py <parts dir> <head.obj> <out prefix> <style> <pose> [views…] [--samples N]
        [--size N] [--muscles name,name]
views: outside (the face from the front-left), xray (the same, see-through), side (from the left, see-through)
Writes <out>_<style>_<pose>_<view>.png and <out>_<style>_<pose>_<view>.json (where the labels go on the picture).
"""
import json
import math
import sys
from pathlib import Path

import bpy  # noqa: I001 — bpy first
import numpy as np
from mathutils import Vector
from bpy_extras.object_utils import world_to_camera_view

sys.path.insert(0, str(Path(__file__).resolve().parent))
import airflow as A  # noqa: E402
import face3d as F  # noqa: E402
import vt2d as V  # noqa: E402
import zmouth as Z  # noqa: E402

args = sys.argv[1:]
PARTS, HEAD, OUT, STYLE, POSE = args[:5]


def opt(name, default):
    return args[args.index(name) + 1] if name in args else default


SAMPLES = int(opt("--samples", 48))
SIZE = int(opt("--size", 640))
VIEWS = [a for a in args[5:] if not a.startswith("--") and not args[args.index(a) - 1].startswith("--")] \
    or ["outside", "xray", "side"]
CENTRE = np.array([0.0, -52.0, 1522.0])

# The muscles that do the work for each sound (surface EMG and articulatory studies: lip rounding — orbicularis oris;
# spreading — risorius and zygomaticus major; the jaw opening — the anterior digastric, with the depressors of the
# lower lip). The tongue's own muscles are inside the tongue and are shown by its shape.
ACTIVE = {"u": ["Orbicularis oris muscle"], "ü": ["Orbicularis oris muscle"], "o": ["Orbicularis oris muscle"],
          "i": ["Risorius muscle", "Zygomaticus major muscle"],
          "a": ["Anterior belly of digastric muscle", "Depressor labii inferioris"]}
FACE_MUSCLES = ("Orbicularis oris muscle", "Risorius muscle", "Zygomaticus major muscle", "Zygomaticus minor muscle",
                "Depressor anguli oris", "Depressor labii inferioris", "Levator labii superioris",
                "Levator anguli oris", "Mentalis muscle", "Bucinator", "Anterior belly of digastric muscle")
INSIDE = {"Tongue": "tongue", "Gingiva": "gum", "Mandible": "bone", "Maxilla.r": "bone", "Maxilla.l": "bone",
          "Palatine bone.r": "bone", "Palatine bone.l": "bone", "Soft palate": "soft", "Uvula of palate": "soft",
          "Epiglottis": "soft", "Oropharynx": "throat", "Nasopharynx": "throat", "Laryngopharynx": "throat",
          "Thyroid cartilage": "cartilage", "Cricoid cartilage": "cartilage", "Hyoid bone": "cartilage"}


def lin(rgb):
    return tuple(c ** 2.2 for c in rgb)


# Each look: the world, and per role (colour sRGB, opacity inside view, opacity outside view, rim opacity, rim glow,
# roughness). Opacity < 1 lets the inside show; the rim keeps the outline readable (a Fresnel edge).
STYLES = {
    "glass": {
        "world": (0.80, 0.87, 0.96), "world_strength": 1.0,
        "skin": dict(color=(0.88, 0.93, 1.0), inside=0.10, outside=0.86, rim=0.85, glow=0.7, rough=0.2,
                     lips=(0.96, 0.66, 0.74), rim_color=(0.96, 0.98, 1.0)),
        "tongue": dict(color=(0.97, 0.36, 0.52), inside=1.0, rough=0.3, sss=0.3, glow=0.12),
        "tooth": dict(color=(0.97, 0.99, 1.0), inside=0.30, rim=0.85, glow=0.4, rough=0.2, rim_color=(1, 1, 1)),
        "gum": dict(color=(0.99, 0.82, 0.88), inside=0.18, rim=0.35, glow=0.0, rough=0.4),
        "bone": dict(color=(0.90, 0.95, 1.0), inside=0.12, rim=0.50, glow=0.3, rough=0.3),
        "soft": dict(color=(0.98, 0.70, 0.78), inside=0.45, rough=0.4),
        "throat": dict(color=(0.90, 0.95, 1.0), inside=0.05, rim=0.35, glow=0.25, rough=0.3),
        "cartilage": dict(color=(0.90, 0.95, 1.0), inside=0.08, rim=0.40, glow=0.25, rough=0.3),
        "muscle_on": dict(color=(0.30, 0.60, 1.0), inside=0.10, rim=0.35, glow=1.0, rough=0.4),
        "air": (0.55, 0.82, 1.0), "mark": (0.18, 0.48, 1.0), "label_ink": "#14306b",
    },
    "clay": {
        "world": (0.95, 0.95, 0.96), "world_strength": 1.0,
        "skin": dict(color=(0.86, 0.87, 0.90), inside=0.10, outside=1.0, rim=0.50, glow=0.0, rough=0.8,
                     lips=(0.86, 0.76, 0.77), rim_color=(1, 1, 1)),
        "tongue": dict(color=(0.98, 0.45, 0.40), inside=1.0, rough=0.55, sss=0.15),
        "tooth": dict(color=(1.0, 1.0, 1.0), inside=0.45, rim=0.9, glow=0.0, rough=0.5),
        "gum": dict(color=(0.93, 0.90, 0.90), inside=0.25, rim=0.5, glow=0.0, rough=0.7),
        "bone": dict(color=(0.93, 0.93, 0.95), inside=0.12, rim=0.45, glow=0.0, rough=0.8),
        "soft": dict(color=(0.90, 0.86, 0.88), inside=0.5, rough=0.7),
        "throat": dict(color=(0.90, 0.90, 0.93), inside=0.12, rim=0.35, glow=0.0, rough=0.8),
        "cartilage": dict(color=(0.92, 0.92, 0.94), inside=0.25, rim=0.5, glow=0.0, rough=0.8),
        "muscle_on": dict(color=(1.0, 0.62, 0.18), inside=0.9, rim=1.0, glow=0.6, rough=0.6),
        "air": (0.20, 0.50, 1.0), "mark": (0.20, 0.50, 1.0), "label_ink": "#222",
    },
    "holo": {
        "world": (0.015, 0.03, 0.07), "world_strength": 1.0,
        "skin": dict(color=(0.30, 0.65, 1.0), inside=0.02, outside=0.18, rim=0.35, glow=1.2, rough=0.5,
                     lips=(0.55, 0.75, 1.0), rim_color=(0.35, 0.70, 1.0), wire=(0.35, 0.72, 1.0)),
        "tongue": dict(color=(1.0, 0.40, 0.62), inside=1.0, rough=0.4, sss=0.0, glow=0.5),
        "tooth": dict(color=(0.92, 0.96, 1.0), inside=1.0, rough=0.3, glow=0.35),
        "gum": dict(color=(0.65, 0.40, 0.70), inside=0.5, rough=0.4, glow=0.3),
        "bone": dict(color=(0.30, 0.55, 1.0), inside=0.03, rim=0.40, glow=0.9, rough=0.4),
        "soft": dict(color=(0.75, 0.40, 0.75), inside=0.45, rough=0.4, glow=0.3),
        "throat": dict(color=(0.30, 0.55, 1.0), inside=0.02, rim=0.25, glow=0.7, rough=0.4),
        "cartilage": dict(color=(0.30, 0.55, 1.0), inside=0.02, rim=0.3, glow=0.8, rough=0.4),
        "muscle_on": dict(color=(1.0, 0.75, 0.25), inside=0.5, rim=0.9, glow=2.5, rough=0.4),
        "air": (0.75, 0.95, 1.0), "mark": (0.35, 0.85, 1.0), "label_ink": "#e6f2ff",
    },
    "soft": {
        "world": (0.94, 0.92, 0.90), "world_strength": 1.0,
        "skin": dict(color=(0.94, 0.77, 0.67), inside=0.12, outside=1.0, rim=0.50, glow=0.0, rough=0.5,
                     lips=(0.86, 0.47, 0.48), rim_color=(1.0, 0.9, 0.85), sss=0.25),
        "tongue": dict(color=(0.86, 0.36, 0.40), inside=1.0, rough=0.3, sss=0.3),
        "tooth": dict(color=(1.0, 0.98, 0.94), inside=0.55, rim=0.9, glow=0.0, rough=0.25),
        "gum": dict(color=(0.95, 0.60, 0.62), inside=0.35, rim=0.6, glow=0.0, rough=0.4),
        "bone": dict(color=(0.97, 0.93, 0.85), inside=0.18, rim=0.5, glow=0.0, rough=0.5),
        "soft": dict(color=(0.92, 0.52, 0.55), inside=0.85, rough=0.4),
        "throat": dict(color=(0.92, 0.60, 0.60), inside=0.15, rim=0.4, glow=0.0, rough=0.5),
        "cartilage": dict(color=(0.95, 0.90, 0.85), inside=0.4, rim=0.5, glow=0.0, rough=0.5),
        "muscle": dict(color=(0.78, 0.38, 0.34), inside=0.10, rim=0.30, glow=0.0, rough=0.6),
        "muscle_on": dict(color=(0.93, 0.36, 0.30), inside=0.40, rim=0.75, glow=0.3, rough=0.5),
        "air": (0.55, 0.85, 1.0), "mark": (0.15, 0.45, 1.0), "label_ink": "#3a1d16",
    },
}
ST = STYLES[STYLE]
# --focus tongue|lips|jaw|air: the other parts fade back (the app's layer tabs, 舌・唇・あご・息)
FOCUS = opt("--focus", "")
FADE_FOR = {"tongue": ("tooth", "gum", "bone", "soft", "throat", "cartilage"), "air": ("tooth", "gum", "bone"),
            "jaw": ("gum", "soft", "throat", "cartilage"), "lips": ("bone", "gum", "soft", "throat", "cartilage")}
for role in FADE_FOR.get(FOCUS, ()):
    ST[role] = dict(ST[role], inside=min(ST[role]["inside"], 0.06), rim=min(ST[role].get("rim", 0.3), 0.3),
                    glow=0.0)

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene


# ---- materials -----------------------------------------------------------------------------------------------------
def shell(name, s, opacity, rim=None, glow=0.0, lips=None, fade=False, work=None):
    """A surface that is `opacity` opaque facing the camera and `rim` opaque at its edges (Fresnel), optionally glowing
    at the edges, optionally tinted by the face's lip mask (point attribute `red`), optionally fading out at the neck."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nodes, links = nt.nodes, nt.links
    out = nodes["Material Output"]
    bsdf = nodes["Principled BSDF"]
    col = lin(s["color"])
    bsdf.inputs["Base Color"].default_value = (*col, 1)
    bsdf.inputs["Roughness"].default_value = s.get("rough", 0.5)
    if s.get("sss"):
        bsdf.inputs["Subsurface Weight"].default_value = s["sss"]
        bsdf.inputs["Subsurface Radius"].default_value = (1.0, 0.4, 0.3)
    if s.get("glow") and rim is None:  # glowing from within (the holo look)
        bsdf.inputs["Emission Color"].default_value = (*col, 1)
        bsdf.inputs["Emission Strength"].default_value = s["glow"]
    if lips is not None:
        attr = nodes.new("ShaderNodeAttribute")
        attr.attribute_name = "red"
        mix = nodes.new("ShaderNodeMix")
        mix.data_type = "RGBA"
        mix.inputs["A"].default_value = (*col, 1)
        mix.inputs["B"].default_value = (*lin(lips), 1)
        links.new(attr.outputs["Fac"], mix.inputs["Factor"])
        links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
    surface = bsdf.outputs[0]
    if work is not None:  # glow over the working muscle (point attribute `work`, 0…1)
        wa = nodes.new("ShaderNodeAttribute")
        wa.attribute_name = "work"
        wem = nodes.new("ShaderNodeEmission")
        wem.inputs["Color"].default_value = (*lin(work), 1)
        wm = nodes.new("ShaderNodeMath")
        wm.operation = "MULTIPLY"
        links.new(wa.outputs["Fac"], wm.inputs[0])
        wm.inputs[1].default_value = 0.7
        links.new(wm.outputs[0], wem.inputs["Strength"])
        # and tint the surface itself, so the patch reads as a colour, not a haze
        tint = nodes.new("ShaderNodeMix")
        tint.data_type = "RGBA"
        src = bsdf.inputs["Base Color"].links[0].from_socket if bsdf.inputs["Base Color"].links else None
        if src is not None:
            links.new(src, tint.inputs["A"])
        else:
            tint.inputs["A"].default_value = bsdf.inputs["Base Color"].default_value
        tint.inputs["B"].default_value = (*lin(work), 1)
        wt = nodes.new("ShaderNodeMath")
        wt.operation = "MULTIPLY"
        links.new(wa.outputs["Fac"], wt.inputs[0])
        wt.inputs[1].default_value = 0.9
        links.new(wt.outputs[0], tint.inputs["Factor"])
        links.new(tint.outputs["Result"], bsdf.inputs["Base Color"])
        wadd = nodes.new("ShaderNodeAddShader")
        links.new(surface, wadd.inputs[0])
        links.new(wem.outputs[0], wadd.inputs[1])
        surface = wadd.outputs[0]
    lw = nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.45
    facing = nodes.new("ShaderNodeMath")
    facing.operation = "POWER"
    links.new(lw.outputs["Facing"], facing.inputs[0])
    facing.inputs[1].default_value = 2.2
    if rim is not None and glow:
        em = nodes.new("ShaderNodeEmission")
        em.inputs["Color"].default_value = (*lin(s.get("rim_color", s["color"])), 1)
        g = nodes.new("ShaderNodeMath")
        g.operation = "MULTIPLY"
        links.new(facing.outputs[0], g.inputs[0])
        g.inputs[1].default_value = glow
        links.new(g.outputs[0], em.inputs["Strength"])
        add = nodes.new("ShaderNodeAddShader")
        links.new(surface, add.inputs[0])
        links.new(em.outputs[0], add.inputs[1])
        surface = add.outputs[0]
    # alpha = opacity + (rim − opacity) · facing^2.2
    alpha = nodes.new("ShaderNodeMapRange")
    links.new(facing.outputs[0], alpha.inputs["Value"])
    alpha.inputs["To Min"].default_value = opacity
    alpha.inputs["To Max"].default_value = opacity if rim is None else max(rim, opacity)
    a = alpha.outputs["Result"]
    if work is not None:  # the glowing patch stays visible even where the skin is see-through
        wa2 = nodes.new("ShaderNodeAttribute")
        wa2.attribute_name = "work"
        mx = nodes.new("ShaderNodeMath")
        mx.operation = "MAXIMUM"
        sc2 = nodes.new("ShaderNodeMath")
        sc2.operation = "MULTIPLY"
        links.new(wa2.outputs["Fac"], sc2.inputs[0])
        sc2.inputs[1].default_value = 0.7
        links.new(a, mx.inputs[0])
        links.new(sc2.outputs[0], mx.inputs[1])
        a = mx.outputs[0]
    if fade:  # fade the neck's cut edge away (object z below the larynx)
        tc = nodes.new("ShaderNodeTexCoord")
        sep = nodes.new("ShaderNodeSeparateXYZ")
        links.new(tc.outputs["Object"], sep.inputs[0])
        f = nodes.new("ShaderNodeMapRange")
        links.new(sep.outputs["Z"], f.inputs["Value"])
        f.inputs["From Min"].default_value = 1447.0 - CENTRE[2]
        f.inputs["From Max"].default_value = 1475.0 - CENTRE[2]
        mul = nodes.new("ShaderNodeMath")
        mul.operation = "MULTIPLY"
        links.new(a, mul.inputs[0])
        links.new(f.outputs["Result"], mul.inputs[1])
        a = mul.outputs[0]
    tr = nodes.new("ShaderNodeBsdfTransparent")
    mix = nodes.new("ShaderNodeMixShader")
    links.new(a, mix.inputs["Fac"])
    links.new(tr.outputs[0], mix.inputs[1])
    links.new(surface, mix.inputs[2])
    links.new(mix.outputs[0], out.inputs["Surface"])
    return m


def glow_mat(name, rgb, strength, alpha):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nodes, links = nt.nodes, nt.links
    for n in list(nodes):
        if n.type != "OUTPUT_MATERIAL":
            nodes.remove(n)
    em = nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*lin(rgb), 1)
    em.inputs["Strength"].default_value = strength
    tr = nodes.new("ShaderNodeBsdfTransparent")
    # soft edges: more see-through where the surface turns away (a blurred tube / ball)
    lw = nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.5
    inv = nodes.new("ShaderNodeMath")
    inv.operation = "MULTIPLY_ADD"
    links.new(lw.outputs["Facing"], inv.inputs[0])
    inv.inputs[1].default_value = -alpha
    inv.inputs[2].default_value = alpha
    mix = nodes.new("ShaderNodeMixShader")
    links.new(inv.outputs[0], mix.inputs["Fac"])
    links.new(tr.outputs[0], mix.inputs[1])
    links.new(em.outputs[0], mix.inputs[2])
    links.new(mix.outputs[0], nodes["Material Output"].inputs["Surface"])
    return m


def mesh_obj(name, v, faces, material, red=None, subsurf=0, work=None):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(p) for p in (np.asarray(v) - CENTRE)], [], [list(f) for f in faces])
    me.update()
    if red is not None:
        a = me.attributes.new(name="red", type="FLOAT", domain="POINT")
        a.data.foreach_set("value", np.asarray(red, np.float32))
    if work is not None:
        a = me.attributes.new(name="work", type="FLOAT", domain="POINT")
        a.data.foreach_set("value", np.asarray(work, np.float32))
    me.materials.append(material)
    for p in me.polygons:
        p.use_smooth = True
    ob = bpy.data.objects.new(name, me)
    sc.collection.objects.link(ob)
    if subsurf:
        mod = ob.modifiers.new("smooth", "SUBSURF")
        mod.levels = mod.render_levels = subsurf
    return ob


# ---- the posed head ----------------------------------------------------------------------------------------------
scene = Z.Scene(PARTS, HEAD)
pose = V.VOWELS[POSE]
posed = flow = None
VOICE = 0
MIX = [(POSE, 1.0)]  # the sounds whose working muscles light up, with weights (an animation blends two)


def set_pose(p, mix):
    """Pose everything: the atlas parts, the tongue, the breath."""
    global pose, posed, flow, VOICE, MIX
    pose, MIX = p, mix
    posed = scene.posed(p)
    # The tongue people know: `mouth3d`'s tongue, swept sideways from `vt2d`'s midline outline (the same numbers that
    # move the atlas tongue), with the tip, the flat top and the rounded sides, and without the root hidden under the
    # floor of the mouth. The atlas tongue is a coarse block (343 points) that reads as a lump from the side.
    if opt("--tongue", "model") == "model":
        import mouth3d as M

        t = M.tongue(p)
        posed["Tongue"] = (scene.to_z(t.verts), t.faces)
    flow = A.path(posed)
    VOICE = int(np.argmax(flow.points[:, 2] >= 1468.0))  # the vocal folds: the path is drawn from there up


set_pose(pose, [(POSE, 1.0)])


def face_muscle(name):
    """A muscle around the mouth, moved by the same fields as the skin (`face3d.deform`), so it stays under the lips."""
    v0, faces = scene.parts[name]
    bp = scene.to_bp3d(v0)
    lower = bp[:, 2] < F.slit_z(bp[:, 0])
    front = (bp[:, 1] < -140) & (np.abs(bp[:, 0]) < 55) & (bp[:, 2] > 1405) & (bp[:, 2] < 1485)
    return scene.to_z(F.deform(bp, lower, front, pose)), faces


def work_map(skin_v):
    """0…1 per skin point: how close it lies over a muscle that works for this sound (within ~8 mm, soft edge)."""
    from scipy.spatial import cKDTree

    out = np.zeros(len(skin_v))
    for name, weight in MIX:
        active = ACTIVE.get(name, [])
        pts = [face_muscle(n)[0] if not n.startswith("Anterior belly") else posed[n][0]
               for n in scene.parts if any(n.startswith(a) for a in active)]
        if pts and weight > 0.01:
            d, _ = cKDTree(np.vstack(pts)).query(skin_v, distance_upper_bound=30.0)
            w = np.exp(-(np.minimum(d, 30.0) / 6.0) ** 2)
            if any(a.startswith("Orbicularis") for a in active):  # the ring around the lips, not up to the nose
                bz = scene.to_bp3d(skin_v)[:, 2]
                w *= np.exp(-((bz - F.MOUTH_Z) / 9.0) ** 2)
            out += weight * 0.8 * w
    return out


def build(view_inside: bool):
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    s = ST["skin"]
    skin_v, skin_f = posed["Skin"]
    opacity = s["inside"] if view_inside else s["outside"]
    skin = mesh_obj("Skin", skin_v, skin_f, shell("skin", s, opacity, rim=max(s["rim"], opacity), glow=s["glow"],
                                                  lips=s["lips"], fade=True, work=ST["mark"]),
                    red=scene.face.red, work=work_map(skin_v))
    if "wire" in s:  # the holo look: a glowing wire mesh over the face
        wire = mesh_obj("Wire", skin_v, skin_f, glow_mat("wire", s["wire"], 2.0 if view_inside else 3.0,
                                                          0.55 if view_inside else 0.9))
        dec = wire.modifiers.new("dec", "DECIMATE")
        dec.ratio = 0.025
        wm = wire.modifiers.new("wire", "WIREFRAME")
        wm.thickness = 0.35
        wm.use_replace = True
    for name, role in INSIDE.items():
        st = ST[role]
        v, faces = posed[name]
        mesh_obj(name, v, faces, shell(name, st, st["inside"], rim=st.get("rim"), glow=st.get("glow", 0.0)),
                 subsurf=1 if role in ("tongue", "soft") else 0)
    t = ST["tooth"]
    teeth = shell("tooth", t, t["inside"] if view_inside else 1.0, rim=t.get("rim"), glow=t.get("glow", 0.0))
    for name, item in posed.items():
        if name.startswith(("Upper", "Lower")) and ("incisor" in name or "canine" in name or "molar" in name):
            mesh_obj(name, *item, teeth)
    active = [a for n, w in MIX if w > 0.5 for a in ACTIVE.get(n, [])]
    for name in scene.parts:
        base = name.rsplit(".", 1)[0]
        if not base.startswith(FACE_MUSCLES):
            continue
        on = any(base.startswith(a) for a in active)
        if "muscle" not in ST:  # only the true-colour look draws the muscles themselves; the others light the skin
            continue
        st = ST["muscle_on" if on else "muscle"]
        if not view_inside and not on:
            continue
        v, faces = face_muscle(name) if not base.startswith("Anterior belly") else posed[name]
        mesh_obj(name, v, faces, shell(name, st, st["inside"], rim=st.get("rim"), glow=st.get("glow", 0.0)))
    breath()
    return skin


def tube(name, pts, radii, material):
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = 1.0
    cu.bevel_resolution = 6
    cu.use_fill_caps = True
    sp = cu.splines.new("POLY")
    sp.points.add(len(pts) - 1)
    for i, (p, r) in enumerate(zip(pts - CENTRE, radii)):
        sp.points[i].co = (*p, 1.0)
        sp.points[i].radius = float(r)
    cu.materials.append(material)
    ob = bpy.data.objects.new(name, cu)
    sc.collection.objects.link(ob)
    return ob


def breath():
    """The breath: a soft outer stream as wide as the airway allows, a bright core, dashes along it showing which way
    it goes, a glow where the tongue narrows the mouth, and rings at the vocal folds (voiced)."""
    pts, hw = flow.points[VOICE:], flow.half_width[VOICE:]
    exit_i, narrow = flow.exit - VOICE, flow.narrow - VOICE
    r = np.clip(0.55 * hw, 0.5, 3.2)
    taper = np.minimum(1.0, np.arange(len(pts)) / 8.0)  # rise out of the folds
    end = exit_i + 3  # inside the mouth: one stream; outside: wisps that spread and fade
    tube("air glow", pts[:end], (r * 1.9 * taper)[:end], glow_mat("air glow", ST["air"], 1.2, 0.35))
    tube("air core", pts[:end], (r * 0.55 * taper)[:end], glow_mat("air core", ST["air"], 4.0, 0.9))
    d = pts[end - 1] - pts[end - 6]
    d /= np.linalg.norm(d)
    side = np.array([1.0, 0, 0])
    up = np.cross(d, side)
    for k, (a, b) in enumerate(((0, 0), (16, 6), (-14, -6))):
        dd = d * math.cos(math.radians(a)) + up * math.sin(math.radians(a)) + side * math.sin(math.radians(b))
        n = 11
        wp = pts[end - 1] + np.outer(np.arange(n), dd / np.linalg.norm(dd)) * 1.0
        rr = np.linspace(0.9, 0.15, n) * (1.0 if k == 0 else 0.7)
        tube(f"wisp {k}", wp, rr, glow_mat(f"wisp {k}", ST["air"], 2.2, 0.45 if k == 0 else 0.25))
    dash = glow_mat("air dash", (1, 1, 1), 6.0, 1.0)
    for k, i in enumerate(range(10, exit_i - 2, 11)):
        seg = slice(i, i + 4)
        tube(f"dash {k}", pts[seg], r[seg] * 0.45, dash)
    q = pts[narrow]
    bpy.ops.mesh.primitive_uv_sphere_add(radius=6.0, location=tuple(q - CENTRE), segments=32, ring_count=16)
    mark = bpy.context.active_object
    mark.data.materials.append(glow_mat("mark", ST["mark"], 3.0, 0.55))
    for poly in mark.data.polygons:
        poly.use_smooth = True
    # rings at the vocal folds: the voice is on (all vowels are voiced)
    g = pts[0]
    for k, rad in enumerate((3.0, 5.0, 7.0)):
        bpy.ops.mesh.primitive_torus_add(major_radius=rad, minor_radius=0.25 + 0.05 * k, location=tuple(g - CENTRE),
                                         major_segments=48, minor_segments=8)
        ring = bpy.context.active_object
        ring.data.materials.append(glow_mat(f"ring {k}", ST["mark"], 4.0 - k, 0.9 - 0.2 * k))


def lights():
    world = bpy.data.worlds.new("w")
    sc.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (*lin(ST["world"]), 1)
    bg.inputs["Strength"].default_value = ST["world_strength"]
    dark = STYLE == "holo"
    for loc, energy, size in (((260, -260, 200), 1.6e5, 260), ((-300, -120, 40), 7e4, 300),
                              ((80, 300, 160), 9e4, 200)):
        bpy.ops.object.light_add(type="AREA", location=loc)
        lt = bpy.context.active_object
        lt.data.energy, lt.data.size = energy * (0.35 if dark else 1.0), size
        lt.rotation_euler = (Vector((0, 0, 0)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()


CAMS = {"outside": (np.array([0.62, -0.78, 0.10]), 225.0, (0, -12, -2)),
        "xray": (np.array([0.50, -0.70, 0.52]), 225.0, (0, -12, -4)),
        "side": (np.array([1.0, 0.0, 0.02]), 215.0, (0, -6, -2))}


def anchors():
    """Points to put labels on (Z frame): the narrowing, the lips, the vocal folds, where the breath leaves."""
    lips = flow.points[flow.exit]
    return {"narrow": flow.points[flow.narrow], "lips": lips, "voice": flow.points[VOICE],
            "out": flow.points[-1]}


sc.render.engine = "CYCLES"
sc.cycles.device = "CPU"
sc.cycles.samples = SAMPLES
sc.cycles.use_denoising = True
sc.cycles.transparent_max_bounces = 48
sc.cycles.max_bounces = 8
sc.view_settings.view_transform = "Standard"
sc.render.resolution_x = sc.render.resolution_y = SIZE
sc.render.film_transparent = False


def shoot(view, stem, turn_deg=0.0):
    lights()
    d, dist, off = CAMS[view]
    d = d / np.linalg.norm(d)
    c, s_ = math.cos(math.radians(turn_deg)), math.sin(math.radians(turn_deg))
    d = np.array([c * d[0] - s_ * d[1], s_ * d[0] + c * d[1], d[2]])
    target = Vector(off)
    loc = target + Vector(tuple(d * dist))
    bpy.ops.object.camera_add(location=loc)
    cam = bpy.context.active_object
    cam.rotation_euler = (target - loc).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = 50
    sc.camera = cam
    sc.render.filepath = stem + ".png"
    bpy.ops.render.render(write_still=True)
    labels = {}
    for k, p in anchors().items():
        u = world_to_camera_view(sc, cam, Vector(tuple(p - CENTRE)))
        labels[k] = [round(u.x, 4), round(1 - u.y, 4)]
    json.dump({"labels": labels, "narrow_mm": round(2 * float(flow.half_width[flow.narrow]), 1)},
              open(stem + ".json", "w"))
    print("saved", stem)


def blend(a: V.Pose, b: V.Pose, w: float) -> V.Pose:
    return V.Pose(**{k: (1 - w) * getattr(a, k) + w * getattr(b, k) for k in a.__dataclass_fields__})


FRAMES = int(opt("--frames", 0))
if FRAMES:
    # An animation: --seq a,i,u moves through the sounds (each held, then an eased move to the next);
    # --turn 360 turns the camera around the head over the whole clip.
    seq = opt("--seq", POSE).split(",")
    turn = float(opt("--turn", 0))
    view = VIEWS[0]
    for f in range(FRAMES):
        t = f / FRAMES * (len(seq) - 1) if len(seq) > 1 else 0.0
        k = min(int(t), len(seq) - 2) if len(seq) > 1 else 0
        u = t - k
        w = 0.0 if u < 0.35 else min(1.0, (u - 0.35) / 0.5)
        w = w * w * (3 - 2 * w)
        if len(seq) > 1:
            set_pose(blend(V.VOWELS[seq[k]], V.VOWELS[seq[k + 1]], w), [(seq[k], 1 - w), (seq[k + 1], w)])
        build(view != "outside")
        shoot(view, f"{OUT}_{STYLE}_{view}_{f:03d}", turn * f / FRAMES)
else:
    for view in VIEWS:
        build(view != "outside")
        shoot(view, f"{OUT}_{STYLE}_{POSE}_{view}" + (f"_{FOCUS}" if FOCUS else ""))
