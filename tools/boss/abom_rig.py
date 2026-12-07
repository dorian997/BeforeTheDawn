#!/usr/bin/env python3
# Rigs the Meshy "abomination abomination zombie" (the big hi-tech enemy the Eye of the Void pyramid drops at every 30 % of its health lost,
# _pyramid.gsc), animates its legs and bakes the poses for CoD4. Same idea as cyborg_rig.py, but only the legs walk: the arms are the
# rocket launcher (+x) and the raygun (-x) and stay on the body. tools/boss/boss_flipbook.py abomination makes the xmodel_export.
#   pip install bpy numpy pillow
#   python3 abom_rig.py <Meshy folder with the .fbx and .png files> <output folder>
# The two weapon arms (gunR = rocket launcher on +x, gunL = raygun on -x) are rigid parts that recoil backwards: 6 poses each.
# Writes abomination.blend and abomination_poses.npz. Meshy units: x right, y back, z up, the model faces -y, 3.0 tall (feet at z=0), arms spread.
import sys, os, glob, math
import numpy as np
import bpy
from mathutils import Vector, Matrix

SRC, OUT = sys.argv[-2], sys.argv[-1]
TRIS = 5000                                      # CoD4 keeps one copy of the legs per pose, so it has to be light
WALK_N, FIRE_N = 12, 6                         # poses baked for the game
FWD = Vector((0, -1, 0))
FIRE_KEYS = [(0, 0, 0), (0, 0.12, 0.03), (0, 0.30, 0.07), (0, 0.22, 0.05), (0, 0.10, 0.02), (0, 0.03, 0)]   # recoil, back (+y) and a little up
STRIDE, LIFT = 0.30, 0.20                        # walk: foot travel front to back and foot lift (model units)

# ---- import and reduce
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.fbx(filepath=(glob.glob(f'{SRC}/*.fbx') + glob.glob(f'{SRC}/*/*.fbx'))[0])
ob = [o for o in bpy.data.objects if o.type == 'MESH'][0]
bpy.context.view_layer.objects.active = ob
orig = len(ob.data.polygons)
mod = ob.modifiers.new('dec', 'DECIMATE'); mod.ratio = TRIS / orig; mod.use_collapse_triangulate = True
bpy.ops.object.modifier_apply(modifier='dec')
me = ob.data; me.calc_loop_triangles()
V = np.array([v.co[:] for v in me.vertices]); TRI = np.array([t.vertices[:] for t in me.loop_triangles])
UV = np.array([[me.uv_layers.active.data[li].uv[:] for li in t.loops] for t in me.loop_triangles])
cen = V[TRI].mean(1)
print('mesh', orig, '->', len(TRI), 'triangles')

# ---- which part every triangle belongs to
tpart = np.array(['body'] * len(cen), dtype=object)
for i, p in enumerate(cen):
    x, y, z = p
    if abs(x) > 0.8 and z > 1.7: tpart[i] = 'gunL' if x < 0 else 'gunR'     # the weapon arms
    elif z < 1.45: tpart[i] = 'legA' if x < 0.0 else 'legB'
PARTS = ['legA', 'legB', 'gunL', 'gunR']

# ---- joints from the mesh: the centre of the part at a few heights
vp = {}
for t, pn in zip(TRI, tpart):
    for vi in t: vp.setdefault(int(vi), {}); vp[int(vi)][pn] = vp[int(vi)].get(pn, 0) + 1
vpart = np.array([max(vp[i], key=vp[i].get) if i in vp else 'body' for i in range(len(V))], dtype=object)
def slab(part, z0, z1):
    m = (vpart == part) & (V[:, 2] >= z0) & (V[:, 2] <= z1)
    return Vector(np.median(V[m], axis=0))
def xslab(part, x0, x1):
    m = (vpart == part) & (abs(V[:, 0]) >= x0) & (abs(V[:, 0]) <= x1)
    return Vector(np.median(V[m], axis=0))
J = {}
for leg in ('legA', 'legB'):
    J[leg] = dict(hip=slab(leg, 1.38, 1.46), knee=slab(leg, 0.80, 0.92), ankle=slab(leg, 0.25, 0.33))
    J[leg]['foot'] = slab(leg, 0.02, 0.10)
for g, sg in (('gunL', -1), ('gunR', 1)): J[g] = dict(root=Vector((sg * 0.8, -0.2, 2.3)))
for k, v in J.items(): print(k, {a: tuple(round(c, 2) for c in b) for a, b in v.items()})

# ---- every part gets its own copy of the vertices on its edge, so a triangle never follows another part's bone
pair, V2, vpart2 = {}, [], []
TRI2 = np.zeros_like(TRI)
for ti, (t, pn) in enumerate(zip(TRI, tpart)):
    for c, vi in enumerate(t):
        k = (int(vi), pn)
        if k not in pair: pair[k] = len(V2); V2.append(V[vi]); vpart2.append(pn)
        TRI2[ti, c] = pair[k]
old = ob
V, TRI, vpart = np.array(V2), TRI2, np.array(vpart2, dtype=object)
nm = bpy.data.meshes.new('abomination'); nm.from_pydata([tuple(v) for v in V], [], [tuple(t) for t in TRI]); nm.update()
nm.uv_layers.new(name='UVMap')
for ti, t in enumerate(nm.polygons):
    for c, li in enumerate(t.loop_indices): nm.uv_layers.active.data[li].uv = UV[ti, c]
for pl in nm.polygons: pl.use_smooth = True
mat = bpy.data.materials.new('abomination_skin'); mat.use_nodes = True
png = [f for f in glob.glob(f'{SRC}/*.png') + glob.glob(f'{SRC}/*/*.png') if f.endswith(('_tri.png', '_texture.png'))]
if png:
    tex = mat.node_tree.nodes.new('ShaderNodeTexImage'); tex.image = bpy.data.images.load(png[0])
    mat.node_tree.links.new(tex.outputs['Color'], mat.node_tree.nodes['Principled BSDF'].inputs['Base Color'])
nm.materials.append(mat)
ob = bpy.data.objects.new('abomination', nm); bpy.context.scene.collection.objects.link(ob)
bpy.data.objects.remove(old); me = nm; me.calc_loop_triangles()
assert len(me.loop_triangles) == len(TRI)

# ---- armature
arm = bpy.data.armatures.new('abomination_rig'); rig = bpy.data.objects.new('abomination_rig', arm)
bpy.context.scene.collection.objects.link(rig); bpy.context.view_layer.objects.active = rig
bpy.ops.object.mode_set(mode='EDIT')
def bone(name, head, tail, parent=None):
    b = arm.edit_bones.new(name); b.head = head; b.tail = tail
    if (tail - head).length < 1e-3: b.tail = head + Vector((0, 0, 0.05))
    if parent: b.parent = arm.edit_bones[parent]
bone('root', Vector((0, 0, 0.0)), Vector((0, 0, 0.2)))
bone('body', Vector((0, 0, 1.4)), Vector((0, 0, 2.9)), 'root')
for leg in ('legA', 'legB'):
    j = J[leg]
    bone(f'{leg}_up', j['hip'], j['knee'], 'body'); bone(f'{leg}_low', j['knee'], j['ankle'], f'{leg}_up')
    bone(f'{leg}_foot', j['ankle'], j['foot'], f'{leg}_low')
for g in ('gunL', 'gunR'): bone(g, J[g]['root'], J[g]['root'] + Vector((0, -0.1, 0)), 'body')
bpy.ops.object.mode_set(mode='OBJECT')

# ---- smooth weights
def smooth(x): x = min(1.0, max(0.0, x)); return x*x*(3-2*x)
for g in [b.name for b in arm.bones]: ob.vertex_groups.new(name=g)
def setw(vi, items):
    s = sum(w for _, w in items) or 1.0
    for g, w in items:
        if w > 1e-4: ob.vertex_groups[g].add([int(vi)], w / s, 'REPLACE')
for vi, v in enumerate(V):
    pn = vpart[vi]; z = v[2]
    if pn in ('legA', 'legB'):
        j = J[pn]
        w_body = 1 - smooth((j['hip'].z - z) / 0.2)
        low = smooth((j['knee'].z - z) / 0.3 + 0.5)
        foot = smooth((j['ankle'].z - z) / 0.2 + 0.5)
        r = 1 - w_body
        setw(vi, [('body', w_body), (f'{pn}_up', r * (1 - low)), (f'{pn}_low', r * low * (1 - foot)), (f'{pn}_foot', r * low * foot)])
    elif pn in ('gunL', 'gunR'):
        setw(vi, [(pn, 1.0)])
    else:
        setw(vi, [('body', 1.0)])
mod = ob.modifiers.new('rig', 'ARMATURE'); mod.object = rig; ob.parent = rig

# ---- animation: every pose is solved by hand (2-bone solver) and keyed
bpy.context.view_layer.objects.active = rig; bpy.ops.object.mode_set(mode='POSE')
pb = rig.pose.bones
REST = {b.name: (b.head_local.copy(), b.tail_local.copy(), b.matrix_local.to_3x3()) for b in arm.bones}
def put(name, head, rotation):
    m = (rotation @ REST[name][2]).to_4x4(); m.translation = head; pb[name].matrix = m
    bpy.context.view_layer.update()
def reach(root, mid, tip, target, pole=None):
    L1, L2 = (mid - root).length, (tip - mid).length
    d = target - root; dist = min(max(d.length, abs(L1 - L2) + 1e-4), L1 + L2 - 1e-4); u = d.normalized()
    rest_dir = (tip - root).normalized()
    bend = (mid - root) - rest_dir * (mid - root).dot(rest_dir)
    if pole is not None or bend.length < 0.02: bend = pole if pole is not None else FWD
    bend = bend.normalized()
    side = bend - u * bend.dot(u); side = side.normalized() if side.length > 1e-6 else bend
    ca = (L1*L1 + dist*dist - L2*L2) / (2*L1*dist); sa = math.sqrt(max(0.0, 1 - ca*ca))
    new_mid = root + (u * ca + side * sa) * L1
    R1 = (new_mid - root).normalized().rotation_difference((mid - root).normalized()).inverted().to_matrix()
    R2 = (target - new_mid).normalized().rotation_difference((tip - mid).normalized()).inverted().to_matrix()
    return new_mid, R1, R2
def walk_target(leg, s):
    q = (s + (0.0 if leg == 'legA' else 0.5)) % 1.0
    if q < 0.5: fwd, lift = STRIDE - 2*STRIDE*(q/0.5), 0.0
    else: u = (q - 0.5)/0.5; fwd, lift = -STRIDE + 2*STRIDE*u, math.sin(math.pi*u)
    return FWD * fwd + Vector((0, 0, LIFT*lift))
def pose(walk=None, fire=None):
    put('root', REST['root'][0], Matrix.Identity(3)); put('body', REST['body'][0], Matrix.Identity(3))
    for leg in ('legA', 'legB'):
        j = J[leg]; off = walk_target(leg, walk) if walk is not None else Vector((0, 0, 0))
        knee, R1, R2 = reach(j['hip'], j['knee'], j['ankle'], j['ankle'] + off)
        put(f'{leg}_up', j['hip'], R1); put(f'{leg}_low', knee, R2); put(f'{leg}_foot', j['ankle'] + off, Matrix.Identity(3))
    for g in ('gunL', 'gunR'):
        put(g, J[g]['root'] + (Vector(fire[g]) if fire else Vector((0, 0, 0))), Matrix.Identity(3))
def key(frame):
    for p in pb: p.keyframe_insert('location', frame=frame); p.keyframe_insert('rotation_quaternion', frame=frame)
def new_action(name, fn, frames):
    act = bpy.data.actions.new(name); rig.animation_data_create(); rig.animation_data.action = act
    for f in range(frames + 1): fn(f / frames); key(f + 1)
    act.use_fake_user = True
def blend(keys, s):
    x = s * len(keys); i = int(x) % len(keys); j = (i + 1) % len(keys); t = x - int(x)
    a, b = Vector(keys[i]), Vector(keys[j]); return a * (1 - t) + b * t
new_action('walk', lambda s: pose(walk=s), 24)
rig.animation_data.action = bpy.data.actions['walk']
bpy.ops.object.mode_set(mode='OBJECT')

# ---- bake poses: evaluate the deformed mesh for every pose
def pose_tris(**kw):
    bpy.context.view_layer.objects.active = rig; bpy.ops.object.mode_set(mode='POSE'); pose(**kw); bpy.ops.object.mode_set(mode='OBJECT')
    bpy.context.view_layer.update(); dg = bpy.context.evaluated_depsgraph_get()
    ev = ob.evaluated_get(dg); m = ev.to_mesh(); P = np.array([v.co[:] for v in m.vertices]); ev.to_mesh_clear()
    return P[TRI]
out = {'uv': UV, 'tpart': np.array(tpart, dtype=str)}
rest = pose_tris()
out['body'] = rest[tpart == 'body']
for name in PARTS:
    m = tpart == name
    print('rest check', name, 'max move', round(np.abs(rest[m] - V[TRI][m]).max(), 3))
for f in range(FIRE_N):
    k = FIRE_KEYS[f]; t = pose_tris(fire={'gunL': k, 'gunR': k})
    out[f'ray_{f+1}'] = t[tpart == 'gunL']; out[f'rocket_{f+1}'] = t[tpart == 'gunR']
for f in range(WALK_N):
    t = pose_tris(walk=f / WALK_N)
    for p in ('legA', 'legB'): out[f'{p}_{f+1}'] = t[tpart == p]
os.makedirs(OUT, exist_ok=True)
np.savez(f'{OUT}/abomination_poses.npz', **out)
bpy.ops.outliner.orphans_purge(do_recursive=True)
bpy.ops.wm.save_as_mainfile(filepath=f'{OUT}/abomination.blend')
print('saved', OUT)
