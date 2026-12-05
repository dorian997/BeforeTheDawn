#!/usr/bin/env python3
# Turns the Meshy "mechanical spider boss" FBX into a CoD4 flipbook model, the same way the zombie works:
# the model is cut into body, 4 legs, gun arm and sword arm, and every leg / arm exists in several poses.
# Each pose is its own bone (tag_leg1_1 .. tag_leg1_8, tag_gun_1 .., tag_sword_1 ..) and the script shows one
# pose after another with showPart / hidePart (see _boss.gsc). No Blender needed, only numpy and pillow:
#   python3 reaper_flipbook.py <meshy folder with the .fbx and .png files> <output folder>
# Writes xmodel_export (game units, x forward, y left, z up, feet on z=0), the TGA textures and
# reaper_anim.json (the poses for the web preview).
import sys, os, glob, struct, zlib, json, base64
import numpy as np
from PIL import Image

SRC, OUT = sys.argv[-2], sys.argv[-1]
SCALE = 90.0                      # model units -> CoD4 units (the model is 1.6 tall, so about 144 units, twice a player)
WALK_FRAMES, GUN_FRAMES, SWORD_FRAMES = 8, 3, 8

# ---- read the FBX (binary 7.4, one mesh) without Blender
def read_fbx(path):
    d = open(path, 'rb').read(); res = {}
    def arr(t, p):
        n, enc, cl = struct.unpack_from('<III', d, p); raw = d[p+12:p+12+cl]
        if enc: raw = zlib.decompress(raw)
        return np.frombuffer(raw, dtype={'d':'<f8','f':'<f4','i':'<i4','l':'<i8'}[t]), 12+cl
    def node(o, path):
        end, npr, pl = struct.unpack_from('<III', d, o); o += 12
        nl = d[o]; o += 1; name = d[o:o+nl].decode(errors='replace'); o += nl
        if end == 0: return None
        p = o; props = []
        for _ in range(npr):
            t = chr(d[p]); p += 1
            if t in 'YCIFDL': p += {'Y':2,'C':1,'I':4,'F':4,'D':8,'L':8}[t]; props.append(None)
            elif t in 'SR': l = struct.unpack_from('<I', d, p)[0]; p += 4 + l; props.append(None)
            else: a, adv = arr(t, p); props.append(a); p += adv
        full = path + '/' + name
        if name in ('Vertices', 'PolygonVertexIndex', 'UV', 'UVIndex') and props and props[0] is not None:
            res.setdefault(full, props[0])
        o += pl
        while o < end:
            r = node(o, full)
            if r is None: o += 13; break
            o = r
        return end
    o = 27
    while o < len(d) - 200:
        r = node(o, '')
        if r is None: break
        o = r
    V = res['/Objects/Geometry/Vertices'].reshape(-1, 3); P = res['/Objects/Geometry/PolygonVertexIndex'].copy()
    UV = res['/Objects/Geometry/LayerElementUV/UV'].reshape(-1, 2); UVI = res['/Objects/Geometry/LayerElementUV/UVIndex']
    P[P < 0] = -P[P < 0] - 1
    pos = V[P].reshape(-1, 3, 3).astype(np.float64)
    uv = UV[UVI].reshape(-1, 3, 2).astype(np.float64)
    uv[:, :, 1] = 1.0 - uv[:, :, 1]          # same V flip as tools/weapons/meshy_to_xmodel.py
    return pos, uv

fbx = glob.glob(f'{SRC}/*.fbx') + glob.glob(f'{SRC}/*/*.fbx')
pos, uv = read_fbx(fbx[0])
cen = pos.mean(1)

# ---- cut into parts. Feet and the four leg directions were read off the model (Meshy units, x right, y back, z up).
FEET = {'leg1': (-0.88, 0.23), 'leg2': (0.26, 0.72), 'leg3': (-0.49, -0.70), 'leg4': (0.77, -0.18)}
DIRS = {k: np.array(v) / np.linalg.norm(v) for k, v in FEET.items()}
LEGPHASE = {'leg1': 0.0, 'leg4': 0.0, 'leg2': 0.5, 'leg3': 0.5}   # opposite legs move together
r = np.linalg.norm(cen[:, :2], axis=1)
part = np.array(['body'] * len(cen), dtype=object)
for i, p in enumerate(cen):
    best = None
    for k, dv in DIRS.items():
        along = p[:2] @ dv; perp = abs(p[0]*dv[1] - p[1]*dv[0])
        if along > 0.30 and perp < 0.28 and p[2] < 0.0 and (best is None or perp < best[0]): best = (perp, k)
    if best: part[i] = best[1]
    elif -0.02 < p[2] < 0.48 and r[i] > 0.25:
        if p[0] < -0.2 and p[2] > 0.0: part[i] = 'gun'
        elif p[0] > 0.25 and p[2] > -0.05: part[i] = 'sword'

def smooth(x): x = np.clip(x, 0, 1); return x*x*(3-2*x)
FWD = np.array([0.0, -1.0, 0.0])          # the model faces -y

def leg_pose(name, s):
    """s in [0,1): walk cycle. Returns the leg's vertices moved by the foot offset, weighted from hip (0) to foot (1)."""
    m = part == name; v = pos[m].reshape(-1, 3).copy()
    dv = DIRS[name]; foot_along = FEET[name] @ dv
    w = smooth(((v[:, :2] @ dv) - 0.30) / (foot_along - 0.30))
    q = (s + LEGPHASE[name]) % 1.0
    STRIDE, LIFT, TUCK = 0.16, 0.20, 0.06
    if name == 'leg4': LIFT, TUCK = 0.12, 0.03     # the blade hangs above this leg
    if q < 0.5:   fwd, lift = STRIDE - 2*STRIDE*(q/0.5), 0.0            # on the ground, sliding back
    else:
        u = (q - 0.5)/0.5; fwd, lift = -STRIDE + 2*STRIDE*u, np.sin(np.pi*u)   # in the air, swinging forward
    off = FWD[None, :] * (fwd*w)[:, None]
    off[:, 2] += LIFT*lift*w**1.5
    off[:, :2] -= dv[None, :] * (TUCK*lift*w**1.5)[:, None]
    return (v + off).reshape(-1, 3, 3)

def rot(axis, ang):
    axis = np.array(axis, float); axis /= np.linalg.norm(axis); c, s = np.cos(ang), np.sin(ang); x, y, z = axis
    return np.array([[c+x*x*(1-c), x*y*(1-c)-z*s, x*z*(1-c)+y*s],
                     [y*x*(1-c)+z*s, c+y*y*(1-c), y*z*(1-c)-x*s],
                     [z*x*(1-c)-y*s, z*y*(1-c)+x*s, c+z*z*(1-c)]])

GUN_SHOULDER = np.array([-0.33, 0.0, 0.30]); SWORD_SHOULDER = np.array([0.30, 0.0, 0.35])
def gun_pose(k):
    m = part == 'gun'; v = pos[m].reshape(-1, 3).copy()
    back = [0.0, 0.13, 0.06][k]; kick = [0.0, 0.16, 0.07][k]   # recoil along the barrel and a small muzzle climb
    w = smooth((np.linalg.norm(v - GUN_SHOULDER, axis=1) - 0.2) / 0.4)
    v = v + np.array([0.0, back, 0.0])[None, :] * w[:, None]
    R = rot((1, 0, 0), -kick)                                    # pitch around the shoulder
    pivot = GUN_SHOULDER
    vr = (v - pivot) @ R.T + pivot
    return (v + (vr - v) * w[:, None]).reshape(-1, 3, 3)

# (raise deg, sweep deg). The resting blade is raised 40 degrees so it does not hang into the legs.
SWORD_KEYS = [(40, 0), (48, -10), (60, -25), (72, -35), (58, 8), (46, 40), (42, 25), (40, 6)]
def sword_pose(k):
    m = part == 'sword'; v = pos[m].reshape(-1, 3).copy()
    raise_deg, sweep_deg = SWORD_KEYS[k]
    w = smooth((np.linalg.norm(v - SWORD_SHOULDER, axis=1) - 0.15) / 0.35)
    R = rot((0, 0, 1), np.radians(sweep_deg)) @ rot((0, 1, 0), np.radians(raise_deg))
    vr = (v - SWORD_SHOULDER) @ R.T + SWORD_SHOULDER
    return (v + (vr - v) * w[:, None]).reshape(-1, 3, 3)

# ---- every pose of every part
poses = []   # (bone name, triangles (n,3,3) in meshy units, uv (n,3,2))
poses.append(('body', pos[part == 'body'], uv[part == 'body']))
for name in FEET:
    for f in range(WALK_FRAMES):
        poses.append((f'tag_{name}_{f+1}', leg_pose(name, f / WALK_FRAMES), uv[part == name]))
for f in range(GUN_FRAMES):
    poses.append((f'tag_gun_{f+1}', gun_pose(f), uv[part == 'gun']))
for f in range(SWORD_FRAMES):
    poses.append((f'tag_sword_{f+1}', sword_pose(f), uv[part == 'sword']))

# meshy (x right, y back, z up) -> cod (x forward, y left, z up); feet on the floor; scaled
zmin = pos[:, :, 2].min()
def to_cod(t):
    t = t.reshape(-1, 3).copy(); x, y, z = t[:, 0].copy(), t[:, 1].copy(), t[:, 2].copy()
    return np.stack([-y, x, z - zmin], 1).reshape(-1, 3, 3) * SCALE
gun_tri = to_cod(poses[1 + 4*WALK_FRAMES][1])
muz = gun_tri.reshape(-1, 3)
tip = muz[muz[:, 0] > muz[:, 0].max() - 2.0].mean(0)       # muzzle: the tip of the gun barrel

# ---- xmodel_export
def face_normals(t): n = np.cross(t[:, 1]-t[:, 0], t[:, 2]-t[:, 0]); l = np.linalg.norm(n, axis=1, keepdims=True); return n / np.maximum(l, 1e-12)
bones = ['tag_origin'] + [n for n, _, _ in poses if n != 'body'] + ['tag_flash']
vertex_lines, face_lines = [], []
verts = {}; vlist = []; flist = []
for name, tri, tuv in poses:
    bone = 0 if name == 'body' else bones.index(name)
    t = to_cod(tri); fn = face_normals(t)
    # smooth normals: average the face normals of triangles that share a position inside this pose
    key = np.round(t.reshape(-1, 3), 3); acc = {}
    for i in range(len(t)):
        for c in range(3): acc.setdefault(tuple(key[i*3+c]), np.zeros(3)); acc[tuple(key[i*3+c])] += fn[i]
    for i in range(len(t)):
        fv = []
        for c in range(3):
            k = (bone, tuple(key[i*3+c]))
            if k not in verts: verts[k] = len(vlist); vlist.append((bone, t[i, c]))
            n = acc[tuple(key[i*3+c])]; n = n / max(np.linalg.norm(n), 1e-12)
            fv.append((verts[k], n, tuv[i, c]))
        flist.append([fv[0], fv[2], fv[1]])      # winding as in tools/weapons/meshy_to_xmodel.py

os.makedirs(f'{OUT}/model_export/btd_bosses', exist_ok=True); os.makedirs(f'{OUT}/texture_assets/btd_bosses', exist_ok=True)
L = ['// Generated by tools/boss/reaper_flipbook.py', '', 'MODEL', 'VERSION 6', '', f'NUMBONES {len(bones)}']
for i, b in enumerate(bones): L.append(f'BONE {i} {-1 if i == 0 else 0} "{b}"')
for i, b in enumerate(bones):
    o = tip if b == 'tag_flash' else (0, 0, 0)
    L += ['', f'BONE {i}', 'OFFSET %f %f %f' % tuple(o), 'SCALE 1.000000 1.000000 1.000000', 'X 1.000000 0.000000 0.000000', 'Y 0.000000 1.000000 0.000000', 'Z 0.000000 0.000000 1.000000']
L += ['', '', f'NUMVERTS {len(vlist)}']
for i, (b, p) in enumerate(vlist): L += [f'VERT {i}', 'OFFSET %f %f %f' % tuple(p), 'BONES 1', f'BONE {b} 1.000000', '']
L += ['', f'NUMFACES {len(flist)}']
for f in flist:
    L.append('TRI 0 0 0 0')
    for vi, n, u in f: L += [f'VERT {vi}', 'NORMAL %f %f %f' % tuple(n), 'COLOR 1.000000 1.000000 1.000000 1.000000', 'UV 1 %f %f' % tuple(u), '']
L += ['', 'NUMOBJECTS 1', 'OBJECT 0 "mesh"', '', 'NUMMATERIALS 1',
      'MATERIAL 0 "mtl_btd_reaper" "Lambert" "color:btd_reaper_col.tga"', 'COLOR 0.000000 0.000000 0.000000 1.000000',
      'TRANSPARENCY 0.000000 0.000000 0.000000 1.000000', 'AMBIENTCOLOR 0.000000 0.000000 0.000000 1.000000',
      'INCANDESCENCE 0.000000 0.000000 0.000000 1.000000', 'COEFFS 0.800000 0.000000', 'GLOW 0.000000 0',
      'REFRACTIVE 6 1.000000', 'SPECULARCOLOR -1.000000 -1.000000 -1.000000 1.000000',
      'REFLECTIVECOLOR -1.000000 -1.000000 -1.000000 1.000000', 'REFLECTIVE -1 1.000000', 'BLINN -1.000000 -1.000000', 'PHONG -1.000000']
open(f'{OUT}/model_export/btd_bosses/btd_reaper.xmodel_export', 'w').write('\n'.join(L) + '\n')

# ---- textures
pngs = glob.glob(f'{SRC}/*.png') + glob.glob(f'{SRC}/*/*.png')
col = [p for p in pngs if p.endswith('_tri.png')][0]; nrm = [p for p in pngs if p.endswith('_normal.png')][0]
Image.open(col).convert('RGB').resize((1024, 1024), Image.LANCZOS).save(f'{OUT}/texture_assets/btd_bosses/btd_reaper_col.tga')
Image.open(nrm).convert('RGB').resize((1024, 1024), Image.LANCZOS).save(f'{OUT}/texture_assets/btd_bosses/btd_reaper_nml.tga')

# ---- preview data for the web page: int16 positions per pose (cod units * 20), uv once per part
def b64(a): return base64.b64encode(a.tobytes()).decode()
prev = {'muzzle': [round(float(x), 2) for x in tip], 'parts': []}
done_uv = {}
for name, tri, tuv in poses:
    q = np.round(to_cod(tri).reshape(-1) * 20).astype('<i2')
    prev['parts'].append({'n': name, 'p': b64(q), 'u': b64(tuv.reshape(-1).astype('<f4')) if name in ('body', 'tag_leg1_1', 'tag_leg2_1', 'tag_leg3_1', 'tag_leg4_1', 'tag_gun_1', 'tag_sword_1') else ''})
json.dump(prev, open(f'{OUT}/reaper_anim.json', 'w'), separators=(',', ':'))
print('triangles', len(flist), 'vertices', len(vlist), 'bones', len(bones), 'muzzle', tip.round(1), 'height', round(to_cod(pos).reshape(-1, 3)[:, 2].max(), 1))
