#!/usr/bin/env python3
# Rigs the Meshy "demonic cyborg soldier" (the enemy the Eye of the Void pyramid drops, _pyramid.gsc), animates it and bakes the
# poses for CoD4. Same idea as butcher_rig.py: the model is cut into legs and arms, a skeleton is built from the mesh, every pose is
# solved by hand and baked, tools/boss/boss_flipbook.py cyborg turns the poses into the xmodel_export.
#   pip install bpy numpy pillow
#   python3 cyborg_rig.py <Meshy folder with the .fbx and .png files> <output folder>
# Writes cyborg.blend and cyborg_poses.npz. Meshy units: x right, y back, z up, the model faces -y, A-pose, 1.0 tall (feet at z=-0.5).
# armA is the arm with the blade (x < 0): it swings with the walk too (armAw_n) and has its own slash poses (melee_n). armB (x > 0) swings with the walk. Both arms are lowered a bit.
import sys, os, glob, math
import numpy as np
import bpy
from mathutils import Vector, Matrix

SRC, OUT = sys.argv[-2], sys.argv[-1]
TRIS = 3500                                      # CoD4 keeps one copy of the legs per pose, so it has to be light
WALK_N, MELEE_N = 10, 8                          # poses baked for the game
FWD = Vector((0, -1, 0))
STRIDE, LIFT = 0.11, 0.07                        # walk: foot travel front to back and foot lift (model units)
ARM_REST = Vector((0.07, -0.04, -0.14))          # hands hang a bit lower and closer to the body than in the A-pose
ARM_SWING = 0.12
# hand offsets from the A-pose hand for the blade arm's slash, one per pose: rest, windup (up and back), strike, follow-through
MELEE_KEYS = [(0.07, -0.04, -0.14), (0.10, 0.10, 0.15), (0.12, 0.20, 0.40), (0.12, 0.20, 0.45), (0.12, -0.15, 0.25), (0.10, -0.45, -0.05), (0.08, -0.40, -0.12), (0.07, -0.15, -0.14)]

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
    if abs(x) > 0.19 and -0.12 < z < 0.34: tpart[i] = 'armA' if x < 0 else 'armB'     # arms (the blade is on the -x side)
    elif z < -0.06: tpart[i] = 'legA' if x < 0.0 else 'legB'
PARTS = ['legA', 'legB', 'armA', 'armB']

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
    J[leg] = dict(hip=slab(leg, -0.10, -0.04), knee=slab(leg, -0.30, -0.24), ankle=slab(leg, -0.46, -0.42))
    J[leg]['foot'] = slab(leg, -0.50, -0.47)
for a in ('armA', 'armB'):
    J[a] = dict(shoulder=xslab(a, 0.19, 0.24), elbow=xslab(a, 0.29, 0.33), hand=xslab(a, 0.35, 0.44))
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
nm = bpy.data.meshes.new('cyborg'); nm.from_pydata([tuple(v) for v in V], [], [tuple(t) for t in TRI]); nm.update()
nm.uv_layers.new(name='UVMap')
for ti, t in enumerate(nm.polygons):
    for c, li in enumerate(t.loop_indices): nm.uv_layers.active.data[li].uv = UV[ti, c]
for pl in nm.polygons: pl.use_smooth = True
mat = bpy.data.materials.new('cyborg_skin'); mat.use_nodes = True
png = [f for f in glob.glob(f'{SRC}/*.png') + glob.glob(f'{SRC}/*/*.png') if f.endswith(('_tri.png', '_texture.png'))]
if png:
    tex = mat.node_tree.nodes.new('ShaderNodeTexImage'); tex.image = bpy.data.images.load(png[0])
    mat.node_tree.links.new(tex.outputs['Color'], mat.node_tree.nodes['Principled BSDF'].inputs['Base Color'])
nm.materials.append(mat)
ob = bpy.data.objects.new('cyborg', nm); bpy.context.scene.collection.objects.link(ob)
bpy.data.objects.remove(old); me = nm; me.calc_loop_triangles()
assert len(me.loop_triangles) == len(TRI)

# ---- armature
arm = bpy.data.armatures.new('cyborg_rig'); rig = bpy.data.objects.new('cyborg_rig', arm)
bpy.context.scene.collection.objects.link(rig); bpy.context.view_layer.objects.active = rig
bpy.ops.object.mode_set(mode='EDIT')
def bone(name, head, tail, parent=None):
    b = arm.edit_bones.new(name); b.head = head; b.tail = tail
    if (tail - head).length < 1e-3: b.tail = head + Vector((0, 0, 0.05))
    if parent: b.parent = arm.edit_bones[parent]
bone('root', Vector((0, 0, -0.5)), Vector((0, 0, -0.4)))
bone('body', Vector((0, 0, -0.05)), Vector((0, 0, 0.45)), 'root')
for leg in ('legA', 'legB'):
    j = J[leg]
    bone(f'{leg}_up', j['hip'], j['knee'], 'body'); bone(f'{leg}_low', j['knee'], j['ankle'], f'{leg}_up')
    bone(f'{leg}_foot', j['ankle'], j['foot'], f'{leg}_low')
for a in ('armA', 'armB'):
    j = J[a]; bone(f'{a}_up', j['shoulder'], j['elbow'], 'body'); bone(f'{a}_low', j['elbow'], j['hand'], f'{a}_up')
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
        w_body = 1 - smooth((j['hip'].z - z) / 0.08)
        low = smooth((j['knee'].z - z) / 0.12 + 0.5)
        foot = smooth((j['ankle'].z - z) / 0.08 + 0.5)
        r = 1 - w_body
        setw(vi, [('body', w_body), (f'{pn}_up', r * (1 - low)), (f'{pn}_low', r * low * (1 - foot)), (f'{pn}_foot', r * low * foot)])
    elif pn in ('armA', 'armB'):
        j = J[pn]; ax = abs(v[0])
        w_body = 1 - smooth((ax - abs(j['shoulder'][0])) / 0.08 + 0.3)
        low = smooth((ax - abs(j['elbow'][0])) / 0.12 + 0.5)
        r = 1 - w_body
        setw(vi, [('body', w_body), (f'{pn}_up', r * (1 - low)), (f'{pn}_low', r * low)])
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
POLE = {'armA': Vector((-0.4, 0.8, -0.1)), 'armB': Vector((0.4, 0.8, -0.1))}      # elbows point back and out
def pose(walk=None, melee=None):
    put('root', REST['root'][0], Matrix.Identity(3)); put('body', REST['body'][0], Matrix.Identity(3))
    for leg in ('legA', 'legB'):
        j = J[leg]; off = walk_target(leg, walk) if walk is not None else Vector((0, 0, 0))
        knee, R1, R2 = reach(j['hip'], j['knee'], j['ankle'], j['ankle'] + off)
        put(f'{leg}_up', j['hip'], R1); put(f'{leg}_low', knee, R2); put(f'{leg}_foot', j['ankle'] + off, Matrix.Identity(3))
    for a in ('armA', 'armB'):
        j = J[a]; sgn = 1 if a == 'armA' else -1      # hands lowered towards the body: A is on -x, so inward is +x
        off = Vector((ARM_REST[0] * sgn, ARM_REST[1], ARM_REST[2]))
        if a == 'armB' and walk is not None:          # swings with the walk
            off = off + FWD * (ARM_SWING * math.sin(2 * math.pi * walk))
        if a == 'armA' and walk is not None:          # the blade arm swings against the other arm
            off = off + FWD * (-ARM_SWING * math.sin(2 * math.pi * walk))
        if a == 'armA' and melee is not None:
            m = Vector(melee); off = Vector((m[0] * sgn, m[1], m[2]))
        elbow, R1, R2 = reach(j['shoulder'], j['elbow'], j['hand'], j['hand'] + off, POLE[a])
        put(f'{a}_up', j['shoulder'], R1); put(f'{a}_low', elbow, R2)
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
new_action('melee', lambda s: pose(melee=tuple(blend(MELEE_KEYS, s))), 24)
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
for f in range(WALK_N):
    t = pose_tris(walk=f / WALK_N)
    for p in ('legA', 'legB', 'armB'): out[f'{p}_{f+1}'] = t[tpart == p]
    out[f'armAw_{f+1}'] = t[tpart == 'armA']
for f in range(MELEE_N): out[f'melee_{f+1}'] = pose_tris(melee=MELEE_KEYS[f])[tpart == 'armA']
os.makedirs(OUT, exist_ok=True)
np.savez(f'{OUT}/cyborg_poses.npz', **out)
bpy.ops.outliner.orphans_purge(do_recursive=True)
bpy.ops.wm.save_as_mainfile(filepath=f'{OUT}/cyborg.blend')
print('saved', OUT)
