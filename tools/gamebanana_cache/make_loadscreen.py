#!/usr/bin/env python3
"""Turn a cached GameBanana preview into a CoD4 loadscreen TGA (1024x1024, 24-bit, uncompressed,
same format as loadscreen_mp_btd_safezone.tga). Produces files only; installs nothing.

  make_loadscreen.py CACHE_DIR GB_ID MAPNAME OUT_DIR [--hires]

CACHE_DIR  directory with maps.json and previews/ (from cache_maps.py)
GB_ID      GameBanana id of the map (or a name substring)
MAPNAME    CoD4 map name, e.g. mp_dust2_classic  -> OUT_DIR/loadscreen_<mapname>.tga
--hires    fetch just the screenshot (image only, never the map) for a sharper result;
           by default the small cached thumbnail is used (it gets soft when scaled up).
Needs Pillow. Put the .tga into the map's .iwd (about 1 MB zipped, 3 MB raw)."""
import io, json, pathlib, sys, urllib.request
from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageEnhance

S = 1024

def find(maps, key):
    if key.isdigit():
        for m in maps:
            if m["id"] == int(key): return m
    hits = [m for m in maps if key.lower() in m["name"].lower()]
    if len(hits) != 1: sys.exit(f"{key!r}: {len(hits)} matches, use the id")
    return hits[0]

def load_image(cache, m, hires):
    if hires and m.get("preview_url"):
        url = m["preview_url"]; base, _, f = url.rpartition("/")
        f = f.split("_", 1)[1] if f[:3].isdigit() and "-90_" in f else f
        req = urllib.request.Request(f"{base}/{f}", headers={"User-Agent": "BeforeTheDawn-map-cache/1.0 (image only)"})
        return Image.open(io.BytesIO(urllib.request.urlopen(req, timeout=30).read())).convert("RGB")
    if not m.get("preview_file"): sys.exit("map has no cached preview")
    return Image.open(cache / m["preview_file"]).convert("RGB")

def font(size):
    for p in ("DejaVuSans-Bold.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"):
        try: return ImageFont.truetype(p, size)
        except OSError: pass
    return ImageFont.load_default()

def build(img, title, author):
    bg = img.resize((S, S), Image.BICUBIC).filter(ImageFilter.GaussianBlur(28))
    bg = ImageEnhance.Brightness(bg).enhance(0.35)
    w = 960; h = round(img.height * w / img.width)
    if h > 600: h = 600; w = round(img.width * h / img.height)
    fg = img.resize((w, h), Image.LANCZOS)
    x, y = (S - w) // 2, (S - h) // 2 - 40
    d = ImageDraw.Draw(bg)
    d.rectangle([x - 4, y - 4, x + w + 3, y + h + 3], outline=(200, 200, 200), width=2)
    bg.paste(fg, (x, y))
    d.text((S // 2, y + h + 50), title, font=font(44), fill=(235, 235, 235), anchor="mm")
    if author: d.text((S // 2, y + h + 100), f"by {author}", font=font(26), fill=(170, 170, 170), anchor="mm")
    return bg

def write_tga(img, path):
    px = img.convert("RGB").transpose(Image.FLIP_TOP_BOTTOM).tobytes("raw", "BGR")  # bottom-left origin
    hdr = bytes([0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0]) + S.to_bytes(2, "little") * 2 + bytes([24, 0])
    path.write_bytes(hdr + px)

def main(a):
    hires = "--hires" in a; a = [x for x in a if x != "--hires"]
    if len(a) != 4: sys.exit(__doc__)
    cache, key, mapname, out = pathlib.Path(a[0]), a[1], a[2].lower(), pathlib.Path(a[3])
    m = find(json.loads((cache / "maps.json").read_text()), key)
    out.mkdir(parents=True, exist_ok=True)
    p = out / f"loadscreen_{mapname}.tga"
    write_tga(build(load_image(cache, m, hires), m["name"], m.get("author")), p)
    print(p, p.stat().st_size, "bytes  <-", m["name"], m["url"])

if __name__ == "__main__": main(sys.argv[1:])
