# Converts the Meshy sentry guns (Engineer turrets) into CoD4 xmodel_export files and 1024px TGA textures.
# Run with Blender's Python (pip install bpy pillow) and PyCoD from https://github.com/func-vehicle/blender-cod:
#   python meshy_sentry_to_xmodel.py <folder with the unpacked Meshy zips, one subfolder per turret> <output folder>
# (the subfolder names are in the table below; each holds the Meshy "..._fbx" folder).
#
# Every turret is written as two models so the gun can turn while the tripod stays put:
#   <name>_base  tripod, origin on the ground under the centre of the legs
#   <name>_gun   gun, ammo box, shield and radar, origin on the swivel axis at the cut (printed as
#                BASE_HEIGHT; _abilities.gsc spawns the gun that high above the ground)
# The barrel points to +x in CoD4. The cut is either a plain height (method 'z') or, for the two bigger
# models, by island: a part goes to the gun if its centre is above CUT_Z, or if it is a plate that
# starts low but reaches above the cut (the shield in front of the gun).
import bpy, sys, os, glob
sys.path.insert(0, os.environ.get('PYCOD_PATH', 'blender-cod/io_scene_cod'))
from PyCoD import xmodel as X
from mathutils import Vector, Matrix
from PIL import Image

SRC, OUT = sys.argv[-2], sys.argv[-1]
ROT = {  # meshy forward axis -> cod +x
 '+x': Matrix(((1, 0, 0), (0, 1, 0), (0, 0, 1))),
 '-x': Matrix(((-1, 0, 0), (0, -1, 0), (0, 0, 1))),
 '-y': Matrix(((0, -1, 0), (1, 0, 0), (0, 0, 1))),
}
# name: folder, forward axis, inches per Meshy unit, swivel (x, y) and cut height, method, muzzle (x, y, z), all in Meshy units
T = {
 'btd_sentry':  ('sentry1', '-x', 50.0, (0.02, 0.0),   -0.07, 'z',       (-0.49, 0.0, 0.216)),   # Engineer 10: ~40 in tall
 'btd_sentry2': ('sentry2', '+x', 36.0, (-0.10, 0.0),   0.64, 'islands', (0.34, 0.0, 0.95)),      # Engineer 30: ~47 in tall
 'btd_sentry3': ('sentry3', '-y', 40.0, (0.0, 0.045),   0.57, 'islands', (0.0, -0.58, 0.95)),     # Engineer 70: ~60 in tall
}

def islands(me, mw):
    par = list(range(len(me.vertices)))
    def find(a):
        while par[a] != a:
            par[a] = par[par[a]]; a = par[a]
        return a
    seen = {}
    for i, v in enumerate(me.vertices):
        w = mw @ v.co
        k = (round(w.x, 4), round(w.y, 4), round(w.z, 4))
        if k in seen: par[find(i)] = find(seen[k])
        else: seen[k] = i
    for p in me.polygons:
        for a in p.vertices[1:]: par[find(a)] = find(p.vertices[0])
    return find

for NAME, (folder, axis, length, pivot, cut, method, muzzle) in T.items():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    fbx = glob.glob(f'{SRC}/{folder}/*/*.fbx')[0]
    bpy.ops.import_scene.fbx(filepath=fbx)
    ob = [o for o in bpy.data.objects if o.type == 'MESH'][0]
    me = ob.data; mw = ob.matrix_world
    R = ROT[axis]
    zmin = min((mw @ v.co).z for v in me.vertices)
    ground = Vector((pivot[0], pivot[1], zmin))
    swivel = Vector((pivot[0], pivot[1], cut))
    nm = mw.to_3x3().inverted().transposed()
    me.calc_loop_triangles()
    uvl = me.uv_layers.active.data

    # which triangles belong to the gun
    gun_tri = {}
    if method == 'z':
        for t in me.loop_triangles:
            gun_tri[t.index] = sum((mw @ me.vertices[i].co).z for i in t.vertices) / 3.0 >= cut
    else:
        find = islands(me, mw)
        zlo, zhi = {}, {}
        for p in me.polygons:
            r = find(p.vertices[0])
            for i in p.vertices:
                z = (mw @ me.vertices[i].co).z
                zlo[r] = min(zlo.get(r, 9e9), z); zhi[r] = max(zhi.get(r, -9e9), z)
        to_gun = {}
        for r in zlo:
            centre = (zlo[r] + zhi[r]) / 2.0
            to_gun[r] = centre >= cut or (zhi[r] > cut + 0.05 and zlo[r] > 0.15)
        for t in me.loop_triangles:
            gun_tri[t.index] = to_gun[find(t.vertices[0])]

    def to_cod(p, org):
        return R @ ((p - org) * length)

    def write_part(part, org, want_gun, tags):
        model = X.Model(part)
        for bn, par, off in tags:
            b = X.Bone(bn, par); b.offset = off; b.matrix = [(1, 0, 0), (0, 1, 0), (0, 0, 1)]; model.bones.append(b)
        mesh = X.Mesh('mesh')
        remap = {}
        tris = [t for t in me.loop_triangles if gun_tri[t.index] == want_gun]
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
        os.makedirs(f'{OUT}/xmodel_export', exist_ok=True)
        model.WriteFile_Raw(f'{OUT}/xmodel_export/{part}.xmodel_export', version=6)
        lo = [min(v.offset[i] for v in mesh.verts) for i in range(3)]; hi = [max(v.offset[i] for v in mesh.verts) for i in range(3)]
        print('DONE', part, 'tris', len(mesh.faces), 'verts', len(mesh.verts), 'bbox', [round(x, 1) for x in lo], [round(x, 1) for x in hi])

    flash = to_cod(Vector(muzzle), swivel)
    write_part(f'{NAME}_base', ground, False, (('tag_origin', -1, (0, 0, 0)),))
    write_part(f'{NAME}_gun', swivel, True, (('tag_origin', -1, (0, 0, 0)), ('tag_flash', 0, tuple(flash))))
    print('TURRET', NAME, 'BASE_HEIGHT', round((cut - zmin) * length, 1), 'muzzle from the gun origin', [round(x, 1) for x in flash])

    os.makedirs(f'{OUT}/textures', exist_ok=True)
    pngs = glob.glob(f'{SRC}/{folder}/*/*.png')
    col = [p for p in pngs if p.endswith('_texture.png')][0]
    nrm = [p for p in pngs if p.endswith('_normal.png')][0]
    Image.open(col).convert('RGB').resize((1024, 1024), Image.LANCZOS).save(f'{OUT}/textures/{NAME}_col.tga')
    Image.open(nrm).convert('RGB').resize((1024, 1024), Image.LANCZOS).save(f'{OUT}/textures/{NAME}_nml.tga')
