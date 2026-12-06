# Converts one Meshy FBX export into a CoD4 xmodel_export plus 1024px TGA textures for a class weapon
# (custom_weapons/CLASS_WEAPONS.md). Needs only Blender's Python and Pillow (pip install bpy pillow); it writes the
# xmodel_export text itself, so PyCoD is not needed.
#
#   python3 tools/weapons/meshy_class_weapon.py <unpacked meshy folder> <weapon id> <muzzle axis> <length in inches> \
#           <grip h> <grip v> <muzzle h> <muzzle v>
#
# <weapon id> is the weapon file name without _mp (capacitorrifle). <muzzle axis> is +x, -x, -y or +y: the Meshy axis the
# barrel points along. The grip and muzzle values are read off a side render in Meshy units (the long axis is 1.0);
# the grip becomes the origin, so changing it shifts how the gun sits in the hands. Example (Capacitor Rifle):
#   python3 tools/weapons/meshy_class_weapon.py /tmp/Meshy_AI_Capacitor_Rifle... capacitorrifle +y 40 -0.24 -0.065 0.495 0.077
import bpy, sys, os, glob
from PIL import Image
from mathutils import Vector, Matrix

folder, wid, axis, length, gh, gv, mh, mv = sys.argv[-8:]
length, gh, gv, mh, mv = map(float, (length, gh, gv, mh, mv))
ROOT = os.getcwd()
ROT = {
 '+x': Matrix(((1,0,0),(0,1,0),(0,0,1))),
 '-x': Matrix(((-1,0,0),(0,-1,0),(0,0,1))),
 '-y': Matrix(((0,-1,0),(1,0,0),(0,0,1))),
 '+y': Matrix(((0,1,0),(-1,0,0),(0,0,1))),
}
R = ROT[axis]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.fbx(filepath=glob.glob(f'{folder}/*.fbx')[0])
ob = [o for o in bpy.data.objects if o.type == 'MESH'][0]
me, mw = ob.data, ob.matrix_world
nm = mw.to_3x3().inverted().transposed()
me.calc_loop_triangles()
uvl = me.uv_layers.active.data
def side(h, v): return Vector((h, 0, v)) if axis in ('-x', '+x') else Vector((0, h, v))
g = R @ (side(gh, gv) * length)
mz = R @ (side(mh, mv) * length) - g
verts = [tuple(R @ ((mw @ v.co) * length) - g) for v in me.vertices]
def fmt(*a): return ' '.join('%.6f' % x for x in a)
out = ['// Export time: converted from Meshy by tools/weapons/meshy_class_weapon.py', '', 'MODEL', 'VERSION 6', '', 'NUMBONES 3',
       'BONE 0 -1 "tag_weapon"', 'BONE 1 0 "tag_flash"', 'BONE 2 0 "tag_brass"', '']
for i, off in enumerate(((0, 0, 0), tuple(mz), (mz.x * 0.25, 0.0, 1.5))):
    out += [f'BONE {i}', 'OFFSET ' + fmt(*off), 'SCALE 1.000000 1.000000 1.000000', 'X 1.000000 0.000000 0.000000',
            'Y 0.000000 1.000000 0.000000', 'Z 0.000000 0.000000 1.000000', '']
out += ['', f'NUMVERTS {len(verts)}']
for i, p in enumerate(verts):
    out += [f'VERT {i}', 'OFFSET ' + fmt(*p), 'BONES 1', 'BONE 0 1.000000', '']
out += [f'NUMFACES {len(me.loop_triangles)}']
for t in me.loop_triangles:
    fv = []
    for k, li in enumerate(t.loops):
        n = (R @ (nm @ Vector(t.split_normals[k]))).normalized()
        u, v = uvl[li].uv
        fv.append((me.loops[li].vertex_index, n, u, 1.0 - v))
    out.append('TRI 0 0 0 0')
    for vi, n, u, v in (fv[0], fv[2], fv[1]):
        out += [f'VERT {vi}', 'NORMAL ' + fmt(*n), 'COLOR 1.000000 1.000000 1.000000 1.000000', 'UV 1 %.6f %.6f' % (u, v), '']
    out.append('')
out += ['NUMOBJECTS 1', 'OBJECT 0 "mesh"', '', 'NUMMATERIALS 1',
        f'MATERIAL 0 "mtl_btd_{wid}" "Lambert" "color:btd_{wid}_col.tga"',
        'COLOR 0.000000 0.000000 0.000000 1.000000', 'TRANSPARENCY 0.000000 0.000000 0.000000 1.000000',
        'AMBIENTCOLOR 0.000000 0.000000 0.000000 1.000000', 'INCANDESCENCE 0.000000 0.000000 0.000000 1.000000',
        'COEFFS 0.800000 0.000000', 'GLOW 0.000000 0', 'REFRACTIVE 6 1.000000',
        'SPECULARCOLOR -1.000000 -1.000000 -1.000000 1.000000', 'REFLECTIVECOLOR -1.000000 -1.000000 -1.000000 1.000000',
        'REFLECTIVE -1 1.000000', 'BLINN -1.000000 -1.000000', 'PHONG -1.000000', '']
os.makedirs(f'{ROOT}/custom_weapons/model_export/btd_weapons', exist_ok=True)
os.makedirs(f'{ROOT}/custom_weapons/texture_assets/btd_weapons', exist_ok=True)
open(f'{ROOT}/custom_weapons/model_export/btd_weapons/weapon_btd_{wid}.xmodel_export', 'w', newline='').write('\n'.join(out))
pngs = glob.glob(f'{folder}/*.png')
col = [p for p in pngs if p.endswith('_texture.png')][0]
nrm = [p for p in pngs if p.endswith('_normal.png')]   # some exports have no normal map: flat one
Image.open(col).convert('RGB').resize((1024, 1024), Image.LANCZOS).save(f'{ROOT}/custom_weapons/texture_assets/btd_weapons/btd_{wid}_col.tga')
(Image.open(nrm[0]).convert('RGB').resize((1024, 1024), Image.LANCZOS) if nrm else Image.new('RGB', (1024, 1024), (128, 128, 255))).save(f'{ROOT}/custom_weapons/texture_assets/btd_weapons/btd_{wid}_nml.tga')
lo = [min(p[i] for p in verts) for i in range(3)]; hi = [max(p[i] for p in verts) for i in range(3)]
print('DONE', wid, 'tris', len(me.loop_triangles), 'verts', len(verts), 'bbox', [round(x, 1) for x in lo], [round(x, 1) for x in hi], 'flash', [round(x, 1) for x in mz])
