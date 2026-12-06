#!/usr/bin/env python3
# Brain Servant: the small Meshy brain that the Brood Mother releases. It is one static surface (no poses): the script
# makes it bob and fly. tools/boss/boss_flipbook.py servant turns the result into the CoD4 xmodel_export.
#   pip install bpy numpy pillow
#   python3 servant_rig.py <Meshy folder with the .fbx and .png files> <output folder>
# Writes servant_poses.npz. Meshy units: z up, the face looks to -y.
import sys, os, glob
import numpy as np
import bpy

SRC, OUT = sys.argv[-2], sys.argv[-1]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.fbx(filepath=(glob.glob(f'{SRC}/*.fbx') + glob.glob(f'{SRC}/*/*.fbx'))[0])
ob = [o for o in bpy.data.objects if o.type == 'MESH'][0]
me = ob.data; me.calc_loop_triangles()
V = np.array([v.co[:] for v in me.vertices]); TRI = np.array([t.vertices[:] for t in me.loop_triangles])
UV = np.array([[me.uv_layers.active.data[li].uv[:] for li in t.loops] for t in me.loop_triangles])
print('triangles', len(TRI), 'size', V.min(0), V.max(0))
os.makedirs(OUT, exist_ok=True)
np.savez(f'{OUT}/servant_poses.npz', uv=UV, tpart=np.array(['body'] * len(TRI), dtype=str), body=V[TRI])
print('saved', OUT)
