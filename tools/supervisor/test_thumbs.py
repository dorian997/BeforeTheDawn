"""Tests for btd_thumbs.py and the picture step of btd_maps.py. Run: python3 test_thumbs.py"""
import io
import json
import os
import struct
import tempfile
import zipfile

import btd_maps as M
import btd_thumbs as T

# .iwi layout: header, mips smallest first, offsets as in the game's own files
data = T.write_iwi(128, 64, T.test_pattern(0))
assert data[:4] == b"IWi\x06" and data[4] == 0x01
w, h, d = struct.unpack("<HHH", data[6:12])
offs = struct.unpack("<4I", data[12:28])
assert (w, h, d) == (128, 64, 1)
assert offs[0] == len(data)
assert offs[0] - offs[1] == 128 * 64 * 4      # mip 0 is last
assert offs[1] - offs[2] == 64 * 32 * 4
assert offs[2] - offs[3] == 32 * 16 * 4
total = sum(max(1, 128 >> i) * max(1, 64 >> i) * 4 for i in range(8))
assert len(data) == 28 + total, (len(data), total)
# BGRA order: first pixel of pattern 0 is the dark stripe (66, 20, 13)
assert data[offs[1]:offs[1] + 4] == bytes((13, 20, 66, 255)), data[offs[1]:offs[1] + 4]
print("iwi OK")

# the same layout as an existing CoD4 file (64x64 DXT5 in the mod): offsets[0] = size, [1] = mip 0 start
real = open(os.path.join(os.path.dirname(__file__), "..", "..", "sourcecode", "images", "waypoint_trader.iwi"), "rb").read()
ro = struct.unpack("<4I", real[12:28])
assert ro[0] == len(real) and ro[0] - ro[1] == 64 * 64
print("layout matches game file OK")

assert T.preview_url({"_aPreviewMedia": {"_aImages": [{"_sBaseUrl": "https://images.gamebanana.com/img/ss/mods", "_sFile": "a.jpg", "_sFile220": "220-90_a.jpg"}]}}) \
    == "https://images.gamebanana.com/img/ss/mods/220-90_a.jpg"
assert T.preview_url({}) == ""


class Resp(io.BytesIO):
    def __init__(self, data, url):
        super().__init__(data)
        self.url = url

    def geturl(self):
        return self.url

    def __enter__(self):
        return self

    def __exit__(self, *a):
        self.close()


def http_open(url, timeout=30):
    if "/Mod/Index" in url:
        recs = []
        for i, k in enumerate(["5", "6", "7"]):
            r = {"_idRow": int(k), "_sName": "Map " + k, "_aSubmitter": {"_sName": "a"}}
            if k != "5":   # first map has no preview, so slots go to 6 and 7
                r["_aPreviewMedia"] = {"_aImages": [{"_sBaseUrl": "https://images.gamebanana.com/img/ss/mods", "_sFile": k + ".jpg"}]}
            recs.append(r)
        return Resp(json.dumps({"_aRecords": recs, "_aMetadata": {"_bIsComplete": True}}).encode(), url)
    if "images.gamebanana.com" in url:
        return Resp(PICTURE, url)
    raise AssertionError(url)


try:
    from PIL import Image
    buf = io.BytesIO()
    Image.new("RGB", (640, 480), (10, 200, 30)).save(buf, "PNG")
    PICTURE = buf.getvalue()
    has_pil = True
except ImportError:
    PICTURE = b"not decodable without Pillow"
    has_pil = False


def run(no_pil):
    data_dir, server = tempfile.mkdtemp(), tempfile.mkdtemp()
    orig = T.picture_to_rgba
    if no_pil:
        T.picture_to_rgba = lambda data, *a: None
    try:
        mm = M.MapManager({"clamav": "off"}, data_dir, server, http_open=http_open, threaded=False)
        mm.tick()
    finally:
        T.picture_to_rgba = orig
    iwd = os.path.join(server, "mods", "btd_revamped", "zz_btd_thumbs.iwd")
    thumbs = open(os.path.join(data_dir, "maps", "thumbs.txt")).read()
    assert "gb6=btd_mapthumb_00" in thumbs and "gb7=btd_mapthumb_01" in thumbs and "gb5" not in thumbs, thumbs
    z = zipfile.ZipFile(iwd)
    assert sorted(z.namelist()) == ["images/btd_mapthumb_00.iwi", "images/btd_mapthumb_01.iwi"]
    iwi = z.read("images/btd_mapthumb_00.iwi")
    offs = struct.unpack("<4I", iwi[12:28])
    return iwi[offs[1]:offs[1] + 4]


px = run(no_pil=True)
assert px == bytes((13, 20, 66, 255)), px     # test pattern
print("thumbs without Pillow OK")
if has_pil:
    px = run(no_pil=False)
    assert px == bytes((30, 200, 10, 255)), px    # the green picture, BGRA
    print("thumbs with Pillow OK")
print("ALL OK")
