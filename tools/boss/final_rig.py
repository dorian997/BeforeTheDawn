#!/usr/bin/env python3
# Rigs the Meshy colossal six-armed demon (final boss, Behemoth) in Blender (bpy), animates it
# and bakes the poses for CoD4.
#   pip install bpy numpy pillow
#   python3 final_rig.py <Meshy folder with the .fbx and .png files> <output folder>
# Writes into the output folder:
#   behemoth.blend     skeleton, smooth weights and the actions walk, punch, plasma, summon (open it in Blender and adjust)
#   behemoth_poses.npz the baked poses; tools/boss/boss_flipbook.py behemoth turns them into the CoD4 xmodel_export
# Meshy units: x right (arms in pairs: wings = the spread upper arms, fists = the clawed arms with the plasma barrels), y back, z up, the model faces -y. The mesh is
# first reduced to about 6 000 triangles (CoD4 keeps one copy per pose, so it has to be light).
import sys, os, glob, math
import numpy as np
import bpy
from mathutils import Vector, Matrix

SRC, OUT = sys.argv[-2], sys.argv[-1]
TRIS = 5500
WALK_N, PUNCH_N, PLASMA_N, SUMMON_N = 10, 8, 6, 6   # poses baked for the game: 1 + 30 surfaces, the converter allows 32
FWD = Vector((0, -1, 0))
STRIDE, LIFT = 0.07, 0.06                        # walk: foot travel front to back and foot lift (slow and heavy)
# hand offsets from the resting hands: (out from the body, y back, z up), mirrored for the other side. One per pose.
PUNCH_KEYS = [(0, 0, 0), (0.0, 0.25, 0.35), (-0.05, 0.35, 0.75), (-0.05, 0.35, 0.80), (-0.1, -0.3, 0.05), (-0.1, -0.45, -0.38), (-0.1, -0.40, -0.40), (-0.05, -0.1, -0.1)]
PLASMA_KEYS = [(0, 0, 0), (-0.12, -0.25, 0.15), (-0.17, -0.45, 0.30), (-0.17, -0.45, 0.32), (-0.14, -0.30, 0.22), (-0.04, -0.08, 0.05)]
SUMMON_KEYS = [(0, 0, 0), (0.0, 0.05, 0.25), (-0.05, 0.05, 0.50), (-0.05, 0.05, 0.55), (0.0, 0.0, 0.30), (0.0, 0.0, 0.06)]

# ---- import and reduce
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
cen = V[TRI].mean(1)
print('mesh', orig, '->', len(TRI), 'triangles')

# ---- which part every triangle belongs to
def segd(p, a, b):
    a = np.array(a); b = np.array(b); ab = b - a; t = np.clip(((p - a) @ ab) / (ab @ ab), 0, 1)
    return np.linalg.norm(p - (a + t[:, None] * ab), axis=1)
ax_, y_, z_ = np.abs(cen[:, 0]), cen[:, 1], cen[:, 2]
P2 = np.stack([ax_, z_], 1)
dw = segd(P2, (0.20, 0.21), (0.48, 0.17))                                    # the spread upper arm
dl = np.minimum.reduce([segd(P2, (0.24, 0.18), (0.30, 0.02)), segd(P2, (0.30, 0.02), (0.38, -0.10)), segd(P2, (0.30, 0.0), (0.30, -0.32))])
tpart = np.array(['body'] * len(cen), dtype=object)
arms = (ax_ > 0.17) & (z_ > -0.33) & (z_ < 0.32)
R = 0.075
tpart[arms & (dw < R) & (dw <= dl) & (y_ < 0.11)] = 'wing'
tpart[arms & (dl < R) & (dl < dw)] = 'fist'
tpart[(tpart == 'body') & (ax_ > 0.22) & (y_ < -0.10) & (z_ > -0.2) & (z_ < 0.0)] = 'fist'    # the plasma barrels
leg = (z_ < -0.2) & (ax_ < 0.25) & (tpart == 'body')
tpart[leg] = np.where(cen[leg, 0] < 0, 'legA', 'legB')
PARTS = ['legA', 'legB', 'fist', 'wing']
side = np.where(cen[:, 0] < 0, 'L', 'R')
bpart = np.array([t + (s if t in ('fist', 'wing') else '') for t, s in zip(tpart, side)], dtype=object)   # bone group: fistL, fistR ...
print({p: int((tpart == p).sum()) for p in PARTS})

# ---- joints from the mesh
vp = {}
for t, pn in zip(TRI, bpart):
    for vi in t: vp.setdefault(int(vi), {}); vp[int(vi)][pn] = vp[int(vi)].get(pn, 0) + 1
vpart = np.array([max(vp[i], key=vp[i].get) if i in vp else 'body' for i in range(len(V))], dtype=object)
def slab(part, z0, z1):
    m = (vpart == part) & (V[:, 2] >= z0) & (V[:, 2] <= z1)
    return Vector(V[m].mean(0))
J = {}
for leg in ('legA', 'legB'):
    J[leg] = dict(hip=slab(leg, -0.26, -0.20), knee=slab(leg, -0.36, -0.32), ankle=slab(leg, -0.47, -0.43))
    J[leg]['foot'] = slab(leg, -0.50, -0.46)
for a in ('fistL', 'fistR', 'wingL', 'wingR'):
    P = V[vpart == a]
    if a.startswith('fist'):
        P = P[P[:, 2] > -0.14]                  # without the hanging chain
        sh = Vector(P[P[:, 2] >= P[:, 2].max() - 0.04].mean(0))
    else:
        sh = Vector(P[np.abs(P[:, 0]) <= np.abs(P[:, 0]).min() + 0.04].mean(0))
    far = np.linalg.norm(P - np.array(sh), axis=1); hand = Vector(P[far >= far.max() * 0.93].mean(0))
    axv = (hand - sh); u = (P - np.array(sh)) @ np.array(axv) / axv.length_squared
    elbow = Vector(P[(u > 0.45) & (u < 0.55)].mean(0))
    J[a] = dict(shoulder=sh, elbow=elbow, hand=hand)
for k, v in J.items(): print(k, {a: tuple(round(c, 2) for c in b) for a, b in v.items()})

# ---- every part gets its own copy of the vertices on its edge, so a triangle never follows another part's bone
pair, V2, vpart2 = {}, [], []
TRI2 = np.zeros_like(TRI)
for ti, (t, pn) in enumerate(zip(TRI, bpart)):
    for c, vi in enumerate(t):
        k = (int(vi), pn)
        if k not in pair: pair[k] = len(V2); V2.append(V[vi]); vpart2.append(pn)
        TRI2[ti, c] = pair[k]
old = ob
V, TRI, vpart = np.array(V2), TRI2, np.array(vpart2, dtype=object)
nm = bpy.data.meshes.new('behemoth'); nm.from_pydata([tuple(v) for v in V], [], [tuple(t) for t in TRI]); nm.update()
nm.uv_layers.new(name='UVMap')
for ti, t in enumerate(nm.polygons):
    for c, li in enumerate(t.loop_indices): nm.uv_layers.active.data[li].uv = UV[ti, c]
for pl in nm.polygons: pl.use_smooth = True
mat = bpy.data.materials.new('behemoth_skin'); mat.use_nodes = True
png = [f for f in glob.glob(f'{SRC}/*.png') + glob.glob(f'{SRC}/*/*.png') if f.endswith('_texture.png')]
if png:
    tex = mat.node_tree.nodes.new('ShaderNodeTexImage'); tex.image = bpy.data.images.load(png[0])
    mat.node_tree.links.new(tex.outputs['Color'], mat.node_tree.nodes['Principled BSDF'].inputs['Base Color'])
nm.materials.append(mat)
ob = bpy.data.objects.new('behemoth', nm); bpy.context.scene.collection.objects.link(ob)
bpy.data.objects.remove(old); me = nm; me.calc_loop_triangles()
assert len(me.loop_triangles) == len(TRI)

# ---- armature
arm = bpy.data.armatures.new('behemoth_rig'); rig = bpy.data.objects.new('behemoth_rig', arm)
bpy.context.scene.collection.objects.link(rig); bpy.context.view_layer.objects.active = rig
bpy.ops.object.mode_set(mode='EDIT')
def bone(name, head, tail, parent=None):
    b = arm.edit_bones.new(name); b.head = head; b.tail = tail
    if (tail - head).length < 1e-3: b.tail = head + Vector((0, 0, 0.05))
    if parent: b.parent = arm.edit_bones[parent]
bone('root', Vector((0, 0, -0.5)), Vector((0, 0, -0.45)))
bone('body', Vector((0, 0, -0.2)), Vector((0, 0, 0.4)), 'root')
for leg in ('legA', 'legB'):
    j = J[leg]
    bone(f'{leg}_up', j['hip'], j['knee'], 'body'); bone(f'{leg}_low', j['knee'], j['ankle'], f'{leg}_up')
    bone(f'{leg}_foot', j['ankle'], j['foot'], f'{leg}_low')
for a in ('fistL', 'fistR', 'wingL', 'wingR'):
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
        w_body = 1 - smooth((j['hip'].z - z) / 0.06)
        low = smooth((j['knee'].z - z) / 0.08 + 0.5)
        foot = smooth((j['ankle'].z - z) / 0.05 + 0.5)
        r = 1 - w_body
        setw(vi, [('body', w_body), (f'{pn}_up', r * (1 - low)), (f'{pn}_low', r * low * (1 - foot)), (f'{pn}_foot', r * low * foot)])
    elif pn in ('fistL', 'fistR', 'wingL', 'wingR'):
        j = J[pn]; axv = j['hand'] - j['shoulder']
        u = (Vector(v) - j['shoulder']).dot(axv) / axv.length_squared
        um = (j['elbow'] - j['shoulder']).dot(axv) / axv.length_squared
        w_body = 1 - smooth(u / 0.25)
        low = smooth((u - um) / 0.25 + 0.5)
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
KEYS = {'fist': None}
def pose(walk=None, punch=None, plasma=None, summon=None):
    put('root', REST['root'][0], Matrix.Identity(3)); put('body', REST['body'][0], Matrix.Identity(3))
    for leg in ('legA', 'legB'):
        j = J[leg]; off = walk_target(leg, walk) if walk is not None else Vector((0, 0, 0))
        knee, R1, R2 = reach(j['hip'], j['knee'], j['ankle'], j['ankle'] + off)
        put(f'{leg}_up', j['hip'], R1); put(f'{leg}_low', knee, R2); put(f'{leg}_foot', j['ankle'] + off, Matrix.Identity(3))
    kv = lambda keys, k: None if k is None else (keys[k] if isinstance(k, int) else k)
    fist = kv(PUNCH_KEYS, punch) if punch is not None else kv(PLASMA_KEYS, plasma)
    summon = kv(SUMMON_KEYS, summon)
    for a, k in (('fistL', fist), ('fistR', fist), ('wingL', summon), ('wingR', summon)):
        j = J[a]; sg = -1 if a.endswith('L') else 1
        if k is None: off = Vector((0, 0, 0))
        else:
            o = Vector(k); off = Vector((sg * o.x, o.y, o.z))
        elbow, R1, R2 = reach(j['shoulder'], j['elbow'], j['hand'], j['hand'] + off)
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
new_action('punch', lambda s: pose(punch=tuple(blend(PUNCH_KEYS, s))), 24)
new_action('plasma', lambda s: pose(plasma=tuple(blend(PLASMA_KEYS, s))), 24)
new_action('summon', lambda s: pose(summon=tuple(blend(SUMMON_KEYS, s))), 24)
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
    print('rest check', name, 'max move', round(np.abs(rest[m] - V[TRI][m]).max(), 3), 'triangles', int(m.sum()))
for f in range(WALK_N):
    t = pose_tris(walk=f / WALK_N)
    for leg in ('legA', 'legB'): out[f'{leg}_{f+1}'] = t[tpart == leg]
for f in range(PUNCH_N): out[f'punch_{f+1}'] = pose_tris(punch=f)[tpart == 'fist']
for f in range(PLASMA_N): out[f'plasma_{f+1}'] = pose_tris(plasma=f)[tpart == 'fist']
for f in range(SUMMON_N): out[f'summon_{f+1}'] = pose_tris(summon=f)[tpart == 'wing']
os.makedirs(OUT, exist_ok=True)
np.savez(f'{OUT}/behemoth_poses.npz', **out)
bpy.ops.outliner.orphans_purge(do_recursive=True)
bpy.ops.wm.save_as_mainfile(filepath=f'{OUT}/behemoth.blend')
print('saved', OUT)
