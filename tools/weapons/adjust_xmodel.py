# Fixes how a weapon sits in the hands without the Meshy source: scales the xmodel_export around its
# origin (the grip, tag_weapon) and then moves it. Vertices, tag_flash and tag_brass move together.
#   python3 tools/weapons/adjust_xmodel.py <file.xmodel_export> <scale> <dx> <dy> <dz>
# x = forward, y = left, z = up, in inches. dz > 0 puts the gun higher over the hand (hand lower on it).
# Applied once per call: re-run it on the original export, not on an already adjusted one.
import re, sys
path, scale, dx, dy, dz = sys.argv[1], *map(float, sys.argv[2:6])
s = open(path, encoding='utf-8', newline='').read()
def fix(m):
    x, y, z = (float(m.group(i)) for i in (2, 3, 4))
    return '%sOFFSET %.6f %.6f %.6f' % (m.group(1), x * scale + dx, y * scale + dy, z * scale + dz)
# bones 1 and 2 (tag_flash, tag_brass) and every vertex; bone 0 (tag_weapon) stays at the origin
s = re.sub(r'(^BONE [12]\n)OFFSET (\S+) (\S+) (\S+)', fix, s, flags=re.M)
s = re.sub(r'(^VERT \d+\n)OFFSET (\S+) (\S+) (\S+)', fix, s, flags=re.M)
open(path, 'w', encoding='utf-8', newline='').write(s)
