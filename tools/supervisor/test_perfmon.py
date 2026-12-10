"""Run: python3 test_perfmon.py  (fake supervisor; reads the real /proc of this machine, nothing is started)"""
import json, os, sys, tempfile, time, urllib.request
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import btd_supervisor as S
import btd_console as C
import btd_perfmon as P

# --- parsing
text = ("cpu  100 0 50 800 10 0 0 5\ncpu0 60 0 30 400 5 0 0 5\ncpu1 40 0 20 400 5 0 0 0\nintr 1\n")
cores = P.parse_proc_stat(text)
assert cores == [(90, 500, 5, 5), (60, 465, 0, 5)], cores
nxt = [(180, 600, 15, 5), (160, 565, 0, 5)]
pc = P.core_percent(cores, nxt)
assert pc[0] == (90.0, 10.0, 0.0), pc      # +100 ticks: 90 busy, 10 stolen
assert P.core_percent(cores, cores)[0] == (0.0, 0.0, 0.0)
assert P.cores_label([0, 1, 2, 5]) == "0-2,5" and P.cores_label([3]) == "3" and P.cores_label([]) == ""

# --- history thinning keeps the worst latency and the mean CPU
def pt(t, c, ms):
    return {"t": t, "players": 1, "cores": [c], "steal": [0.0], "load": c, "steal_t": 0.0, "iow": 0.0,
            "srv": {"g1": {"c": c, "k": 0, "ms": ms, "p": 1, "z": 2, "f": None}}}
pts = [pt(i, 10.0 * (i % 2), 5 if i != 7 else 250) for i in range(100)]
small = P.downsample(pts, 10)
assert len(small) <= 11 and max(p["srv"]["g1"]["ms"] for p in small) == 250, small
assert abs(small[0]["cores"][0] - 5.0) < 0.01
assert P.downsample(pts, 500) == pts

# --- console with perfmon off: nothing sampled, nothing exposed
class FakeProc:
    pid = os.getpid(); returncode = None
    def poll(self): return None
d = tempfile.mkdtemp()
sup = S.Supervisor({"data_dir": d, "public_ip": "1.2.3.4"}, popen=lambda cmd, **kw: FakeProc())
S.write_kv(os.path.join(d, "requests", "lobby1.txt"), {"active": "1", "map": "mp_btd_test"})
sup.tick()
S.write_kv(sup.status_path("g28961"), {"state": "in_match", "players": "3", "slots": "4", "wave": "7", "zombies": "5",
                                       "updated": str(int(time.time())), "frame_avg": "20", "frame_max": "80",
                                       "frame_over": "4", "frame_fps": "19", "frame_rfps": "18"})
sup.tick()
con = C.Console(sup, {"port": 0, "zones": [], "interval": 0.2})
assert not con.perfmon.enabled
assert con.perfmon.frame({"frame_max": "80"}) is None
assert con.start()
time.sleep(1.2)
base = "http://127.0.0.1:%d" % con.httpd.server_address[1]
snap = json.load(urllib.request.urlopen(base + "/api/status"))
assert snap["perf"]["enabled"] is False
assert all(g.get("frame") is None and "core" not in g for g in snap["games"]), snap["games"]
off = json.load(urllib.request.urlopen(base + "/api/perf"))
assert off["enabled"] is False and "points" not in off
assert len(con.perfmon.history) == 0 and con.perfmon.prev_cores is None   # no /proc reads, no history

# --- switch on (what the admin button does), state is remembered
con.perfmon.set_enabled(True, "test")
assert json.load(open(os.path.join(d, "perfmon.json")))["enabled"] is True
time.sleep(2.5)
snap = json.load(urllib.request.urlopen(base + "/api/status"))
assert snap["perf"]["enabled"] is True
g = snap["games"][0]
assert g["frame"] == {"avg": 20, "max": 80, "over": 4, "fps": 19, "rfps": 18}, g.get("frame")
if P.IS_LINUX:
    assert g["core"] is not None and g["affinity"], g
    on = json.load(urllib.request.urlopen(base + "/api/perf?window=60"))
    assert on["enabled"] and on["points"], on
    p = on["points"][-1]
    assert len(p["cores"]) == (os.cpu_count() or 1) and "g28961" in p["srv"] and p["srv"]["g28961"]["f"] == 80, p
    assert p["steal_t"] is not None

# --- a new Console after a restart reads the saved choice; deleting the file falls back to the config
con2 = C.Console(sup, {"port": 0, "zones": [], "perfmon": {"enabled": False}})
assert con2.perfmon.enabled and con2.perfmon.source == "admin"

# --- switch off: history is dropped and sampling stops
con.perfmon.set_enabled(False, "test")
time.sleep(1.0)
assert len(con.perfmon.history) == 0
snap = json.load(urllib.request.urlopen(base + "/api/status"))
assert snap["perf"]["enabled"] is False and snap["games"][0].get("frame") is None
os.remove(os.path.join(d, "perfmon.json"))
assert C.Console(sup, {"port": 0, "zones": [], "perfmon": {"enabled": True}}).perfmon.enabled
print("perfmon tests OK")
