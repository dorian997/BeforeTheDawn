"""Tests for btd_maps.py (no network: GameBanana answers are faked). Run: python3 test_maps.py"""
import io
import json
import os
import shutil
import tempfile
import zipfile

import btd_maps as M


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


def make_zip(files):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data in files.items():
            z.writestr(name, data)
    return buf.getvalue()


def iwd(files):
    return make_zip(files)


GOOD_IWD = iwd({"images/test_floor.iwi": b"x" * 1000, "sound/test.mp3": b"y" * 500})
ARCHIVES = {
    "1": make_zip({"usermaps/mp_test/mp_test.ff": b"FF" * 1000, "usermaps/mp_test/mp_test_load.ff": b"L" * 100,
                   "usermaps/mp_test/mp_test.iwd": GOOD_IWD, "readme.txt": b"hi", "Thumbs.db": b"z"}),
    "2": make_zip({"mp_evil.ff": b"F", "setup.exe": b"MZ"}),
    "3": make_zip({"../../mp_up.ff": b"F"}),
    "4": make_zip({"mp_bomb.ff": b"F", "big.txt": b"\0" * (20 * 1024 * 1024)}),
    "5": make_zip({"mp_cfg.ff": b"F", "mp_cfg.iwd": iwd({"evil.cfg": b"rcon_password x"})}),
    "6": make_zip({"mp_crash.ff": b"F"}),
    "7": make_zip({"mp_a.ff": b"F", "mp_b.ff": b"F"}),
    "8": make_zip({"mp_url.ff": b"F"}),
    "9": make_zip({"mp_noload.ff": b"F"}),
    "10": make_zip({"readme.txt": b"no map"}),
    "11": make_zip({"mp_nested.ff": b"F", "extra.zip": b"PK"}),
}
NAMES = {"1": "Test Map", "2": "Evil", "3": "Up", "4": "Bomb", "5": "Cfg", "6": "Crash copy", "7": "Pack",
         "8": "Bad url", "9": "No load", "10": "Empty", "11": "Nested"}


def http_open(url, timeout=30):
    if "/Mod/Index" in url:
        page = 1 if "_nPage=1" in url else 2
        records = [{"_idRow": int(k), "_sName": NAMES[k] + ("=^1x" if k == "1" else ""),
                    "_aSubmitter": {"_sName": "author" + k}} for k in sorted(NAMES, key=int)]
        body = {"_aRecords": records if page == 1 else [], "_aMetadata": {"_bIsComplete": True}}
        return Resp(json.dumps(body).encode(), url)
    if "/Mod/" in url:
        gb_id = url.split("/Mod/")[1].split("?")[0]
        dl = "https://gamebanana.com/dl/%s" % gb_id
        if gb_id == "8":
            dl = "https://evil.example.com/file.zip"
        body = {"_sName": NAMES[gb_id], "_nDownloadCount": 1234, "_tsDateAdded": 1700000000,
                "_sText": "<p>A <b>dark</b> town &amp; a church.</p><br>Zombies come ^1from \"everywhere\"; " + "very " * 60 + "end",
                "_aFiles": [
            {"_sFile": "map%s.zip" % gb_id, "_sDownloadUrl": dl, "_nFilesize": len(ARCHIVES[gb_id]), "_tsDateAdded": 5},
            {"_sFile": "old.zip", "_sDownloadUrl": dl + "old", "_nFilesize": 1, "_tsDateAdded": 1}]}
        return Resp(json.dumps(body).encode(), url)
    if "/dl/" in url:
        gb_id = url.split("/dl/")[1]
        return Resp(ARCHIVES[gb_id], "https://files.gamebanana.com/mods/x.zip")
    raise AssertionError("unexpected url " + url)


tested = []


def loader(map_name):
    tested.append(map_name)
    return (map_name != "mp_noload"), "crashed"


t = [1000.0]
data = tempfile.mkdtemp()
server = tempfile.mkdtemp()
mm = M.MapManager({"clamav": "off"}, data, server, http_open=http_open, test_loader=loader,
                  clock=lambda: t[0], threaded=False)
mm.tick()
cat = open(os.path.join(data, "maps", "catalog.txt")).read()
assert "count=11" in cat and "name0=Test Map1x" in cat and "author0=author1" in cat, cat
print("catalog OK")

req = os.path.join(data, "maps", "requests")
for k in NAMES:
    open(os.path.join(req, "gb%s.txt" % k), "w").write("requested=1\n")
open(os.path.join(req, "gbabc.txt"), "w").write("x")
mm.tick()
status = M.write_kv  # silence linters
st = {}
for line in open(os.path.join(data, "maps", "status.txt")):
    k, v = line.rstrip("\n").split("=", 1)
    st[k] = v
for k in sorted(st, key=lambda x: int(x[2:])):
    print(k, st[k])
assert st["gb1"].startswith("ready|mp_test"), st["gb1"]
for k, word in (("2", "not allowed"), ("3", ".."), ("4", "ratio"), ("5", "iwd contains"), ("6", "stock"),
                ("7", "packs"), ("8", "gamebanana.com"), ("9", "does not load"), ("10", "no map"),
                ("11", "inside archive")):
    assert st["gb" + k].startswith("failed") and word in st["gb" + k], (k, st["gb" + k])
assert "gbabc" not in st
assert not os.listdir(req)
folder = os.path.join(server, "usermaps", "mp_test")
assert sorted(os.listdir(folder)) == ["mp_test.ff", "mp_test.iwd", "mp_test_load.ff"], os.listdir(folder)
assert not os.path.exists(os.path.join(server, "usermaps", "mp_noload"))
assert sorted(tested) == ["mp_noload", "mp_test"], tested
inst = open(os.path.join(data, "maps", "installed.txt")).read()
assert "map0=mp_test" in inst and "name0=Test Map1x" in inst, inst
info = json.load(open(os.path.join(data, "maps", "installed.json")))["mp_test"]
assert info["gb_id"] == "1" and len(info["files"]["mp_test.ff"]) == 64
assert not os.listdir(os.path.join(data, "maps", "incoming"))
print("install and rejects OK")

# a failed map is not retried right away, but after retry_failed_after
open(os.path.join(req, "gb2.txt"), "w").write("requested=2\n")
mm.tick()
assert "failed" in open(os.path.join(data, "maps", "status.txt")).read()
t[0] += 4000
open(os.path.join(req, "gb2.txt"), "w").write("requested=3\n")
calls = []
orig = mm.process
mm.process = lambda gb: calls.append(gb)
mm.tick()
assert calls == ["2"], calls
mm.process = orig
print("retry OK")

# an installed file that changes is disabled at the next start
with open(os.path.join(folder, "mp_test.ff"), "ab") as f:
    f.write(b"tampered")
mm2 = M.MapManager({"clamav": "off", "enabled": False}, data, server, http_open=http_open, clock=lambda: t[0],
                   threaded=False)
assert mm2.installed_maps() == [], mm2.installed
assert "count=0" in open(os.path.join(data, "maps", "installed.txt")).read()
print("hash check OK")

# ClamAV: "required" without clamscan rejects, an infected result rejects
mm3 = M.MapManager({"clamav": "required"}, tempfile.mkdtemp(), tempfile.mkdtemp(), http_open=http_open,
                   which=lambda name: None, threaded=False)
try:
    mm3.scan("/tmp")
    raise AssertionError("expected Rejected")
except M.Rejected:
    pass


class Res:
    def __init__(self, rc):
        self.returncode = rc
        self.stdout = ""


mm4 = M.MapManager({"clamav": "auto"}, tempfile.mkdtemp(), tempfile.mkdtemp(), http_open=http_open,
                   which=lambda name: "/usr/bin/" + name, run=lambda *a, **k: Res(1), threaded=False)
try:
    mm4.scan("/tmp")
    raise AssertionError("expected Rejected")
except M.Rejected:
    pass
print("clamav OK")

# 7z listing: a link or a .. path is rejected before extraction
listing = "Path = mp_l.ff\nSize = 1\nPacked Size = 1\nAttributes = A -rw-r--r--\n\nPath = evil\nSize = 0\nAttributes = A lrwxrwxrwx\n"
mm5 = M.MapManager({}, tempfile.mkdtemp(), tempfile.mkdtemp(), http_open=http_open,
                   which=lambda name: "/usr/bin/7z", run=lambda *a, **k: type("R", (), {"returncode": 0, "stdout": listing})(),
                   threaded=False)
try:
    mm5.unpack_7z("x.7z", tempfile.mkdtemp())
    raise AssertionError("expected Rejected")
except M.Rejected as e:
    assert "link" in str(e)
print("7z OK")

shutil.rmtree(data)
shutil.rmtree(server)
# ---- preview: details of a clicked map, nothing downloaded
mp = M.MapManager({"clamav": "off"}, tempfile.mkdtemp(), tempfile.mkdtemp(), http_open=http_open, threaded=False,
                  clock=lambda: t[0])
mp.last_catalog = t[0]    # no list refresh in this check
open(os.path.join(mp.info_requests_dir, "gb1.txt"), "w").write("requested=1\n")
open(os.path.join(mp.info_requests_dir, "gbx.txt"), "w").write("requested=1\n")
mp.tick()
info = M.read_kv(mp.info_path("1")) if hasattr(M, "read_kv") else dict(l.rstrip("\n").split("=", 1) for l in open(mp.info_path("1")))
print("info", info)
assert info["name"] == "Test Map" and info["downloads"] == "1234" and info["date"] == "2023-11-14"
assert info["desc"].startswith("A dark town & a church. Zombies come from everywhere very")
assert len(info["desc"]) <= 150 and info["desc"].endswith("...")
assert not any(c in info["desc"] for c in "^\";=|")
assert not os.listdir(mp.info_requests_dir) and not os.listdir(mp.requests_dir)
assert not os.listdir(mp.incoming_dir) and mp.status == {}       # no download started
assert M.short_text("short", 150) == "short"
print("preview OK")
print("ALL OK")

