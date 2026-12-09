"""
Before The Dawn - builds the HUD icons of the universal abilities (btd_lobby\\_universal.gsc).

White shapes on transparent, drawn at 4x and scaled to 64x64 like the class icons. Per icon this
writes sourcecode/images/btd_ab_<id>.iwi and sourcecode/materials/btd_ab_<id>, and adds the
"material,btd_ab_<id>" lines to mod.csv. Run from the repo root (needs Pillow):
    python3 tools/ability_icons/build_universal_icons.py
"""
import math
import os
import sys

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools", "supervisor"))
from btd_thumbs import write_iwi  # noqa: E402
from build_ability_icons import material  # noqa: E402

IDS = ["ua_dash", "ua_adren", "ua_wind", "ua_pulse", "ua_fortify"]
S = 256  # drawing size, scaled down to 64
W = (255, 255, 255, 255)


def dash(d):
    for k in range(3):  # three chevrons >>>
        x = 40 + k * 62
        d.line([(x, 56), (x + 50, 128), (x, 200)], fill=W, width=26, joint="curve")


def adren(d):  # lightning bolt
    d.polygon([(150, 14), (58, 142), (116, 142), (92, 242), (200, 100), (140, 100)], fill=W)


def wind(d):  # heart with a cross cut out, the "second wind"
    pts = []
    for i in range(0, 360, 4):
        t = math.radians(i)
        x = 16 * math.sin(t) ** 3
        y = 13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)
        pts.append((128 + x * 7.2, 112 - y * 7.2))
    d.polygon(pts, fill=W)
    d.rectangle([116, 76, 140, 148], fill=(0, 0, 0, 0))
    d.rectangle([92, 100, 164, 124], fill=(0, 0, 0, 0))


def pulse(d):  # centre dot and three rings
    d.ellipse([112, 112, 144, 144], fill=W)
    for r in (46, 80, 114):
        d.ellipse([128 - r, 128 - r, 128 + r, 128 + r], outline=W, width=14)


def fortify(d):  # shield
    d.polygon([(128, 14), (222, 48), (214, 140), (128, 242), (42, 140), (34, 48)], fill=W)
    d.polygon([(128, 52), (186, 74), (180, 134), (128, 196), (76, 134), (70, 74)], fill=(0, 0, 0, 0))


DRAW = {"ua_dash": dash, "ua_adren": adren, "ua_wind": wind, "ua_pulse": pulse, "ua_fortify": fortify}


def main():
    img_dir = os.path.join(ROOT, "sourcecode", "images")
    mat_dir = os.path.join(ROOT, "sourcecode", "materials")
    csv_path = os.path.join(ROOT, "mod.csv")
    csv = open(csv_path).read()
    add = []
    for ident in IDS:
        name = "btd_ab_" + ident
        img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        DRAW[ident](ImageDraw.Draw(img))
        img = img.resize((64, 64), Image.LANCZOS)
        open(os.path.join(img_dir, name + ".iwi"), "wb").write(write_iwi(64, 64, img.tobytes()))
        open(os.path.join(mat_dir, name), "wb").write(material(name))
        img.save("/tmp/%s.png" % name)
        line = "material," + name
        if line not in csv.splitlines():
            add.append(line)
    if add:
        lines = csv.rstrip("\n").split("\n")
        last = max(i for i, l in enumerate(lines) if l.startswith("material,btd_ab_"))
        lines[last + 1:last + 1] = add
        open(csv_path, "w").write("\n".join(lines) + "\n")
    print("icons:", len(IDS), "new mod.csv lines:", len(add))


if __name__ == "__main__":
    main()
