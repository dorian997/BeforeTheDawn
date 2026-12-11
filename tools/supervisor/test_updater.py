"""Run: python3 test_updater.py  (local git repos + a fake GitHub; systemctl is faked, nothing is restarted)"""
import hashlib, io, json, os, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import btd_updater as U

tmp = tempfile.mkdtemp()
def sh(*a, cwd=None):
    return subprocess.run(a, cwd=cwd, check=True, capture_output=True, text=True,
                          env={**os.environ, "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@t"}).stdout.strip()

# --- manifest parsing
good = {"format": 1, "commit": "a" * 40, "built": "x", "files": [{"name": "mod.ff", "sha256": "b" * 64, "size": 5}]}
assert U.parse_manifest(good)["files"][0]["name"] == "mod.ff"
for bad in ({**good, "format": 2}, {**good, "commit": "xyz"}, {**good, "files": []},
            {**good, "files": [{"name": "../mod.ff", "sha256": "b" * 64, "size": 5}]},
            {**good, "files": [{"name": "mod.ff", "sha256": "b" * 64, "size": 5}, {"name": "evil.sh", "sha256": "b" * 64, "size": 5}]},
            {**good, "files": [{"name": "mod.ff", "sha256": "B", "size": 5}]}):
    try: U.parse_manifest(bad); raise SystemExit("accepted %r" % bad)
    except U.UpdateError: pass

# --- a bare origin and the server's checkout of the mod
origin, work, mod = [os.path.join(tmp, n) for n in ("origin.git", "work", "server/mods/btd")]
sh("git", "init", "-q", "--bare", "-b", "master", origin)
sh("git", "clone", "-q", origin, work)
os.makedirs(os.path.join(work, "tools/supervisor"))
open(os.path.join(work, "btd_settings.cfg"), "w").write("v1\n")
sh("git", "add", ".", cwd=work); sh("git", "commit", "-qm", "one", cwd=work); sh("git", "push", "-q", "origin", "HEAD:master", cwd=work)
os.makedirs(os.path.dirname(mod))
sh("git", "clone", "-q", origin, mod)
open(os.path.join(mod, "mod.ff"), "wb").write(b"OLD-MOD")
open(os.path.join(mod, "z_btd.iwd"), "wb").write(b"OLD-IWD")
data = os.path.join(mod, "btd_data"); os.makedirs(data)

# commit 2 changes supervisor code
open(os.path.join(work, "btd_settings.cfg"), "w").write("v2\n")
open(os.path.join(work, "tools/supervisor/x.py"), "w").write("print(2)\n")
sh("git", "add", ".", cwd=work); sh("git", "commit", "-qm", "two", cwd=work); sh("git", "push", "-q", "origin", "HEAD:master", cwd=work)
c2 = sh("git", "rev-parse", "HEAD", cwd=work)

# --- fake GitHub release
blobs = {"mod.ff": b"NEW-MOD" * 100, "z_btd.iwd": b"NEW-IWD" * 100, "common_mp.ff": b"CMP" * 10}
def release(tag, commit, blobs=blobs, corrupt=None):
    files = [{"name": n, "sha256": hashlib.sha256(b).hexdigest(), "size": len(b)} for n, b in blobs.items()]
    man = {"format": 1, "commit": commit, "built": "now", "files": files}
    assets = {U.MANIFEST: json.dumps(man).encode()}
    assets.update({n: (b + b"!" if n == corrupt else b) for n, b in blobs.items()})
    return {"tag_name": tag, "published_at": "now", "assets": [{"name": n, "url": "https://x/asset/" + n} for n in assets]}, assets
state_rel = {}
def opener(req, timeout=0):
    url = req.full_url
    if url.endswith("/releases/latest"):
        return io.BytesIO(json.dumps(state_rel["rel"]).encode())
    return io.BytesIO(state_rel["assets"][url.rsplit("/", 1)[1]])
class Ctx(io.BytesIO):
    def __enter__(self): return self
    def __exit__(self, *a): return False
def opener2(req, timeout=0): return Ctx(opener(req, timeout).read())

calls = []
active = {"btd-lobby@1.service": "active"}
def run(cmd, **kw):
    if cmd[0] == "git": return subprocess.run(cmd, **kw)
    calls.append(cmd)
    out = ""
    if "list-units" in cmd: out = "btd-lobby@1.service loaded active running x\n"
    if "is-active" in cmd: out = active.get(cmd[-1], "active") + "\n"
    return subprocess.CompletedProcess(cmd, 0, out, "")
U.shutil.which = lambda n: "/bin/systemctl"
cfg = {"enabled": True, "health_wait": 0, "use_sudo": False}
up = U.Updater(cfg, data, mod, run=run, opener=opener2, sleep=lambda s: None)

# --- nothing published yet is an error, not a crash
state_rel["rel"], state_rel["assets"] = {"tag_name": "t0", "assets": []}, {}
try: up.check(); raise SystemExit("no manifest accepted")
except U.UpdateError: pass
assert "no btd-build.json" in up.state()["last_error"]

# --- check + busy: a running match delays the install, nothing changes meanwhile
state_rel["rel"], state_rel["assets"] = release("build-2", c2)
up.check()
assert up.update_available() and up.state()["available"]["tag"] == "build-2"
os.makedirs(os.path.join(data, "servers"))
open(os.path.join(data, "servers", "g28961.txt"), "w").write("state=in_match\nplayers=3\nbots=0\n")
res = up.apply()
assert "waiting" in res and "g28961" in res, res
assert open(os.path.join(mod, "mod.ff"), "rb").read() == b"OLD-MOD" and not calls
assert up.state()["pending"]["tag"] == "build-2"
up.cfg["drain"] = True; assert up.holding(); up.cfg["drain"] = False
# bots only and an old file do not count as a match
open(os.path.join(data, "servers", "g28961.txt"), "w").write("state=idle\nplayers=2\nbots=2\n")
assert U.files_busy(data) == (False, "")
open(os.path.join(data, "servers", "g28961.txt"), "w").write("state=in_match\nplayers=3\n")
os.utime(os.path.join(data, "servers", "g28961.txt"), (time.time() - 600,) * 2)
assert U.files_busy(data) == (False, "")
os.remove(os.path.join(data, "servers", "g28961.txt"))

# --- quiet: install, git fast-forward, backup, restart of the lobby and the supervisor
res = up.apply()
assert res.startswith("installed build-2"), res
assert open(os.path.join(mod, "mod.ff"), "rb").read() == blobs["mod.ff"]
assert open(os.path.join(mod, "common_mp.ff"), "rb").read() == blobs["common_mp.ff"]
assert open(os.path.join(mod, "btd_settings.cfg")).read() == "v2\n"
assert sh("git", "rev-parse", "HEAD", cwd=mod) == c2
assert ["systemctl", "restart", "btd-lobby@1"] in calls
assert ["systemctl", "--no-block", "restart", "btd-supervisor"] in calls and "supervisor restarting" in res
st = up.state()
assert st["installed"]["commit"] == c2 and st["pending"] is None and not up.update_available()
bk = os.path.join(data, "update", "backups"); b1 = os.path.join(bk, os.listdir(bk)[0])
assert open(os.path.join(b1, "mod.ff"), "rb").read() == b"OLD-MOD"
assert up.apply() == "up to date"
assert "build-2" in up.version()
assert up.up_to_date() is True and up.status()["up_to_date"] is True

# --- rollback restores files and commit, and the tag is not installed again
msg = up.rollback()
assert open(os.path.join(mod, "mod.ff"), "rb").read() == b"OLD-MOD" and not os.path.exists(os.path.join(mod, "common_mp.ff"))
assert sh("git", "rev-parse", "HEAD", cwd=mod) != c2 and "build-2" in up.state()["failed"]
assert "failed on this server" in up.apply()

# --- a corrupt download is rejected and installs nothing
state_rel["rel"], state_rel["assets"] = release("build-3", c2, corrupt="mod.ff")
up.check()
try: up.apply(); raise SystemExit("corrupt file installed")
except U.UpdateError as e: assert "corrupt" in str(e), e
assert open(os.path.join(mod, "mod.ff"), "rb").read() == b"OLD-MOD"

# --- a safe zone that does not come up gets the old build back and the release is marked failed
state_rel["rel"], state_rel["assets"] = release("build-4", c2)
up.check(); calls.clear(); active["btd-lobby@1.service"] = "failed"
try: up.apply(); raise SystemExit("bad build kept")
except U.UpdateError as e: assert "old build restored" in str(e), e
assert open(os.path.join(mod, "mod.ff"), "rb").read() == b"OLD-MOD"
assert sh("git", "rev-parse", "HEAD", cwd=mod) != c2
assert "build-4" in up.state()["failed"]
active["btd-lobby@1.service"] = "active"

# --- the console retry clears the failed mark; a commit that is not pushed is refused without marking it failed
state_rel["rel"], state_rel["assets"] = release("build-5", "c" * 40)
up.check()
try: up.apply(); raise SystemExit("unpushed commit accepted")
except U.UpdateError as e: assert "not on origin" in str(e), e
assert "build-5" not in up.state().get("failed", [])
assert open(os.path.join(mod, "mod.ff"), "rb").read() == b"OLD-MOD"

# --- request mode (the root helper restarts the units): a fake helper consumes the file
import threading
seen = []
up2 = U.Updater({**cfg, "restart_method": "request", "restart_helper_timeout": 5}, data, mod, run=run, opener=opener2, sleep=lambda s: time.sleep(0.05))
def helper():
    for _ in range(100):
        if os.path.exists(up2.request_path()):
            seen.append(open(up2.request_path()).read()); os.remove(up2.request_path()); return
        time.sleep(0.05)
threading.Thread(target=helper).start()
units, bad = up2.restart_lobbies()
assert seen == ["restart btd-lobby@1\n"] and not bad, (seen, bad)
up2.restart_units([], supervisor=True)
assert open(up2.request_path()).read() == "restart btd-supervisor\n"; os.remove(up2.request_path())
up3 = U.Updater({**cfg, "restart_method": "request", "restart_helper_timeout": 0.3}, data, mod, run=run, opener=opener2, sleep=lambda s: time.sleep(0.1))
try: up3.restart_units(["btd-lobby@1.service"]); raise SystemExit("no helper but no error")
except U.UpdateError as e: assert "helper" in str(e)
os.remove(up3.request_path())

# --- follow_master: docs/cfg/tools commits are taken without a build, sourcecode commits wait for one
for n, text in (("README.md", "doc\n"), ("tools/supervisor/y.py", "print(3)\n")):
    open(os.path.join(work, n), "w").write(text)
sh("git", "add", ".", cwd=work); sh("git", "commit", "-qm", "three", cwd=work); sh("git", "push", "-q", "origin", "HEAD:master", cwd=work)
c3 = sh("git", "rev-parse", "HEAD", cwd=work)
os.makedirs(os.path.join(work, "sourcecode"), exist_ok=True); open(os.path.join(work, "sourcecode/a.gsc"), "w").write("x\n")
sh("git", "add", ".", cwd=work); sh("git", "commit", "-qm", "four", cwd=work); sh("git", "push", "-q", "origin", "HEAD:master", cwd=work)
fm = U.Updater({**cfg, "follow_master": True}, data, mod, run=run, opener=opener2, sleep=lambda s: None)
head0 = sh("git", "rev-parse", "HEAD", cwd=mod)
assert fm.follow_master() == "", "a commit range that includes sourcecode must wait for a build"
assert sh("git", "rev-parse", "HEAD", cwd=mod) == head0
sh("git", "reset", "-q", "--hard", "origin/master~1", cwd=work)     # pretend master only has the docs/tools commit
sh("git", "push", "-q", "-f", "origin", "HEAD:master", cwd=work)
calls.clear()
r = fm.follow_master()
assert r.startswith("followed") and "supervisor restarting" in r, r
assert sh("git", "rev-parse", "HEAD", cwd=mod) == c3
assert fm.follow_master() == ""
assert U.Updater(cfg, data, mod, run=run).follow_master() == ""      # off by default

# --- wait_for_quiet off: a running match does not delay anything
open(os.path.join(data, "servers", "g1.txt"), "w").write("state=in_match\nplayers=3\n")
assert U.Updater(cfg, data, mod, run=run).busy_reason() != ""
assert U.Updater({**cfg, "wait_for_quiet": False}, data, mod, run=run).busy_reason() == ""
os.remove(os.path.join(data, "servers", "g1.txt"))

# --- switch and disabled mode
up.set_auto(False); assert not up.auto_enabled() and up.console_action("update_auto_on") and up.auto_enabled()
off = U.Updater({"enabled": False}, data, mod, run=run, opener=opener2)
assert off.start() is None and "switched off" in off.apply()
try: off.console_action("update_check"); raise SystemExit
except U.UpdateError: pass
print("ok")
