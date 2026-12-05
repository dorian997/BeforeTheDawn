#!/usr/bin/env python3
# Rigs the Meshy "mechanical spider boss" in Blender (bpy), animates it and bakes the poses for CoD4.
#   pip install bpy numpy pillow     (or run it with Blender's own Python)
#   python3 reaper_rig.py <Meshy folder with the .fbx and .png files> <output folder>
# Writes into the output folder:
#   reaper.blend     skeleton, smooth weights and the actions walk, shoot, slash, idle (open it in Blender and adjust)
#   reaper_poses.npz the baked poses; tools/boss/reaper_flipbook.py turns them into the CoD4 xmodel_export
# The rig is built from numbers at the top (joint positions were read off the model, Meshy units: x right, y back,
# z up, the model faces -y). Change them or the keyframes below and run it again.
import sys, os, glob, math
import numpy as np
import bpy
from mathutils import Vector, Matrix, Quaternion

SRC, OUT = sys.argv[-2], sys.argv[-1]
WALK_N, SHOOT_N, SLASH_N, IDLE_N = 12, 4, 10, 8     # poses baked for the game
FEET = {'leg1': (-0.88, 0.23), 'leg2': (0.26, 0.72), 'leg3': (-0.49, -0.70), 'leg4': (0.77, -0.18)}
LEGPHASE = {'leg1': 0.0, 'leg4': 0.0, 'leg2': 0.5, 'leg3': 0.5}      # opposite legs move together
GUN_SHOULDER, SWORD_SHOULDER = Vector((-0.33, 0.0, 0.30)), Vector((0.30, 0.0, 0.35))
FWD = Vector((0, -1, 0))

# ---- import
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.fbx(filepath=(glob.glob(f'{SRC}/*.fbx') + glob.glob(f'{SRC}/*/*.fbx'))[0])
ob = [o for o in bpy.data.objects if o.type == 'MESH'][0]
ob.name = 'reaper'
me = ob.data
me.calc_loop_triangles()
V = np.array([v.co[:] for v in me.vertices])
TRI = np.array([t.vertices[:] for t in me.loop_triangles])
UV = np.array([[me.uv_layers.active.data[li].uv[:] for li in t.loops] for t in me.loop_triangles])   # (n,3,2)
cen = V[TRI].mean(1)
print('mesh', len(V), 'verts', len(TRI), 'tris')

# ---- which part every triangle belongs to (same rules as before)
DIRS = {k: np.array(v) / np.linalg.norm(v) for k, v in FEET.items()}
r = np.linalg.norm(cen[:, :2], axis=1)
tpart = np.array(['body'] * len(cen), dtype=object)
for i, p in enumerate(cen):
    if p[0] > 0.38 and p[1] > 0.03 and -0.2 < p[2] < 0.5:      # the blade (it lies over leg 4 in the front view)
        tpart[i] = 'sword'; continue
    best = None
    for k, dv in DIRS.items():
        along = p[:2] @ dv; perp = abs(p[0]*dv[1] - p[1]*dv[0])
        if along > 0.30 and perp < 0.28 and p[2] < 0.0 and (best is None or perp < best[0]): best = (perp, k)
    if best: tpart[i] = best[1]
    elif -0.02 < p[2] < 0.48 and r[i] > 0.25:
        if p[0] < -0.2 and p[2] > 0.0: tpart[i] = 'gun'
        elif p[0] > 0.25 and p[2] > -0.05: tpart[i] = 'sword'
# a vertex belongs to the part most of its triangles belong to
vparts = [dict() for _ in V]
for t, pn in zip(TRI, tpart):
    for vi in t: vparts[vi][pn] = vparts[vi].get(pn, 0) + 1
vpart = np.array([max(d, key=d.get) for d in vparts], dtype=object)
# Every part gets its own copy of the vertices on its edge, so a triangle never follows another part's bone.
pair, V2, vpart2 = {}, [], []
TRI2 = np.zeros_like(TRI)
for ti, (t, pn) in enumerate(zip(TRI, tpart)):
    for c, vi in enumerate(t):
        k = (int(vi), pn)
        if k not in pair: pair[k] = len(V2); V2.append(V[vi]); vpart2.append(pn)
        TRI2[ti, c] = pair[k]
old = ob
V, TRI, vpart = np.array(V2), TRI2, np.array(vpart2, dtype=object)
nm = bpy.data.meshes.new('reaper'); nm.from_pydata([tuple(v) for v in V], [], [tuple(t) for t in TRI]); nm.update()
nm.uv_layers.new(name='UVMap')
for ti, t in enumerate(nm.polygons):
    for c, li in enumerate(t.loop_indices): nm.uv_layers.active.data[li].uv = UV[ti, c]
for pl in nm.polygons: pl.use_smooth = True
mat = bpy.data.materials.new('reaper_skin'); mat.use_nodes = True
png = [f for f in glob.glob(f'{SRC}/*.png') + glob.glob(f'{SRC}/*/*.png') if f.endswith('_tri.png')]
if png:
    tex = mat.node_tree.nodes.new('ShaderNodeTexImage'); tex.image = bpy.data.images.load(png[0])
    mat.node_tree.links.new(tex.outputs['Color'], mat.node_tree.nodes['Principled BSDF'].inputs['Base Color'])
nm.materials.append(mat)
ob = bpy.data.objects.new('reaper', nm); bpy.context.scene.collection.objects.link(ob)
bpy.data.objects.remove(old); me = nm
me.calc_loop_triangles()
assert len(me.loop_triangles) == len(TRI)
print('after splitting parts:', len(V), 'vertices')

# ---- joints: hip where the leg leaves the body, knee at the highest point of the leg, foot at the tip
J = {}
for name, f in FEET.items():
    lv = V[vpart == name]; dv = DIRS[name]; al = lv[:, :2] @ dv; fa = np.array(FEET[name]) @ dv
    foot = lv[lv[:, 2].argmin()]                                       # tip of the leg
    knee = lv[np.abs(al - 0.72 * fa) < 0.05].mean(0)                   # the bend, where the leg turns down
    hip = lv[(al > 0.30) & (al < 0.40)].mean(0)                        # where the leg leaves the body
    J[name] = (Vector(hip), Vector(knee), Vector(foot))
    print(name, 'hip', np.round(hip, 2), 'knee', np.round(knee, 2), 'foot', np.round(foot, 2))

# ---- armature
arm = bpy.data.armatures.new('reaper_rig'); rig = bpy.data.objects.new('reaper_rig', arm)
bpy.context.scene.collection.objects.link(rig); bpy.context.view_layer.objects.active = rig
bpy.ops.object.mode_set(mode='EDIT')
def bone(name, head, tail, parent=None):
    b = arm.edit_bones.new(name); b.head = head; b.tail = tail
    if parent: b.parent = arm.edit_bones[parent]
    return b
bone('root', Vector((0, 0, -0.4)), Vector((0, 0, -0.2)))
bone('body', Vector((0, 0, -0.2)), Vector((0, 0, 0.35)), 'root')
for name, (hip, knee, foot) in J.items():
    bone(f'{name}_up', hip, knee, 'body'); bone(f'{name}_low', knee, foot, f'{name}_up')
gun_tip = V[vpart == 'gun'][:, 1].argmin(); gt = V[vpart == 'gun'][gun_tip]
bone('gun', GUN_SHOULDER, Vector(gt), 'body')
sw = V[vpart == 'sword']; st = sw[np.linalg.norm(sw - np.array(SWORD_SHOULDER), axis=1).argmax()]
bone('sword', SWORD_SHOULDER, Vector(st), 'body')
bpy.ops.object.mode_set(mode='OBJECT')

# ---- smooth weights from the parts (blend over the joints so nothing cracks)
def smooth(x): x = min(1.0, max(0.0, x)); return x*x*(3-2*x)
for g in [b.name for b in arm.bones]: ob.vertex_groups.new(name=g)
def setw(vi, items):
    s = sum(w for _, w in items) or 1.0
    for g, w in items:
        if w > 1e-4: ob.vertex_groups[g].add([int(vi)], w / s, 'REPLACE')
for vi, v in enumerate(V):
    pn = vpart[vi]; p = Vector(v)
    if pn.startswith('leg'):
        hip, knee, foot = J[pn]; dv = DIRS[pn]
        a = float(np.array(p[:2]) @ dv)
        hip_a, knee_a = float(np.array(hip[:2]) @ dv), float(np.array(knee[:2]) @ dv)
        up_w = 1.0 - smooth((a - (knee_a - 0.10)) / 0.20)          # lower leg takes over around the knee
        root_w = 1.0 - smooth((a - hip_a) / 0.22)                  # body holds the hip
        setw(vi, [('body', root_w), (f'{pn}_up', (1 - root_w) * up_w), (f'{pn}_low', (1 - root_w) * (1 - up_w))])
    elif pn in ('gun', 'sword'):
        sh = GUN_SHOULDER if pn == 'gun' else SWORD_SHOULDER
        w = smooth((p - sh).length / 0.35 - 0.1)
        setw(vi, [('body', 1 - w), (pn, w)])
    else:
        setw(vi, [('body', 1.0)])
mod = ob.modifiers.new('rig', 'ARMATURE'); mod.object = rig; ob.parent = rig

# ---- animation: solve every pose by hand (2-bone leg solver, rotations about the shoulders) and key it
bpy.context.view_layer.objects.active = rig; bpy.ops.object.mode_set(mode='POSE')
pb = rig.pose.bones
REST = {b.name: (b.head_local.copy(), b.tail_local.copy(), b.matrix_local.to_3x3()) for b in arm.bones}
def put(name, head, rotation):
    # place pose bone `name` with its head at `head` (armature space) rotated by `rotation` (3x3) from rest
    m = (rotation @ REST[name][2]).to_4x4(); m.translation = head; pb[name].matrix = m
    bpy.context.view_layer.update()      # the next bone is placed relative to this one
def reach(name, target):
    hip, knee, foot = J[name]; L1, L2 = (knee - hip).length, (foot - knee).length
    d = target - hip; dist = min(max(d.length, abs(L1 - L2) + 1e-4), L1 + L2 - 1e-4); u = d.normalized()
    rest_dir = (foot - hip).normalized(); bend = (knee - hip) - rest_dir * (knee - hip).dot(rest_dir); bend.normalize()
    side = (bend - u * bend.dot(u)); side = side.normalized() if side.length > 1e-6 else bend
    ca = (L1*L1 + dist*dist - L2*L2) / (2*L1*dist); sa = math.sqrt(max(0.0, 1 - ca*ca))
    new_knee = hip + (u * ca + side * sa) * L1
    R1 = (new_knee - hip).normalized().rotation_difference((knee - hip).normalized()).inverted().to_matrix()
    R2 = (target - new_knee).normalized().rotation_difference((foot - knee).normalized()).inverted().to_matrix()
    return new_knee, R1, R2
def foot_target(name, s):
    hip, knee, foot = J[name]; dv = DIRS[name]
    q = (s + LEGPHASE[name]) % 1.0; STRIDE, LIFT, TUCK = 0.16, 0.20, 0.06
    if name == 'leg4': LIFT, TUCK = 0.12, 0.03                      # the blade hangs above this leg
    if q < 0.5: fwd, lift = STRIDE - 2*STRIDE*(q/0.5), 0.0
    else: u = (q - 0.5)/0.5; fwd, lift = -STRIDE + 2*STRIDE*u, math.sin(math.pi*u)
    return foot + FWD*fwd + Vector((0, 0, LIFT*lift)) - Vector((dv[0], dv[1], 0))*(TUCK*lift)
def rot(axis, ang): return Matrix.Rotation(ang, 3, Vector(axis).normalized())
def pose(walk=None, gun=0.0, sword=(40, 0), breathe=0.0):
    put('root', REST['root'][0], Matrix.Identity(3)); put('body', REST['body'][0] + Vector((0, 0, breathe)), Matrix.Identity(3))
    for name in J:
        tgt = foot_target(name, walk) if walk is not None else J[name][2]
        knee, R1, R2 = reach(name, tgt); hip = J[name][0] + Vector((0, 0, breathe))
        put(f'{name}_up', hip, R1); put(f'{name}_low', knee, R2)
    kick = (0.0, 0.16, 0.07)[0] if not gun else 0.0
    R = rot((1, 0, 0), -0.16 * gun); put('gun', GUN_SHOULDER + Vector((0, 0.13 * gun, 0.0)), R)
    # raise lifts the blade (about y), sweep turns it back (+) or forward (-) (about z)
    put('sword', SWORD_SHOULDER, rot((0, 0, 1), math.radians(-sword[1])) @ rot((0, 1, 0), math.radians(-sword[0])))
    bpy.context.view_layer.update()
def key(frame):
    for p in pb: p.keyframe_insert('location', frame=frame); p.keyframe_insert('rotation_quaternion', frame=frame)
def new_action(name, fn, frames, loop=False):
    act = bpy.data.actions.new(name); rig.animation_data_create(); rig.animation_data.action = act
    for f in range(frames + 1): fn(f / frames); key(f + 1)
    act.use_fake_user = True
    return act
SWORD_KEYS = [(40, 0), (48, -10), (60, -25), (72, -35), (58, 8), (46, 40), (42, 25), (40, 6)]
def sword_at(s):
    x = s * (len(SWORD_KEYS)); i = int(x) % len(SWORD_KEYS); j = (i + 1) % len(SWORD_KEYS); t = x - int(x)
    return (SWORD_KEYS[i][0]*(1-t) + SWORD_KEYS[j][0]*t, SWORD_KEYS[i][1]*(1-t) + SWORD_KEYS[j][1]*t)
def gun_at(s): return [0.0, 1.0, 0.45, 0.0][min(3, int(s * 4))] if s < 1 else 0.0
new_action('walk', lambda s: pose(walk=s), 24)
new_action('shoot', lambda s: pose(gun=gun_at(s)), 8)
new_action('slash', lambda s: pose(sword=sword_at(s)), 20)
new_action('idle', lambda s: pose(breathe=0.015*math.sin(2*math.pi*s)), 48)
rig.animation_data.action = bpy.data.actions['walk']
bpy.ops.object.mode_set(mode='OBJECT')

# ---- bake poses: evaluate the deformed mesh for every pose
dg = bpy.context.evaluated_depsgraph_get()
def baked(set_pose):
    set_pose(); bpy.context.view_layer.update(); dg = bpy.context.evaluated_depsgraph_get()
    ev = ob.evaluated_get(dg); m = ev.to_mesh()
    P = np.array([v.co[:] for v in m.vertices]); ev.to_mesh_clear(); return P
def pose_tris(**kw):
    bpy.context.view_layer.objects.active = rig; bpy.ops.object.mode_set(mode='POSE'); pose(**kw); bpy.ops.object.mode_set(mode='OBJECT')
    P = baked(lambda: None); return P[TRI]
out = {'uv': UV, 'tpart': np.array(tpart, dtype=str)}
for name in J:
    out['rest_' + name] = None
rest = pose_tris(sword=(40, 0))
out['body'] = rest[tpart == 'body']
for name in J:
    m = tpart == name
    print('rest check', name, 'z min', round(rest[m][:, :, 2].min(), 3), 'original', round(V[TRI][m][:, :, 2].min(), 3), 'max move', round(np.abs(rest[m] - V[TRI][m]).max(), 3))
for f in range(WALK_N):
    t = pose_tris(walk=f / WALK_N, sword=(40, 0))
    for name in J: out[f'{name}_{f+1}'] = t[tpart == name]
for f in range(SHOOT_N): out[f'gun_{f+1}'] = pose_tris(gun=[0.0, 1.0, 0.45, 0.15][f])[tpart == 'gun']
for f in range(SLASH_N):
    k = SWORD_KEYS[min(f, len(SWORD_KEYS) - 1)] if f < len(SWORD_KEYS) else SWORD_KEYS[-1]
    s = f / SLASH_N; out[f'sword_{f+1}'] = pose_tris(sword=sword_at(s))[tpart == 'sword']
for name in list(out):
    if out[name] is None: del out[name]
os.makedirs(OUT, exist_ok=True)
np.savez(f'{OUT}/reaper_poses.npz', **out)
ob.parent = rig
bpy.ops.outliner.orphans_purge(do_recursive=True)
bpy.ops.wm.save_as_mainfile(filepath=f'{OUT}/reaper.blend')
print('saved', OUT)
