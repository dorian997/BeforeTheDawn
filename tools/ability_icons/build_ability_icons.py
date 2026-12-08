"""
Before The Dawn - builds the class ability HUD icons from tools/ability_icons/sheet.png.

The sheet is a 7x7 grid (46 icons used, white on transparent). Every icon is cut out, trimmed to
its drawn pixels, centred on a square and scaled to 64x64. Per icon this writes
  sourcecode/images/btd_ab_<id>.iwi       (CoD4 .iwi v6, ARGB32, mip chain)
  sourcecode/materials/btd_ab_<id>        (HUD material, copy of the hud_at4_dpad one)
and prints/updates the "material,btd_ab_<id>" lines in mod.csv.

Run from the repo root:   python3 tools/ability_icons/build_ability_icons.py
Needs Pillow. The grid order below must match the sheet; it is also the ability id list used by
btd_lobby\\_abilities.gsc (shader name = "btd_ab_" + ability id).
"""
import os
import struct
import sys

from PIL import Image, ImageChops, ImageFilter

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools", "supervisor"))
from btd_thumbs import write_iwi  # noqa: E402

IDS = """rally fragbarrage suppress adrenaline medkit ward1 ward2
ward3 revivepulse antidote overheal sprint smokebomb dash
surge vanish shadowstrike poison deathmark mark ghillie
pierce spotter turret1 turret2 turret3 ammodrop barricade
tesla emp airstrike mine carpet slam taunt
groundslam fortress reflect overdrive belt supzone minigun
lightning chain stungren storm""".split()
GRID = 7
SIZE = 64
PAD = 0.08  # empty border inside the 64x64, as a fraction of the size


def clean_alpha(img):
    """The sheet's background is not fully transparent: cut the faint haze."""
    r, g, b, a = img.split()
    a = a.point(lambda v: 0 if v < 50 else min(255, int((v - 50) * 255 / 150)))
    return Image.merge("RGBA", (r, g, b, a))


def keep_own(img, margin):
    """The window is the cell plus `margin` px on every side (icons overhang their cell a little).
    Pieces of the neighbours' icons also fall inside it: keep only the connected pieces whose
    centre lies inside the nominal cell. Returns the alpha of what is kept as an L image."""
    w, h = img.size
    a = img.getchannel("A").load()
    seen = [[False] * w for _ in range(h)]
    keep = Image.new("L", (w, h), 0)
    kp = keep.load()
    for y0 in range(h):
        for x0 in range(w):
            if seen[y0][x0] or a[x0, y0] <= 40:
                continue
            comp = []
            stack = [(x0, y0)]
            seen[y0][x0] = True
            while stack:
                x, y = stack.pop()
                comp.append((x, y))
                for dx in (-1, 0, 1):
                    for dy in (-1, 0, 1):
                        nx, ny = x + dx, y + dy
                        if 0 <= nx < w and 0 <= ny < h and not seen[ny][nx] and a[nx, ny] > 40:
                            seen[ny][nx] = True
                            stack.append((nx, ny))
            cx = sum(p[0] for p in comp) / len(comp)
            cy = sum(p[1] for p in comp) / len(comp)
            if margin <= cx < w - margin and margin <= cy < h - margin:
                for x, y in comp:
                    kp[x, y] = 255
    return keep


def cut(sheet, index):
    cell = sheet.width / GRID
    m = 14
    col, row = index % GRID, index // GRID
    box = (round(col * cell) - m, round(row * cell) - m, round((col + 1) * cell) + m, round((row + 1) * cell) + m)
    img = clean_alpha(sheet.crop(box))
    keep = keep_own(img, m)
    # grow the kept pieces a little so soft edges stay, then mask the alpha
    mask = keep.filter(ImageFilter.MaxFilter(5))
    img.putalpha(ImageChops.multiply(img.getchannel("A"), mask))
    bbox = img.getchannel("A").point(lambda v: 255 if v > 40 else 0).getbbox()
    img = img.crop(bbox)
    side = max(img.size)
    inner = int(SIZE * (1 - 2 * PAD))
    scale = inner / side
    img = img.resize((max(1, round(img.width * scale)), max(1, round(img.height * scale))), Image.LANCZOS)
    out = Image.new("RGBA", (SIZE, SIZE), (255, 255, 255, 0))
    out.alpha_composite(img, ((SIZE - img.width) // 2, (SIZE - img.height) // 2))
    # Solid white colour everywhere, only alpha carries the shape (the HUD tints it).
    out = Image.merge("RGBA", (*(Image.new("L", out.size, 255),) * 3, out.getchannel("A")))
    return out


def material(name):
    """hud_at4_dpad is a 64x64 HUD material; only its two names and the string offsets change."""
    tpl = open(os.path.join(ROOT, "sourcecode", "materials", "hud_at4_dpad"), "rb").read()
    head = bytearray(tpl[:79])
    base = 79
    img_ptr = base + len(name) + 1
    color_ptr = img_ptr + len(name) + 1
    # The header holds pointers (file offsets) to the image name (twice, at byte 4 and 72) and to
    # "colorMap" (byte 64). In hud_at4_dpad they are 0x61 and 0x6e; rewrite them for the new names.
    old_img, old_col = 0x61, 0x6E
    for off in range(0, 79 - 3):
        v = struct.unpack_from("<I", head, off)[0]
        if v == old_img:
            struct.pack_into("<I", head, off, img_ptr)
        elif v == old_col:
            struct.pack_into("<I", head, off, color_ptr)
    return bytes(head) + name.encode() + b"\0" + name.encode() + b"\0colorMap\0"


def main():
    sheet = Image.open(os.path.join(ROOT, "tools", "ability_icons", "sheet.png")).convert("RGBA")
    assert sheet.width == sheet.height
    img_dir = os.path.join(ROOT, "sourcecode", "images")
    mat_dir = os.path.join(ROOT, "sourcecode", "materials")
    csv_path = os.path.join(ROOT, "mod.csv")
    csv = open(csv_path).read()
    add = []
    for i, ident in enumerate(IDS):
        name = "btd_ab_" + ident
        icon = cut(sheet, i)
        open(os.path.join(img_dir, name + ".iwi"), "wb").write(write_iwi(SIZE, SIZE, icon.tobytes()))
        open(os.path.join(mat_dir, name), "wb").write(material(name))
        line = "material," + name
        if line not in csv.splitlines():
            add.append(line)
    if add:
        lines = csv.rstrip("\n").split("\n")
        last = max(i for i, l in enumerate(lines) if l.startswith("material,"))
        lines[last + 1:last + 1] = add
        open(csv_path, "w").write("\n".join(lines) + "\n")
    print("icons:", len(IDS), "new mod.csv lines:", len(add))


if __name__ == "__main__":
    main()
