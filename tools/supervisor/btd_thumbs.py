"""
Before The Dawn - map preview images for the in-game map browser (TEST with 2 images).

The game client can't show a picture from the internet. A menu can only show a material that is
in mod.ff, but the picture behind it (images/<name>.iwi) is read from the .iwd files, and an iwd
that sorts later overrides an earlier one. So mod.ff carries fixed materials btd_mapthumb_00 and
btd_mapthumb_01 (2D, placeholder picture in the mod's own iwd), and this module writes their
pictures into mods/btd_revamped/zz_btd_thumbs.iwd. Players download that iwd when they connect, and the
safe zone loads it at its next map start.

Pictures come from GameBanana's preview images. Decoding JPG/PNG/WebP needs Pillow
(pip install pillow); without it a test pattern is written instead, which is enough to check
that the mechanism works in game.

.iwi version 6 (CoD4), format ARGB32 (0x01) with a full mip chain, 128x64 by default.
"""

import io
import os
import struct
import zipfile

IWI_ARGB32 = 0x01
SLOTS = ["btd_mapthumb_00", "btd_mapthumb_01"]
WIDTH, HEIGHT = 128, 64


def write_iwi(width, height, rgba):
    """rgba: bytes, width*height*4, rows top to bottom. Returns the .iwi file as bytes."""
    mips = [(width, height, rgba)]
    w, h, data = width, height, rgba
    while w > 1 or h > 1:
        nw, nh = max(1, w // 2), max(1, h // 2)
        data = downscale(w, h, data, nw, nh)
        w, h = nw, nh
        mips.append((w, h, data))

    # Mip data is stored smallest first after the 28 byte header. offsets[0] is the file size,
    # offsets[k] (k = 1..3) is where mip k-1 starts; the rest of the small mips sit before that.
    header_size = 28
    blobs = [to_bgra(m[2]) for m in mips]
    starts = {}
    pos = header_size
    for i in range(len(blobs) - 1, -1, -1):
        starts[i] = pos
        pos += len(blobs[i])
    file_size = pos
    offsets = [file_size]
    for k in (1, 2, 3):
        offsets.append(starts[k - 1] if (k - 1) < len(blobs) else header_size)
    header = b"IWi" + bytes([6, IWI_ARGB32, 0]) + struct.pack("<HHH", width, height, 1) + struct.pack("<4I", *offsets)
    return header + b"".join(blobs[i] for i in range(len(blobs) - 1, -1, -1))


def to_bgra(rgba):
    out = bytearray(len(rgba))
    out[0::4] = rgba[2::4]
    out[1::4] = rgba[1::4]
    out[2::4] = rgba[0::4]
    out[3::4] = rgba[3::4]
    return bytes(out)


def downscale(w, h, data, nw, nh):
    out = bytearray(nw * nh * 4)
    sx, sy = w // nw, h // nh
    for y in range(nh):
        for x in range(nw):
            acc = [0, 0, 0, 0]
            for dy in range(sy):
                row = ((y * sy + dy) * w + x * sx) * 4
                for dx in range(sx):
                    p = row + dx * 4
                    for c in range(4):
                        acc[c] += data[p + c]
            n = sx * sy
            o = (y * nw + x) * 4
            for c in range(4):
                out[o + c] = acc[c] // n
    return bytes(out)


def test_pattern(index, width=WIDTH, height=HEIGHT):
    """Stripes in a different colour per slot, so a working slot is easy to recognize."""
    colours = [(200, 60, 40), (40, 140, 220), (60, 180, 80), (220, 180, 40)]
    r, g, b = colours[index % len(colours)]
    out = bytearray()
    for y in range(height):
        for x in range(width):
            if ((x + y) // 8) % 2:
                out += bytes((r, g, b, 255))
            else:
                out += bytes((r // 3, g // 3, b // 3, 255))
    return bytes(out)


def picture_to_rgba(data, width=WIDTH, height=HEIGHT):
    """Decodes and crops/resizes a downloaded picture. Returns None without Pillow."""
    try:
        from PIL import Image
    except ImportError:
        return None
    img = Image.open(io.BytesIO(data))
    img.load()
    if img.width * img.height > 40000000:
        raise ValueError("picture too large")
    img = img.convert("RGBA")
    # Crop to 2:1 around the centre, then resize.
    target = width / height
    if img.width / img.height > target:
        nw = int(img.height * target)
        left = (img.width - nw) // 2
        img = img.crop((left, 0, left + nw, img.height))
    else:
        nh = int(img.width / target)
        top = (img.height - nh) // 2
        img = img.crop((0, top, img.width, top + nh))
    img = img.resize((width, height), Image.LANCZOS)
    return img.tobytes()


def build_iwd(path, pictures):
    """pictures: {slot name: rgba bytes}. Writes the iwd atomically."""
    tmp = path + ".tmp"
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
        for slot, rgba in sorted(pictures.items()):
            z.writestr("images/%s.iwi" % slot, write_iwi(WIDTH, HEIGHT, rgba))
    os.replace(tmp, path)


def preview_url(record):
    """First preview image URL of a GameBanana Mod/Index record, or ""."""
    media = (record or {}).get("_aPreviewMedia") or {}
    images = media.get("_aImages") or []
    if not images:
        return ""
    img = images[0]
    base = str(img.get("_sBaseUrl", ""))
    name = str(img.get("_sFile220") or img.get("_sFile") or "")
    if not base or not name:
        return ""
    return base.rstrip("/") + "/" + name
