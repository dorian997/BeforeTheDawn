# Converts the Meshy FBX exports into CoD4 xmodel_export files and 1024px TGA textures.
# Run with Blender's Python (pip install bpy pillow) and PyCoD from https://github.com/func-vehicle/blender-cod:
#   python meshy_to_xmodel.py <meshy folder with one subfolder per weapon> <output folder>
# The table W says which way the muzzle points, the length in inches and where the grip (origin) and muzzle
# are, read off a side render in Meshy units. Move the grip value to shift how the gun sits in the hands.
import bpy, sys, os, glob
sys.path.insert(0, os.environ.get('PYCOD_PATH', 'blender-cod/io_scene_cod'))
from PyCoD import xmodel as X
from mathutils import Vector, Matrix
from PIL import Image

MESHY, OUT = sys.argv[-2], sys.argv[-1]
# name: (src folder, muzzle dir, length in inches, grip (h,v) and muzzle (h,v) in meshy units read from the side render)
W = {
 'tommygun':     ('tommy_gun',               '-x', 33.0, (0.0825, 0.000), (-0.495, 0.099)),
 'plasmarifle':  ('plasma_rifle_weapon',     '-y', 40.0, (0.1925,-0.034), (-0.495, 0.055)),
 'nukelauncher': ('nuke_launcher_weapon',    '-y', 44.0, (0.1375,-0.117), (-0.495, 0.0275)),
 'laserrifle':   ('laser_rifle_steampunk',   '+y', 40.0, (-0.199,-0.048), ( 0.495, 0.076)),
 'flamethrower': ('flame_thrower_steampunk', '-y', 42.0, (0.260, 0.000), (-0.490, 0.055)),
}
ROT = {  # meshy -> cod (x forward, y left, z up)
 '-x': Matrix(((-1,0,0),(0,-1,0),(0,0,1))),
 '-y': Matrix(((0,-1,0),(1,0,0),(0,0,1))),
 '+y': Matrix(((0,1,0),(-1,0,0),(0,0,1))),
}
for name,(src,axis,length,grip,muzzle) in W.items():
    for o in list(bpy.data.objects): bpy.data.objects.remove(o)
    for m in list(bpy.data.meshes): bpy.data.meshes.remove(m)
    fbx = glob.glob(f'{MESHY}/{src}/*/*.fbx')[0]
    bpy.ops.import_scene.fbx(filepath=fbx)
    ob = [o for o in bpy.data.objects if o.type=='MESH'][0]
    R = ROT[axis]
    def side(hv):  # side-render coords -> meshy world point
        h,v = hv
        return Vector((h,0,v)) if axis=='-x' else Vector((0,h,v))
    s = length  # meshy long axis is 1.0
    g = R @ (side(grip)*s)
    mz = R @ (side(muzzle)*s) - g
    me = ob.data
    mw = ob.matrix_world
    nm = mw.to_3x3().inverted().transposed()
    me.calc_loop_triangles()
    uvl = me.uv_layers.active.data
    model = X.Model(f'weapon_btd_{name}')
    for bn,par,off in (('tag_weapon',-1,(0,0,0)),('tag_flash',0,tuple(mz)),('tag_brass',0,(mz.x*0.25, 0.0, 1.5))):
        b = X.Bone(bn,par); b.offset = off; b.matrix=[(1,0,0),(0,1,0),(0,0,1)]; model.bones.append(b)
    mesh = X.Mesh('mesh')
    for v in me.vertices:
        p = R @ ((mw @ v.co)*s) - g
        mesh.verts.append(X.Vertex(tuple(p), [(0,1.0)]))
    for t in me.loop_triangles:
        f = X.Face(0,0)
        fv=[]
        for li in t.loops:
            loop = me.loops[li]
            n = (R @ (nm @ Vector(t.split_normals[list(t.loops).index(li)]))).normalized()
            u,vv = uvl[li].uv
            fv.append(X.FaceVertex(loop.vertex_index, tuple(n), (1,1,1,1), (u, 1.0-vv)))
        f.indices = [fv[0], fv[2], fv[1]]
        mesh.faces.append(f)
    model.meshes.append(mesh)
    mat = X.Material(f'mtl_btd_{name}', 'Lambert', {'color': f'btd_{name}_col.tga'})
    model.materials.append(mat)
    os.makedirs(f'{OUT}/xmodel_export', exist_ok=True); os.makedirs(f'{OUT}/textures', exist_ok=True)
    model.WriteFile_Raw(f'{OUT}/xmodel_export/weapon_btd_{name}.xmodel_export', version=6)
    pngs = glob.glob(f'{MESHY}/{src}/*/*.png')
    col = [p for p in pngs if p.endswith('_texture.png')][0]
    nrm = [p for p in pngs if p.endswith('_normal.png')][0]
    Image.open(col).convert('RGB').resize((1024,1024), Image.LANCZOS).save(f'{OUT}/textures/btd_{name}_col.tga')
    Image.open(nrm).convert('RGB').resize((1024,1024), Image.LANCZOS).save(f'{OUT}/textures/btd_{name}_nml.tga')
    lo = Vector((min(v.offset[i] for v in mesh.verts) for i in range(3))); hi = Vector((max(v.offset[i] for v in mesh.verts) for i in range(3)))
    print('DONE', name, 'tris', len(mesh.faces), 'verts', len(mesh.verts), 'bbox', tuple(round(x,1) for x in lo), tuple(round(x,1) for x in hi), 'flash', tuple(round(x,1) for x in mz))
