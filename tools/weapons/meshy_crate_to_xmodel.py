# Converts the Meshy military ammo crate (Engineer, Ammo Drop) into a CoD4 xmodel_export and 1024px TGA textures.
# Run with Blender's Python (pip install bpy pillow) and PyCoD from https://github.com/func-vehicle/blender-cod:
#   python meshy_crate_to_xmodel.py <btd_ammocrate|btd_medcrate> <unpacked Meshy folder> <output folder>
# One piece, origin on the ground in the middle of the base, Meshy z is up. Scaled so the longest side
# is 30 inches (24 for the medpack crate), reduced to about 3000 triangles. A missing normal map becomes flat.
import bpy, sys, os, glob
sys.path.insert(0, os.environ.get('PYCOD_PATH', 'blender-cod/io_scene_cod'))
from PyCoD import xmodel as X
from mathutils import Vector
from PIL import Image

NAME, SRC, OUT = sys.argv[-3], sys.argv[-2], sys.argv[-1]
LONGEST, MAXTRIS = {'btd_ammocrate': 30.0, 'btd_medcrate': 24.0}[NAME], 3000

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.fbx(filepath=glob.glob(f'{SRC}/*.fbx')[0])
ob = [o for o in bpy.data.objects if o.type == 'MESH'][0]
bpy.context.view_layer.objects.active = ob
tris = len(ob.data.polygons)
if tris > MAXTRIS:
    mod = ob.modifiers.new('dec', 'DECIMATE'); mod.ratio = MAXTRIS / tris
    bpy.ops.object.modifier_apply(modifier='dec')
me = ob.data; mw = ob.matrix_world
ws = [mw @ v.co for v in me.vertices]
size = [max(w[i] for w in ws) - min(w[i] for w in ws) for i in range(3)]
scale = LONGEST / max(size[0], size[1])
origin = Vector(((min(w.x for w in ws) + max(w.x for w in ws)) / 2, (min(w.y for w in ws) + max(w.y for w in ws)) / 2, min(w.z for w in ws)))
nm = mw.to_3x3().inverted().transposed()
me.calc_loop_triangles()
uvl = me.uv_layers.active.data

model = X.Model(NAME)
b = X.Bone('tag_origin', -1); b.offset = (0, 0, 0); b.matrix = [(1, 0, 0), (0, 1, 0), (0, 0, 1)]; model.bones.append(b)
mesh = X.Mesh('mesh')
for w in ws:
    mesh.verts.append(X.Vertex(tuple((w - origin) * scale), [(0, 1.0)]))
for t in me.loop_triangles:
    f = X.Face(0, 0)
    fv = []
    for k, li in enumerate(t.loops):
        n = (nm @ Vector(t.split_normals[k])).normalized()
        if n.length < 0.5:
            n = (nm @ t.normal).normalized()   # zero normals crash the converter
        u, vv = uvl[li].uv
        fv.append(X.FaceVertex(me.loops[li].vertex_index, tuple(n), (1, 1, 1, 1), (u, 1.0 - vv)))
    f.indices = [fv[0], fv[2], fv[1]]
    mesh.faces.append(f)
model.meshes.append(mesh)
model.materials.append(X.Material(f'mtl_{NAME}', 'Lambert', {'color': f'{NAME}_col.tga'}))
os.makedirs(f'{OUT}/xmodel_export', exist_ok=True); os.makedirs(f'{OUT}/textures', exist_ok=True)
model.WriteFile_Raw(f'{OUT}/xmodel_export/{NAME}.xmodel_export', version=6)
pngs = glob.glob(f'{SRC}/*.png')
col = [p for p in pngs if p.endswith('_texture.png')][0]
nrm = [p for p in pngs if p.endswith('_normal.png')]
Image.open(col).convert('RGB').resize((1024, 1024), Image.LANCZOS).save(f'{OUT}/textures/{NAME}_col.tga')
(Image.open(nrm[0]).convert('RGB').resize((1024, 1024), Image.LANCZOS) if nrm else Image.new('RGB', (1024, 1024), (128, 128, 255))).save(f'{OUT}/textures/{NAME}_nml.tga')
lo = [min(v.offset[i] for v in mesh.verts) for i in range(3)]; hi = [max(v.offset[i] for v in mesh.verts) for i in range(3)]
print('DONE', NAME, 'tris', len(mesh.faces), 'bbox', [round(x, 1) for x in lo], [round(x, 1) for x in hi])
