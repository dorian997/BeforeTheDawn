"""Run: python3 test_affinity.py  (fake processes, pins nothing)"""
import os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import btd_affinity as A
import btd_supervisor as S

# ---- CorePlanner
p = A.CorePlanner({"mode": "off"}, cores=4)
assert not p.enabled and p.choose(10, []) is None

p = A.CorePlanner({"mode": "auto", "reserve": [0], "lobby_cores": [], "max_per_core": 0}, cores=4)
assert p.allowed == [1, 2, 3]
assert p.choose(30, []) == 1
assert p.choose(30, [(1, 30)]) == 2
assert p.choose(30, [(1, 30), (2, 30), (3, 10)]) == 3
assert p.choose(50, [(1, 60), (2, 60), (3, 60)]) is None      # 60 + 50 > 90
assert p.choose(30, [(1, 60), (2, 60), (3, 60)]) == 1         # 60 + 30 = 90 fits
assert p.choose(10, [(0, 500)]) == 1                         # reserved core ignored

# defaults on 4 cores: core 0 free, lobbies on core 1, matches on 2-3, 2 per core, 5 lobbies per core
p = A.CorePlanner({}, cores=4)
assert p.enabled and p.allowed == [1, 2, 3] and p.lobby_cores == [1] and p.match_cores == [2, 3]
placed = []
for _ in range(4):
    placed.append((p.choose(10, placed), 10))
assert sorted(c for c, _ in placed) == [2, 2, 3, 3], placed
assert p.choose(10, placed) is None                            # matches are full, they queue
assert [p.choose(0, [(1, 0)] * n, "lobby") for n in (0, 4, 5)] == [1, 1, None]
# per-server core and type overrides; bad core falls back to auto
p = A.CorePlanner({"servers": {"lobby3": 2, "bad": 99}, "types": {"z1": "match"}}, cores=4)
assert p.assigned("x", "lobby3") == 2 and p.assigned("bad") is None
assert p.kind("lobby", "z1") == "match" and p.kind("lobby", "z2") == "lobby"
# too few cores: affinity switches itself off
assert not A.CorePlanner({}, cores=1).enabled
p = A.CorePlanner({"mode": "fixed", "cores": [2, 3, 9], "reserve": [], "lobby_cores": []}, cores=4)
assert p.allowed == [2, 3]
assert [p.choose(999, []) for _ in range(3)] == [2, 3, 2]

p = A.CorePlanner({"mode": "auto", "reserve": [0, 1]}, cores=2)
assert not p.enabled                                         # nothing left -> off

# ---- set_affinity on this process' child (Linux only, harmless)
if hasattr(os, "sched_setaffinity"):
    class Me: pid = os.getpid()
    before = os.sched_getaffinity(0)
    core = sorted(before)[0]
    assert A.set_affinity(Me, [core]) and os.sched_getaffinity(0) == {core}
    os.sched_setaffinity(0, before)
assert not A.set_affinity(object(), [0])

# ---- supervisor integration
pinned = []
A_set = A.set_affinity
A.set_affinity = lambda proc, cores: pinned.append((proc, list(cores))) or True

class FakeProc:
    n = 1000
    def __init__(self, cmd, **kw): FakeProc.n += 1; self.pid = FakeProc.n; self.cmd = cmd; self.rc = None; self.returncode = None
    def poll(self): return self.rc
    def terminate(self): self.rc = 0; self.returncode = 0
    def wait(self, timeout=None): return self.rc
    def kill(self): self.rc = -9

procs = []
def popen(cmd, **kw):
    pr = FakeProc(cmd, **kw); procs.append(pr); return pr

t = [0.0]
d = tempfile.mkdtemp()
# 2 game cores (1, 2); a full 8-slot server is estimated 5 + 3*8 = 29 % -> 3 fit per core under 90 %
sup = S.Supervisor({"data_dir": d, "max_servers": 10, "maps": {"enabled": False},
                    "resources": {"enabled": False, "learn": False},
                    "cpu_affinity": {"mode": "auto", "reserve": [0], "lobby_cores": [], "max_per_core": 0}},
                   popen=popen, clock=lambda: t[0])
sup.planner = A.CorePlanner({"mode": "auto", "reserve": [0], "lobby_cores": [], "max_per_core": 0}, cores=3)
rq = os.path.join(d, "requests")
def assign(n): return S.read_kv(os.path.join(d, "assign", n + ".txt"))

for i in range(7):
    S.write_kv(os.path.join(rq, "lobby%d.txt" % i), {"active": "1", "slots": "8", "set_btd_maxzombies": "20"})
    t[0] += 1
sup.tick()
cores = [pc[1][0] for pc in pinned]
print("cores", cores, [assign("lobby%d" % i)["state"] for i in range(7)])
assert cores == [1, 2, 1, 2, 1, 2]
assert sorted(s.core for s in sup.servers.values()) == [1, 1, 1, 2, 2, 2]
a = assign("lobby6"); assert a["state"] == "waiting" and "core" in a.get("reason", "") , a

# a server stops -> its core has room again
victim = [s for s in sup.servers.values() if s.core == 2][0]
victim.process.rc = 1; victim.process.returncode = 1
t[0] += 20; sup.tick()   # stop_server; lobby of victim now retries later
t[0] += 1; sup.tick()
print("after stop", assign("lobby6"))
assert assign("lobby6")["state"] == "starting" and pinned[-1][1] == [2]

# pinning failure -> server runs unpinned
A.set_affinity = lambda proc, cores: False
S.write_kv(os.path.join(rq, "lobbyX.txt"), {"active": "1", "slots": "2"})
sup.planner = A.CorePlanner({"mode": "fixed"}, cores=3)
t[0] += 1; sup.tick()
x = [s for s in sup.servers.values() if s.request == "lobbyX"][0]
assert x.core is None
A.set_affinity = A_set
print("OK")
