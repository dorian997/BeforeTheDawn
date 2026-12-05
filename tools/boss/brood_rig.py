#!/usr/bin/env python3
# Brood Mother: the Meshy "floating demonic cyborg brain with tentacles". It has no limbs to rig, so the tentacles are
# bent by a wave function of the distance from their root (no bones needed) and the poses are baked for CoD4.
#   pip install bpy numpy pillow
#   python3 brood_rig.py <Meshy folder with the .fbx and .png files> <output folder>
# Writes brood_poses.npz (tools/boss/boss_flipbook.py brood turns it into the CoD4 xmodel_export).
# Meshy units: z up, the face with the eye looks to -y. Parts: body (the dome and face, never moves) and tent (every
# triangle below TENT_Z, all tentacles together in one surface per pose, so 1 + 8 + 6 surfaces).
import sys, os, glob, math
import numpy as np
import bpy

SRC, OUT = sys.argv[-2], sys.argv[-1]
TRIS = 4500
HOVER_N, SUMMON_N = 8, 6
TENT_Z = -0.02                        # triangles below this height belong to the tentacles
AMP = 0.07                            # sway of the tentacle tips (model units)
FLARE = [0.0, 0.5, 1.0, 1.0, 0.6, 0.2]     # summon: tentacles spread out and rise, one value per pose

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.fbx(filepath=(glob.glob(f'{SRC}/*.fbx') + glob.glob(f'{SRC}/*/*.fbx'))[0])
ob = [o for o in bpy.data.objects if o.type == 'MESH'][0]
bpy.context.view_layer.objects.active = ob
orig = len(ob.data.polygons)
if orig > TRIS:
    mod = ob.modifiers.new('dec', 'DECIMATE'); mod.ratio = TRIS / orig; mod.use_collapse_triangulate = True
    bpy.ops.object.modifier_apply(modifier='dec')
me = ob.data; me.calc_loop_triangles()
V = np.array([v.co[:] for v in me.vertices]); TRI = np.array([t.vertices[:] for t in me.loop_triangles])
UV = np.array([[me.uv_layers.active.data[li].uv[:] for li in t.loops] for t in me.loop_triangles])
T3 = V[TRI]                                   # (n, 3, 3)
tpart = np.where(T3[:, :, 2].mean(1) < TENT_Z, 'tent', 'body')
print('mesh', orig, '->', len(TRI), 'triangles, tentacles', int((tpart == 'tent').sum()))
zmin = V[:, 2].min()
def bend(P, s, flare=0.0):
    P = P.copy(); h = np.clip((TENT_Z - P[:, 2]) / (TENT_Z - zmin), 0, 1)
    ang = np.arctan2(P[:, 1], P[:, 0]); ph = 2 * math.pi * s - 4.0 * h + 2.0 * ang
    a = AMP * h ** 1.5
    P[:, 0] += a * np.sin(ph); P[:, 1] += a * np.cos(ph + 1.3); P[:, 2] += 0.25 * a * np.sin(2 * ph)
    if flare:
        r = np.hypot(P[:, 0], P[:, 1]) + 1e-9
        k = 0.35 * flare * h ** 1.2
        P[:, 0] *= 1 + k; P[:, 1] *= 1 + k; P[:, 2] += 0.14 * flare * h
    return P
def pose(s, flare=0.0):
    m = tpart == 'tent'; t = T3[m]
    return bend(t.reshape(-1, 3), s, flare).reshape(-1, 3, 3)
out = {'uv': UV, 'tpart': np.array(tpart, dtype=str), 'body': T3[tpart == 'body']}
for f in range(HOVER_N): out[f'tent_{f+1}'] = pose(f / HOVER_N)
for f in range(SUMMON_N): out[f'summon_{f+1}'] = pose(f / SUMMON_N * 2.0, FLARE[f])
os.makedirs(OUT, exist_ok=True)
np.savez(f'{OUT}/brood_poses.npz', **out)
print('saved', OUT)
