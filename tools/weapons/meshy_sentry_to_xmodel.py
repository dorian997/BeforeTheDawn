# Converts the Meshy sentry gun (Engineer turret) into a CoD4 xmodel_export and 1024px TGA textures.
# Run with Blender's Python (pip install bpy pillow) and PyCoD from https://github.com/func-vehicle/blender-cod:
#   python meshy_sentry_to_xmodel.py <folder with the unpacked Meshy zip> <output folder>
# The Meshy model's barrel points to -x, z is up, it is 1.0 long. In CoD4 the barrel points to +x.
# The mesh is cut in two at the top of the tripod's swivel hub (CUT_Z), so the gun can turn while the
# tripod stays put:
#   btd_sentry_base  tripod and hub, origin on the ground under the centre column
#   btd_sentry_gun   gun, ammo box and yoke, origin on the swivel axis at the cut (BASE_HEIGHT above
#                    the ground, printed at the end; _abilities.gsc spawns the gun there)
import bpy, sys, os, glob
sys.path.insert(0, os.environ.get('PYCOD_PATH', 'blender-cod/io_scene_cod'))
from PyCoD import xmodel as X
from mathutils import Vector, Matrix
from PIL import Image

SRC, OUT = sys.argv[-2], sys.argv[-1]
NAME = 'btd_sentry'
CUT_Z = -0.07                      # Meshy z of the swivel (the model goes from -0.4 to 0.4)
LENGTH = 50.0                      # inches for the 1.0 Meshy length (about 40 in tall)
PIVOT = (0.02, 0.0)                # tripod centre column, Meshy x/y
MUZZLE = (-0.49, 0.0, 0.216)       # Meshy x/y/z, read off a side render
R = Matrix(((-1, 0, 0), (0, -1, 0), (0, 0, 1)))   # meshy -x forward -> cod +x forward

bpy.ops.wm.read_factory_settings(use_empty=True)
fbx = glob.glob(f'{SRC}/*/*.fbx')[0]
bpy.ops.import_scene.fbx(filepath=fbx)
ob = [o for o in bpy.data.objects if o.type == 'MESH'][0]
me = ob.data
mw = ob.matrix_world
zmin = min((mw @ v.co).z for v in me.vertices)
origin = Vector((PIVOT[0], PIVOT[1], zmin))

def to_cod(p, org):
    return R @ ((p - org) * LENGTH)

nm = mw.to_3x3().inverted().transposed()
me.calc_loop_triangles()
uvl = me.uv_layers.active.data
os.makedirs(f'{OUT}/xmodel_export', exist_ok=True); os.makedirs(f'{OUT}/textures', exist_ok=True)

def write_part(part, org, keep, tags):
    model = X.Model(part)
    for bn, par, off in tags:
        b = X.Bone(bn, par); b.offset = off; b.matrix = [(1, 0, 0), (0, 1, 0), (0, 0, 1)]; model.bones.append(b)
    mesh = X.Mesh('mesh')
    remap = {}
    tris = [t for t in me.loop_triangles if keep(sum(((mw @ me.vertices[i].co).z for i in t.vertices)) / 3.0)]
    for t in tris:
        for i in t.vertices:
            if i not in remap:
                remap[i] = len(mesh.verts)
                mesh.verts.append(X.Vertex(tuple(to_cod(mw @ me.vertices[i].co, org)), [(0, 1.0)]))
    for t in tris:
        f = X.Face(0, 0)
        fv = []
        for k, li in enumerate(t.loops):
            n = (R @ (nm @ Vector(t.split_normals[k]))).normalized()
            if n.length < 0.5:
                n = (R @ (nm @ t.normal)).normalized()   # zero normals crash the converter
            u, vv = uvl[li].uv
            fv.append(X.FaceVertex(remap[me.loops[li].vertex_index], tuple(n), (1, 1, 1, 1), (u, 1.0 - vv)))
        f.indices = [fv[0], fv[2], fv[1]]
        mesh.faces.append(f)
    model.meshes.append(mesh)
    model.materials.append(X.Material(f'mtl_{NAME}', 'Lambert', {'color': f'{NAME}_col.tga'}))
    model.WriteFile_Raw(f'{OUT}/xmodel_export/{part}.xmodel_export', version=6)
    lo = [min(v.offset[i] for v in mesh.verts) for i in range(3)]; hi = [max(v.offset[i] for v in mesh.verts) for i in range(3)]
    print('DONE', part, 'tris', len(mesh.faces), 'verts', len(mesh.verts), 'bbox', [round(x, 1) for x in lo], [round(x, 1) for x in hi])

swivel = Vector((PIVOT[0], PIVOT[1], CUT_Z))
flash = to_cod(Vector(MUZZLE), swivel)
write_part(f'{NAME}_base', origin, lambda z: z < CUT_Z, (('tag_origin', -1, (0, 0, 0)),))
write_part(f'{NAME}_gun', swivel, lambda z: z >= CUT_Z, (('tag_origin', -1, (0, 0, 0)), ('tag_flash', 0, tuple(flash))))
print('BASE_HEIGHT', round((CUT_Z - zmin) * LENGTH, 1), 'flash from the gun origin', [round(x, 1) for x in flash])

pngs = glob.glob(f'{SRC}/*/*.png')
col = [p for p in pngs if p.endswith('_texture.png')][0]
nrm = [p for p in pngs if p.endswith('_normal.png')][0]
Image.open(col).convert('RGB').resize((1024, 1024), Image.LANCZOS).save(f'{OUT}/textures/{NAME}_col.tga')
Image.open(nrm).convert('RGB').resize((1024, 1024), Image.LANCZOS).save(f'{OUT}/textures/{NAME}_nml.tga')
