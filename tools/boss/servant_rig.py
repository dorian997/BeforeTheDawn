#!/usr/bin/env python3
# Brain Servant: the small Meshy brain that the Brood Mother releases. It is one static surface (no poses): the script
# makes it bob and fly. tools/boss/boss_flipbook.py servant turns the result into the CoD4 xmodel_export.
#   pip install bpy numpy pillow
#   python3 servant_rig.py <Meshy folder with the .fbx and .png files> <output folder> [servant|eyebrain|alien_mothership|alien_scout|pyramid|tesla|supplycrate|parachute|meteor]
# Writes servant_poses.npz (or eyebrain_poses.npz, the Eye Brain is the same kind of static model, decimated to 5000 triangles). Meshy units: z up, the face looks to -y (the alien ships are y up, nose to +z, see boss_flipbook.py).
import sys, os, glob
import numpy as np
import bpy

# triangle budget per model (a model below its budget is not decimated)
BUDGET = {'servant': 5000, 'eyebrain': 5000, 'alien_mothership': 8000, 'alien_scout': 5000, 'pyramid': 8000,
          'tesla': 7000, 'supplycrate': 3000, 'parachute': 2500, 'meteor': 3000}
NAME = 'servant'
if sys.argv[-1] in BUDGET:
    NAME = sys.argv.pop()
SRC, OUT = sys.argv[-2], sys.argv[-1]
TRIS = BUDGET[NAME]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.fbx(filepath=(glob.glob(f'{SRC}/*.fbx') + glob.glob(f'{SRC}/*/*.fbx'))[0])
ob = [o for o in bpy.data.objects if o.type == 'MESH'][0]
bpy.context.view_layer.objects.active = ob
orig = sum(len(p.vertices) - 2 for p in ob.data.polygons)   # triangles
if orig > TRIS:
    mod = ob.modifiers.new('dec', 'DECIMATE'); mod.ratio = TRIS / orig; mod.use_collapse_triangulate = True
    bpy.ops.object.modifier_apply(modifier='dec')
me = ob.data; me.calc_loop_triangles()
V = np.array([v.co[:] for v in me.vertices]); TRI = np.array([t.vertices[:] for t in me.loop_triangles])
UV = np.array([[me.uv_layers.active.data[li].uv[:] for li in t.loops] for t in me.loop_triangles])
print('triangles', len(TRI), 'size', V.min(0), V.max(0))
os.makedirs(OUT, exist_ok=True)
np.savez(f'{OUT}/{NAME}_poses.npz', uv=UV, tpart=np.array(['body'] * len(TRI), dtype=str), body=V[TRI])
print('saved', OUT)
