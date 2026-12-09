#!/usr/bin/env python3
# Rigs a Meshy humanoid zombie (T-pose or arms-out, 2.5 units tall, z up, faces -y) and bakes the poses for CoD4.
# Used for the Charger and the Spitter (btd_zombies/_charger.gsc, _spitter.gsc).
#   pip install bpy numpy pillow
#   python3 zombie_rig.py <charger|spitter> <Meshy folder with the .fbx and .png files> <output folder>
# Writes <name>_poses.npz; `python3 tools/boss/boss_flipbook.py <name> <Meshy folder> <output folder> custom_bosses` turns
# the poses into the CoD4 xmodel_export. The skinning is done here with numpy (rigid parts, smooth knee and elbow),
# there is no .blend. Poses (every pose is one flipbook surface):
#   charger: walk_1..12 = both legs; arm_1..11 = both arms: 1 rest, 2..8 double slam, 9 charge (arms swept back),
#            10 stunned (arms dangle), 11 roar (wind-up)
#   spitter: walk_1..12 = both legs; up_1..8 = head + both arms: 1 rest (arms forward), 2..8 spit (head back, snap forward)
import sys, os, glob, math
import numpy as np
import bpy

NAME, SRC, OUT = sys.argv[-3], sys.argv[-2], sys.argv[-1]
CFG = {
    'charger': dict(tris=4500, legz=1.25, arm=lambda c: abs(c[0]) > 0.70 and 1.05 < c[2] < 2.45, head=None, stride=28, bend=45),
    'spitter': dict(tris=4000, legz=1.05, arm=lambda c: abs(c[0]) > 0.30 and c[2] > 1.6, head=lambda c: c[2] > 2.12 and abs(c[0]) < 0.2, stride=25, bend=45),
}[NAME]
WALK_N = 12

# ---- import, bake the FBX rotation (y up -> z up) and reduce
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.fbx(filepath=(glob.glob(f'{SRC}/*.fbx') + glob.glob(f'{SRC}/*/*.fbx'))[0])
ob = [o for o in bpy.data.objects if o.type == 'MESH'][0]
bpy.context.view_layer.objects.active = ob; ob.select_set(True)
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
tm = ob.modifiers.new('tri', 'TRIANGULATE'); bpy.ops.object.modifier_apply(modifier='tri')
orig = len(ob.data.polygons)
if orig > CFG['tris']:
    mod = ob.modifiers.new('dec', 'DECIMATE'); mod.ratio = CFG['tris'] / orig; mod.use_collapse_triangulate = True
    bpy.ops.object.modifier_apply(modifier='dec')
me = ob.data; me.calc_loop_triangles()
V = np.array([v.co[:] for v in me.vertices]); TRI = np.array([t.vertices[:] for t in me.loop_triangles])
UV = np.array([[me.uv_layers.active.data[li].uv[:] for li in t.loops] for t in me.loop_triangles])
cen = V[TRI].mean(1)
V[:, 2] -= V[:, 2].min()
cen = V[TRI].mean(1)
print('mesh', orig, '->', len(TRI), 'triangles, height', V[:, 2].max().round(2))

# ---- which part every triangle belongs to
tpart = np.array(['body'] * len(cen), dtype=object)
for i, c in enumerate(cen):
    if c[2] < CFG['legz']: tpart[i] = 'legA' if c[0] < 0 else 'legB'
    elif CFG['head'] and CFG['head'](c): tpart[i] = 'head'
    elif CFG['arm'](c): tpart[i] = 'armL' if c[0] < 0 else 'armR'
for p in set(tpart): print(p, (tpart == p).sum())

# ---- vertices of every triangle (triangles never share vertices between parts: poses are baked per triangle)
T = V[TRI]                                       # (n, 3, 3)
def mean_of(points): return np.array(points).mean(0)
def part_pts(p): return T[tpart == p].reshape(-1, 3)

# joints
J = {}
for leg in ('legA', 'legB'):
    P = part_pts(leg)
    sl = lambda a, b: P[(P[:, 2] >= a) & (P[:, 2] <= b)].mean(0)
    hz = CFG['legz']
    J[leg] = dict(hip=sl(hz - 0.1, hz), knee=sl(hz * 0.5 - 0.06, hz * 0.5 + 0.06))
for a in ('armL', 'armR'):
    P = part_pts(a)
    ax = abs(P[:, 0])
    sh = P[ax <= ax.min() + 0.08].mean(0)
    far = np.linalg.norm(P - sh, axis=1); hand = P[far >= far.max() * 0.93].mean(0)
    d = hand - sh; u = (P - sh) @ d / (d @ d)
    elbow = P[(u > 0.45) & (u < 0.55)].mean(0)
    J[a] = dict(sh=sh, elbow=elbow, hand=hand)
# the model is almost symmetric but the estimates are not: mirror the left arm
for k in ('sh', 'elbow', 'hand'): J['armR'][k] = J['armL'][k] * np.array([-1, 1, 1])
if 'head' in set(tpart):
    H = part_pts('head'); J['head'] = dict(neck=np.array([0.0, H[H[:, 2] < H[:, 2].min() + 0.1][:, 1].mean(), H[:, 2].min()]))
for k, v in J.items(): print(k, {a: tuple(np.round(b, 2)) for a, b in v.items()})

# ---- math
def smooth(x): x = np.clip(x, 0, 1); return x * x * (3 - 2 * x)
def rot_axis(p, pivot, axis, ang):
    axis = np.asarray(axis, float); axis = axis / np.linalg.norm(axis)
    q = p - pivot; c, s = math.cos(ang), math.sin(ang)
    return pivot + q * c + np.cross(axis, q) * s + np.outer(q @ axis, axis) * (1 - c)
def rot_between(p, pivot, a, b):
    a = a / np.linalg.norm(a); b = b / np.linalg.norm(b)
    ax = np.cross(a, b); n = np.linalg.norm(ax)
    if n < 1e-6: return p
    return rot_axis(p, pivot, ax / n, math.atan2(n, a @ b))

def leg_pose(leg, swing, bend):
    # swing: degrees, forward is positive (forward is -y); bend: degrees, the shin goes back
    P = part_pts(leg).copy(); j = J[leg]
    w = smooth((j['knee'][2] - P[:, 2]) / 0.15 + 0.5)          # 0 above the knee, 1 well below it
    Pb = rot_axis(P, j['knee'], (1, 0, 0), math.radians(bend))
    P = P + (Pb - P) * w[:, None]
    return rot_axis(P, j['hip'], (1, 0, 0), -math.radians(swing)).reshape(-1, 3, 3)

def dirv(side, out, down, fwd): return np.array([side * out, -fwd, -down], float)      # x right, y back, z up
def arm_pose(arm, up, fore):
    # up / fore = (out, down, fwd) weights of the direction of the upper arm and forearm, None = as modelled
    P = part_pts(arm).copy(); j = J[arm]; side = 1 if arm == 'armR' else -1
    if up is None and fore is None: return P.reshape(-1, 3, 3)
    d0 = j['elbow'] - j['sh']; f0 = j['hand'] - j['elbow']
    ax = j['hand'] - j['elbow']; u = (P - j['elbow']) @ ax / (ax @ ax)
    w = smooth(u / 0.3 + 0.5) if False else smooth((P - j['elbow']) @ (f0 / np.linalg.norm(f0)) / 0.25 + 0.5)   # forearm weight
    dU = dirv(side, *up) if up else d0
    dF = dirv(side, *fore) if fore else f0
    # forearm: first turn it from its own direction to dF relative to the upper arm movement
    Pf = rot_between(P, j['elbow'], rot_dir(f0, d0, dU), dF) if fore else P
    P = P + (Pf - P) * w[:, None]
    return rot_between(P, j['sh'], d0, dU).reshape(-1, 3, 3)
def rot_dir(v, a, b):
    # where v goes when the rotation a -> b is applied
    a = a / np.linalg.norm(a); b = b / np.linalg.norm(b)
    ax = np.cross(a, b); n = np.linalg.norm(ax)
    if n < 1e-6: return v
    ax /= n; ang = math.atan2(n, a @ b)
    return v * math.cos(ang) + np.cross(ax, v) * math.sin(ang) + ax * (v @ ax) * (1 - math.cos(ang))
def lerp_spec(a, b, t):
    if a is None or b is None: return b if t > 0.5 else a
    return tuple(tuple(np.array(x) * (1 - t) + np.array(y) * t) for x, y in zip(a, b))

poses = {}
def put(prefix, n, part, tris): poses[f'{prefix}_{n}'] = tris
# walk
for n in range(1, WALK_N + 1):
    ph = 2 * math.pi * (n - 1) / WALK_N
    for leg, sg in (('legA', 1), ('legB', -1)):
        sw = math.sin(ph) * sg
        bend = max(0.0, math.cos(ph) * sg) * CFG['bend']
        poses[f'{leg}_{n}'] = leg_pose(leg, sw * CFG['stride'], bend)

if NAME == 'charger':
    # (up, fore) = ((out, down, fwd), (out, down, fwd))
    K = {
        'rest': None,
        'raise1': (((0.3, -0.2, -0.2), (0.3, 0.2, 0.4))),
        'raise': (((0.3, -0.8, 0.1), (0.2, -0.5, 0.6))),
        'swing': (((0.2, 0.0, 0.9), (0.0, 0.0, 1.0))),
        'slam': (((0.15, 0.55, 0.8), (0.0, 0.5, 0.9))),
        'charge': (((0.3, 0.7, -0.6), (0.2, 0.8, -0.5))),
        'stun': (((0.25, 1.0, 0.1), (0.2, 1.0, 0.25))),
        'roar': (((0.9, -0.3, 0.1), (0.6, -0.8, 0.2))),
    }
    def spec(name):
        s = K[name]; return (None, None) if s is None else s
    seq = ['rest', 'raise1', 'raise', 'raise', 'swing', 'slam', 'slam', 'raise1']          # frames 1..8 (1 = rest, back to rest at the end)
    seq = ['rest', 'raise1', 'raise', 'raise', 'swing', 'slam', 'slam', 'rest']
    frames = seq + ['charge', 'stun', 'roar']
    for n, k in enumerate(frames, 1):
        up, fore = spec(k)
        for a in ('armL', 'armR'):
            poses[f'{a}_{n}'] = arm_pose(a, up, fore)
else:
    # spitter: rest = arms hang forward, then head back, snap forward
    rest = ((0.35, 0.8, 0.5), (0.1, 0.5, 0.9))
    reach = ((0.5, -0.1, 0.8), (0.2, -0.3, 1.0))
    flare = ((1.0, 0.0, 0.1), (0.8, -0.3, 0.3))
    arms = [rest, flare, flare, flare, reach, reach, rest, rest]
    heads = [0, -10, -25, -35, 5, 25, 15, 5]            # degrees, negative = the face goes up
    for n in range(1, 9):
        up, fore = arms[n - 1]
        for a in ('armL', 'armR'):
            poses[f'{a}_{n}'] = arm_pose(a, up, fore)
        poses[f'head_{n}'] = rot_axis(part_pts('head'), J['head']['neck'], (1, 0, 0), math.radians(heads[n - 1])).reshape(-1, 3, 3)

os.makedirs(OUT, exist_ok=True)
np.savez(f'{OUT}/{NAME}_poses.npz', uv=UV, tpart=tpart, body=T[tpart == 'body'], **poses)
print('poses', len(poses), 'saved', f'{OUT}/{NAME}_poses.npz')
