#!/usr/bin/env python3
# Turns the baked poses of the rigged boss (tools/boss/boss_rig.py) into a CoD4 flipbook model.
# CoD4 can't play skeleton animations on a script model, so like the zombie the model holds every pose as its own
# bone: tag_walk_1 .. (both legs in one pose), tag_axe_1 .., tag_saw_1 .., and the script shows one after
# another with showPart / hidePart (see _boss.gsc). The converter allows 32 surfaces (bones with geometry)
# per model, so the body + walk + gun + sword poses together must stay below that (checked at the end).
#   python3 boss_flipbook.py <warlord|behemoth|tesla|charger|spitter|brood|servant|eyebrain|alien_mothership|alien_scout|pyramid|cyborg|abomination> <Meshy folder with the .png files> <folder with boss_poses.npz> <output folder>
# Writes xmodel_export (game units, x forward, y left, z up, feet on z=0), the TGA textures, {NAME}_anim.json
# (the poses for the web preview).
import sys, os, glob, json, base64
import numpy as np
from PIL import Image

BOSSES = {
    # scale: model units -> CoD4 units, lift: height above the floor, groups: (bone prefix, npz keys with {n} for the
    # frame number, parts whose uv are used), flash: the pose and parts where tag_flash (end of the barrel) is read
    'warlord': dict(scale=216.0, lift=0.0, poses='warlord_poses.npz', flash='cannon_4',
                    groups=[('tag_walk_', ['legA_{n}', 'legB_{n}'], ['legA', 'legB']), ('tag_claw_', ['claw_{n}'], ['claw']), ('tag_cannon_', ['cannon_{n}'], ['cannon'])]),
    'behemoth': dict(scale=360.0, lift=0.0, poses='behemoth_poses.npz', flash='plasma_4', front=True,
                     groups=[('tag_walk_', ['legA_{n}', 'legB_{n}'], ['legA', 'legB']), ('tag_punch_', ['punch_{n}'], ['fist']), ('tag_plasma_', ['plasma_{n}'], ['fist']), ('tag_summon_', ['summon_{n}'], ['wing'])]),
    # small brain servant: one static surface (the script bobs it), 0.35 model units -> about 40 CoD units, floats 20 up
    'servant': dict(scale=115.0, lift=20.0, poses='servant_poses.npz', flash=None, groups=[]),
    # Eye Brain: static, 0.6 model units -> 72 CoD units (a player), floats 40 up. eye = where the red eye is in Meshy units
    # (x right, y back, z up; the face looks to -y), tag_flash is put there and the ray starts at it
    'eyebrain': dict(scale=120.0, lift=40.0, poses='eyebrain_poses.npz', flash=None, eye=(0.0, -0.27, 0.39), groups=[]),
    # Alien ships (random event, _alienship.gsc). Their Meshy FBX is y up with the nose to +z (axes='yup'). center puts the
    # origin in the middle of the model, nose = tag_flash is the tip of the nose (where the ray comes out)
    'alien_mothership': dict(scale=500.0, lift=0.0, poses='alien_mothership_poses.npz', flash=None, axes='yup', center=True, groups=[]),
    'alien_scout': dict(scale=143.0, lift=0.0, poses='alien_scout_poses.npz', flash=None, axes='yup', center=True, nose=True, groups=[]),
    # Supply Drop and Meteor Shower events (_ev_supply.gsc, _ev_meteors.gsc). Same y up Meshy export; ground = origin on the
    # floor (the crate stands on it, the parachute's payload box hangs at the origin). The meteor's flame tail points
    # to -x (axes='tail': the model is turned so the tail is behind it, it flies along +x), origin in the middle.
    'supplycrate': dict(scale=90.0, lift=0.0, poses='supplycrate_poses.npz', flash=None, axes='yup', ground=True, groups=[]),
    'parachute': dict(scale=332.0, lift=0.0, poses='parachute_poses.npz', flash=None, axes='yup', ground=True, groups=[]),
    'meteor': dict(scale=75.0, lift=0.0, poses='meteor_poses.npz', flash=None, axes='tail', center=True, groups=[]),
    # Eye of the Void (_pyramid.gsc): z up Meshy export, pyramid with the apex up, an eye on the -y (front) face. 1.0 model units ->
    # 800 CoD units tall (about 660 wide). zcenter = origin in the middle of the height (it hovers). eye = the middle of the eye,
    # just in front of its rings (Meshy x right, y back, z up), tag_flash is put there and the rays and rockets start at it
    'pyramid': dict(scale=800.0, lift=0.0, poses='pyramid_poses.npz', flash=None, zcenter=True, eye=(0.0, -0.30, 0.02), groups=[]),
    # Demonic cyborg (enemy dropped by the pyramid, _pyramid.gsc): rigged by cyborg_rig.py. 1.0 model units -> 80 CoD units (a player
    # is 72), feet on the floor. tag_walk_1..10 = both legs and the right arm in one pose (looped by the script), tag_armwalk_1..10 = the blade arm in the same walk,
    # tag_melee_1..8 = the blade arm slashing (tag_melee_1 is shown at rest)
    'cyborg': dict(scale=80.0, lift=0.0, poses='cyborg_poses.npz', flash=None,
                   groups=[('tag_walk_', ['legA_{n}', 'legB_{n}', 'armB_{n}'], ['legA', 'legB', 'armB']), ('tag_armwalk_', ['armAw_{n}'], ['armA']), ('tag_melee_', ['melee_{n}'], ['armA'])]),
    # Abomination cyborg (big hi-tech zombie from the pyramid, _pyramid.gsc), rigged by abom_rig.py: 3.0 model units -> 110 CoD units (scale 36.7), feet on
    # the floor. tag_walk_1..12 = both legs, tag_rocket_1..6 / tag_ray_1..6 = recoil of the rocket launcher arm (+x) and the raygun arm (-x),
    # tags (Meshy coordinates) = tag_rocket and tag_ray are the weapon muzzles (the shots start there)
    'abomination': dict(scale=36.7, lift=0.0, poses='abomination_poses.npz', flash=None,
                        tags={'tag_rocket': (1.43, -0.70, 2.33), 'tag_ray': (-1.51, -0.73, 2.36)},
                        groups=[('tag_walk_', ['legA_{n}', 'legB_{n}'], ['legA', 'legB']), ('tag_rocket_', ['rocket_{n}'], ['gunR']), ('tag_ray_', ['ray_{n}'], ['gunL'])]),
    # Tesla Colossus (tesla_rig.py): 5.0 model units tall -> 300 CoD units (about 4 players), feet on the floor, faces -y.
    # tag_walk_1..12 = both legs, tag_melee_1..8 = both fists (double slam), tag_cast_1..6 = both arms rising (field / lightning).
    # eye = the chest core, tag_flash is put there
    'tesla': dict(scale=60.0, lift=0.0, poses='tesla_poses.npz', flash=None, eye=(0.0, -1.1, 3.0),
                  groups=[('tag_walk_', ['legA_{n}', 'legB_{n}'], ['legA', 'legB']), ('tag_melee_', ['meleeL_{n}', 'meleeR_{n}'], ['armL', 'armR']), ('tag_cast_', ['castL_{n}', 'castR_{n}'], ['armL', 'armR'])]),
    # Charger and Spitter zombies (zombie_rig.py, _charger.gsc / _spitter.gsc): 2.5 model units tall. Charger 110 CoD units (1.5 players),
    # tag_walk_1..12 = both legs, tag_arm_1..11 = both arms (1 rest, 2..8 double slam, 9 charge, 10 stunned, 11 roar).
    # Spitter 80 units, tag_walk_1..12 = both legs, tag_up_1..8 = head and arms (1 rest, 2..8 spit). eye = the mouth, tag_flash is put there
    'charger': dict(scale=44.0, lift=0.0, poses='charger_poses.npz', flash=None, eye=(0.0, -0.45, 2.3),
                    groups=[('tag_walk_', ['legA_{n}', 'legB_{n}'], ['legA', 'legB']), ('tag_arm_', ['armL_{n}', 'armR_{n}'], ['armL', 'armR'])]),
    'spitter': dict(scale=32.0, lift=0.0, poses='spitter_poses.npz', flash=None, eye=(0.0, -0.25, 2.3),
                    groups=[('tag_walk_', ['legA_{n}', 'legB_{n}'], ['legA', 'legB']), ('tag_up_', ['head_{n}', 'armL_{n}', 'armR_{n}'], ['head', 'armL', 'armR'])]),
    'brood': dict(scale=150.0, lift=100.0, poses='brood_poses.npz', flash=None,
                  groups=[('tag_walk_', ['tent_{n}'], ['tent']), ('tag_summon_', ['summon_{n}'], ['tent'])]),
}
NAME = sys.argv[-4]; SRC, POSES, OUT = sys.argv[-3], sys.argv[-2], sys.argv[-1]
CFG = BOSSES[NAME]; SCALE = CFG['scale']
d = np.load(f'{POSES}/{CFG["poses"]}', allow_pickle=True)
uv = d['uv'].copy(); tpart = d['tpart']
uv[:, :, 1] = 1.0 - uv[:, :, 1]          # same V flip as tools/weapons/meshy_to_xmodel.py
MODEL = f'btd_{NAME}'; MAT = f'mtl_btd_{NAME}'

poses = []   # (bone name, triangles (n,3,3) in meshy units, uv (n,3,2))
poses.append(('body', d['body'], uv[tpart == 'body']))
FIRST = ['body']
for prefix, keys, uvparts in CFG['groups']:
    n = 1
    while keys[0].format(n=n) in d.files:
        poses.append((f'{prefix}{n}', np.concatenate([d[k.format(n=n)] for k in keys]), np.concatenate([uv[tpart == p] for p in uvparts]))); n += 1
    FIRST.append(prefix + '1')
SURFACES = len(poses)
assert SURFACES <= 32, f'{SURFACES} surfaces, the CoD4 converter allows 32'
pos = d['body']

# meshy (x right, y back, z up) -> cod (x forward, y left, z up); feet on the floor; scaled
zmin = min(t[:, :, 2].min() for _, t, _ in poses)
zmid = (min(t[:, :, 1].min() for _, t, _ in poses) + max(t[:, :, 1].max() for _, t, _ in poses)) / 2   # yup models: the middle of the height
zmid_z = (zmin + max(t[:, :, 2].max() for _, t, _ in poses)) / 2
if CFG.get('ground'):
    zmid = min(t[:, :, 1].min() for _, t, _ in poses)      # origin on the floor
if CFG.get('axes') == 'tail':
    # the flame tail is the vertex farthest from the middle; forward = away from it, up = model y made square to forward
    V = d['body'].reshape(-1, 3); ctr = (V.min(0) + V.max(0)) / 2
    far = V[np.argmax(np.linalg.norm(V - ctr, axis=1))]
    FW = ctr - far; FW /= np.linalg.norm(FW)
    UP = np.array([0.0, 1.0, 0.0]) - FW[1] * FW; UP /= np.linalg.norm(UP)
    LF = np.cross(UP, FW)
    print('tail direction', (far - ctr).round(2))
def to_cod(t):
    t = t.reshape(-1, 3).copy(); x, y, z = t[:, 0].copy(), t[:, 1].copy(), t[:, 2].copy()
    if CFG.get('axes') == 'tail':
        q = t - ctr
        return np.stack([q @ FW, q @ LF, q @ UP], 1).reshape(-1, 3, 3) * SCALE + np.array([0, 0, CFG['lift']])
    if CFG.get('axes') == 'yup':     # y up, nose to +z: cod forward = z, left = x, up = y
        return np.stack([z, x, y - zmid], 1).reshape(-1, 3, 3) * SCALE + np.array([0, 0, CFG['lift']])
    return np.stack([-y, x, z - (zmid_z if CFG.get('zcenter') else zmin)], 1).reshape(-1, 3, 3) * SCALE + np.array([0, 0, CFG['lift']])
if CFG['flash'] and CFG.get('front'):
    P = to_cod(d[CFG['flash']]).reshape(-1, 3); tip = P[P[:, 0] >= P[:, 0].max() - 3].mean(0); tip[1] = 0.0   # in front, between both barrels
elif CFG['flash']:
    R = to_cod(d[CFG['flash'].replace('_4', '_1')]).reshape(-1, 3); sh = R[R[:, 2] >= R[:, 2].max() - 5].mean(0)   # shoulder, does not move
    P = to_cod(d[CFG['flash']]).reshape(-1, 3)
    far = np.linalg.norm(P - sh, axis=1); tip = P[far >= far.max() * 0.97].mean(0)   # the end of the barrel in the firing pose
elif CFG.get('nose'):
    P = to_cod(d['body']).reshape(-1, 3); tip = P[P[:, 0] >= P[:, 0].max() - 4].mean(0)   # tip of the nose, in the middle
elif CFG.get('eye'):
    e = np.array(CFG['eye'], dtype=float); tip = to_cod(np.array([[e, e, e]])).reshape(-1, 3)[0]
else:
    tip = np.array([0.0, 0.0, 100.0])

# ---- xmodel_export
def face_normals(t): n = np.cross(t[:, 1]-t[:, 0], t[:, 2]-t[:, 0]); l = np.linalg.norm(n, axis=1, keepdims=True); return n / np.maximum(l, 1e-12)
EXTRA = {n: to_cod(np.array([[e, e, e]])).reshape(-1, 3)[0] for n, e in CFG.get('tags', {}).items()}
bones = ['tag_origin'] + [n for n, _, _ in poses if n != 'body'] + ['tag_flash'] + list(EXTRA)
vertex_lines, face_lines = [], []
verts = {}; vlist = []; flist = []
for name, tri, tuv in poses:
    bone = 0 if name == 'body' else bones.index(name)
    t = to_cod(tri); fn = face_normals(t)
    area = np.linalg.norm(np.cross(t[:, 1]-t[:, 0], t[:, 2]-t[:, 0]), axis=1)
    ok = area > 1e-4                          # degenerate triangles have no normal, the converter rejects them
    t, fn, tuv = t[ok], fn[ok], tuv[ok]
    # smooth normals: average the face normals of triangles that share a position inside this pose
    key = np.round(t.reshape(-1, 3), 3); acc = {}
    for i in range(len(t)):
        for c in range(3): acc.setdefault(tuple(key[i*3+c]), np.zeros(3)); acc[tuple(key[i*3+c])] += fn[i]
    for i in range(len(t)):
        fv = []
        for c in range(3):
            k = (bone, tuple(key[i*3+c]))
            if k not in verts: verts[k] = len(vlist); vlist.append((bone, t[i, c]))
            n = acc[tuple(key[i*3+c])]
            if np.linalg.norm(n) < 1e-3: n = fn[i]      # opposite faces cancelled out: use the face normal
            n = n / max(np.linalg.norm(n), 1e-12)
            fv.append((verts[k], n, tuv[i, c]))
        flist.append([fv[0], fv[2], fv[1]])      # winding as in tools/weapons/meshy_to_xmodel.py

os.makedirs(f'{OUT}/model_export/btd_bosses', exist_ok=True); os.makedirs(f'{OUT}/texture_assets/btd_bosses', exist_ok=True)
L = ['// Generated by tools/boss/boss_flipbook.py', '', 'MODEL', 'VERSION 6', '', f'NUMBONES {len(bones)}']
for i, b in enumerate(bones): L.append(f'BONE {i} {-1 if i == 0 else 0} "{b}"')
for i, b in enumerate(bones):
    o = tip if b == 'tag_flash' else (EXTRA[b] if b in EXTRA else (0, 0, 0))
    L += ['', f'BONE {i}', 'OFFSET %f %f %f' % tuple(o), 'SCALE 1.000000 1.000000 1.000000', 'X 1.000000 0.000000 0.000000', 'Y 0.000000 1.000000 0.000000', 'Z 0.000000 0.000000 1.000000']
L += ['', '', f'NUMVERTS {len(vlist)}']
for i, (b, p) in enumerate(vlist): L += [f'VERT {i}', 'OFFSET %f %f %f' % tuple(p), 'BONES 1', f'BONE {b} 1.000000', '']
L += ['', f'NUMFACES {len(flist)}']
for f in flist:
    L.append('TRI 0 0 0 0')
    for vi, n, u in f: L += [f'VERT {vi}', 'NORMAL %f %f %f' % tuple(n), 'COLOR 1.000000 1.000000 1.000000 1.000000', 'UV 1 %f %f' % tuple(u), '']
L += ['', 'NUMOBJECTS 1', 'OBJECT 0 "mesh"', '', 'NUMMATERIALS 1',
      f'MATERIAL 0 "{MAT}" "Lambert" "color:{MODEL}_col.tga"', 'COLOR 0.000000 0.000000 0.000000 1.000000',
      'TRANSPARENCY 0.000000 0.000000 0.000000 1.000000', 'AMBIENTCOLOR 0.000000 0.000000 0.000000 1.000000',
      'INCANDESCENCE 0.000000 0.000000 0.000000 1.000000', 'COEFFS 0.800000 0.000000', 'GLOW 0.000000 0',
      'REFRACTIVE 6 1.000000', 'SPECULARCOLOR -1.000000 -1.000000 -1.000000 1.000000',
      'REFLECTIVECOLOR -1.000000 -1.000000 -1.000000 1.000000', 'REFLECTIVE -1 1.000000', 'BLINN -1.000000 -1.000000', 'PHONG -1.000000']
open(f'{OUT}/model_export/btd_bosses/{MODEL}.xmodel_export', 'w').write('\n'.join(L) + '\n')

# ---- textures
pngs = glob.glob(f'{SRC}/*.png') + glob.glob(f'{SRC}/*/*.png')
col = [p for p in pngs if p.endswith(('_tri.png', '_texture.png'))][0]; nrm = [p for p in pngs if p.endswith('_normal.png')]
Image.open(col).convert('RGB').resize((1024, 1024), Image.LANCZOS).save(f'{OUT}/texture_assets/btd_bosses/{MODEL}_col.tga')
# a Meshy export without a normal map (the servant) gets a flat one, so the material still has its _nml.tga
(Image.open(nrm[0]).convert('RGB').resize((1024, 1024), Image.LANCZOS) if nrm else Image.new('RGB', (1024, 1024), (128, 128, 255))).save(f'{OUT}/texture_assets/btd_bosses/{MODEL}_nml.tga')

# ---- preview data for the web page: int16 positions per pose (cod units * 20), uv once per part
def b64(a): return base64.b64encode(a.tobytes()).decode()
prev = {'muzzle': [round(float(x), 2) for x in tip], 'parts': []}
done_uv = {}
for name, tri, tuv in poses:
    q = np.round(to_cod(tri).reshape(-1) * 20).astype('<i2')
    prev['parts'].append({'n': name, 'p': b64(q), 'u': b64(tuv.reshape(-1).astype('<f4')) if name in FIRST else ''})
json.dump(prev, open(f'{OUT}/{NAME}_anim.json', 'w'), separators=(',', ':'))
print('surfaces', SURFACES, 'triangles', len(flist), 'vertices', len(vlist), 'bones', len(bones), 'muzzle', tip.round(1), 'height', round(to_cod(pos).reshape(-1, 3)[:, 2].max(), 1))
