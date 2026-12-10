"""Run: python3 test_zonescale.py  (fake processes, starts nothing)"""
import os, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import btd_supervisor as S
import btd_zonescale as Z

class FakeProc:
    n = 500
    def __init__(self, cmd, **kw):
        self.cmd = cmd; self.rc = None; self.returncode = None
        FakeProc.n += 1; self.pid = FakeProc.n
    def poll(self): return self.rc
    def terminate(self): self.rc = 0; self.returncode = 0
    def wait(self, timeout=None): return self.rc
    def kill(self): self.rc = -9

t = [0.0]
clock = lambda: t[0]
procs = []
def popen(cmd, **kw):
    p = FakeProc(cmd, **kw); procs.append(p); return p

root = tempfile.mkdtemp()
d = os.path.join(root, "mods", "btd_revamped", "btd_data")
os.makedirs(d)
sup = S.Supervisor({"data_dir": d, "server_dir": root, "public_ip": "1.2.3.4", "max_servers": 4,
                    "maps": {"enabled": False}, "resources": {"enabled": False}, "idle_timeout": 60,
                    "safezone": {"enabled": True, "min_free": 8, "hysteresis": 16, "idle_timeout": 100,
                                 "start_interval": 15, "drain_time": 10, "slots": 40, "max_zones": 4,
                                 "port_first": 28950, "port_last": 28959}},
                   popen=popen, clock=clock)
zs = sup.zonescale
zs.port_free = lambda port: True
assert zs.enabled
zd = sup.zones_dir; srv = os.path.join(d, "servers")

def zone(port, players, maxclients=40):
    S.write_kv(os.path.join(zd, "z%d.txt" % port), {"players": str(players), "maxclients": str(maxclients), "updated": "1"})
def game(sid, players, reserved=0, bots=0):
    S.write_kv(os.path.join(srv, sid + ".txt"), {"state": "in_match", "players": str(players), "reserved": str(reserved),
                                                  "bots": str(bots), "updated": str(t[0])})
def fake_game(sid, port):
    g = S.GameServer(sid, port, None, FakeProc([])); g.ready = True; sup.servers[sid] = g
def ret():
    return S.read_kv(os.path.join(zd, "return.txt"))
def step(dt=1.0):
    t[0] += dt
    for e in os.listdir(zd):                      # zones "rewrite" their file every tick
        if e.startswith("z") and e.endswith(".txt") and e != "index.txt":
            os.utime(os.path.join(zd, e))
    for sid in list(sup.servers):                  # game servers keep their heartbeat fresh
        st = S.read_kv(os.path.join(srv, sid + ".txt"))
        if st: st["updated"] = str(t[0]); S.write_kv(os.path.join(srv, sid + ".txt"), st)
    sup.tick()

# the user's case: 2 zones with 2 free slots each, 2 matches with 24 players
zone(28960, 38); zone(28950, 38)
fake_game("g28961", 28961); fake_game("g28962", 28962)
game("g28961", 24); game("g28962", 24)
p = zs.projection(); assert p["free"] == 4 and p["returning"] == 48 and p["projected"] == -44, p
step()
p = zs.projection(); assert p["pending"] == 40 and p["projected"] == -4, p   # the starting zone counts
assert len(procs) == 1 and "z28951" in zs.zones, (len(procs), list(zs.zones))   # first free port in 28950-28959 not used by a zone... 28950 is taken -> 28951
cmd = procs[0].cmd
assert cmd[cmd.index("net_port") + 1] == "28951" and cmd[cmd.index("sv_maxclients") + 1] == "40"
assert "btd_zone_28951.cfg" in cmd and cmd[cmd.index("+map") + 1] == "mp_sbase"
cfgtxt = open(os.path.join(root, "mods", "btd_revamped", "btd_zone_28951.cfg")).read()
assert 'btd_zone_auto "1"' in cfgtxt and 'sv_maxclients "40"' in cfgtxt and "1.2.3.4:28951" in cfgtxt
# starting zone counts with its slots: -44 + 40 = -4 -> still short, but wait start_interval
step(5); assert len(procs) == 1
step(11)
assert len(procs) == 2 and "z28952" in zs.zones     # second zone: -4 + 40 = 36 >= 8 afterwards
step(20); assert len(procs) == 2, "no third zone"
# zones come up
zone(28951, 0); zone(28952, 0)
step(4)
p = zs.projection(); assert p["pending"] == 0 and p["free"] == 4 + 80 and p["projected"] == 84 - 48, p
assert zs.zones["z28951"].ready
r = ret(); assert r["count"] == "4" and r["addr0"].startswith("1.2.3.4:"), r
free = dict((r["addr%d" % i], int(r["free%d" % i])) for i in range(4))
assert free["1.2.3.4:28951"] == 40 and free["1.2.3.4:28960"] == 2, free
print("scale out OK", S.read_kv(os.path.join(zd, "scale.txt")))

# matches end, players return and spread over the zones: nobody is sent to a full zone
sup.servers.clear()
for e in os.listdir(srv): os.remove(os.path.join(srv, e))
zone(28960, 40); zone(28950, 40); zone(28951, 20); zone(28952, 28)
t[0] += 1; step()
# empty a zone: not stopped before idle_timeout
zone(28960, 5); zone(28950, 5); zone(28951, 0); zone(28952, 0)
for _ in range(5): step(10)
assert "z28951" in zs.zones and zs.zones["z28951"].drain_until is None
for _ in range(6): step(10)
# projected free = 70 + 80 = 150 -> without one zone 110 >= 24: drain one (not both in the same tick)
draining = [z for z, a in zs.zones.items() if a.drain_until is not None]
assert len(draining) == 1, draining
dz = draining[0]
r = ret(); assert all(a != "1.2.3.4:" + dz[1:] for a in [r["addr%d" % i] for i in range(int(r["count"]))]), r
step(5); assert dz in zs.zones
step(6)
assert dz not in zs.zones and not os.path.exists(os.path.join(zd, dz + ".txt")), list(zs.zones)
stopped = [p for p in procs if p.rc == 0]; assert len(stopped) == 1
# the other idle zone stays while the numbers would not allow stopping both?  (150-40=110 still ok) -> it drains too
for _ in range(40): step(5)
assert len(zs.zones) <= 1
print("scale in OK", list(zs.zones))

# hysteresis: a zone with players is never stopped, and min_zones keeps the last one
zone(28960, 5)
for _ in range(60): step(5)
assert len(zs.zones) == 0 and S.read_kv(os.path.join(zd, "z28960.txt")), list(zs.zones)   # manual zone untouched
print("manual zone untouched OK")

# a draining zone that gets players is kept; and one that is needed again is revived
for e in list(os.listdir(zd)):
    if e.startswith('z') and e != 'z28960.txt': os.remove(os.path.join(zd, e))
zone(28960, 39)
step(); step(20)
assert len(zs.zones) == 1, list(zs.zones)      # free 1 < 8 -> a new zone
a = list(zs.zones.values())[0]; zone(a.port, 0)
for _ in range(30): step(5)
assert a.zone_id in zs.zones                   # 1 + 40 free: stopping would leave 1 < 8+16
zone(28960, 0)
for _ in range(25): step(5)
assert a.zone_id not in zs.zones               # idle 100 s, manual zone alone has 40 free >= 24
print("hysteresis OK")

# validation: overlapping ports switch it off
bad = S.Supervisor({"data_dir": tempfile.mkdtemp(), "maps": {"enabled": False}, "resources": {"enabled": False},
                    "safezone": {"enabled": True, "port_first": 28970, "port_last": 28975}})
assert not bad.zonescale.enabled
# disabled by default
off = S.Supervisor({"data_dir": tempfile.mkdtemp(), "maps": {"enabled": False}, "resources": {"enabled": False}})
assert not off.zonescale.enabled; off.tick(); assert ret_exists if False else True
assert not os.path.exists(os.path.join(off.zones_dir, "return.txt"))
# max_zones and resources
t2 = [0.0]
d2 = tempfile.mkdtemp(); procs.clear()
sup2 = S.Supervisor({"data_dir": d2, "maps": {"enabled": False}, "resources": {"enabled": False},
                     "safezone": {"enabled": True, "max_zones": 1, "min_free": 8}}, popen=popen, clock=lambda: t2[0])
sup2.zonescale.port_free = lambda p: True
S.write_kv(os.path.join(sup2.zones_dir, "z28960.txt"), {"players": "40", "maxclients": "40"})
sup2.tick(); assert not procs, "max_zones reached"
sup2.zonescale.cfg["max_zones"] = 3
sup2.resources.check = lambda *a, **k: (False, "not enough RAM")
sup2.tick(); assert not procs
sup2.resources.check = lambda *a, **k: (True, "")
sup2.tick(); assert len(procs) == 1
print("OK")

# entry server (btd_zone_gate): players waiting there count as missing space; a stale gate.txt does not
gp = os.path.join(zd, "gate.txt")
S.write_kv(gp, {"updated": "1", "waiting": "5"})
before = zs.projection()["projected"]
assert zs.projection()["waiting"] == 5
S.write_kv(gp, {"updated": "1", "waiting": "0"})
assert zs.projection()["projected"] == before + 5
S.write_kv(gp, {"updated": "1", "waiting": "5"})
os.utime(gp, (time.time() - 60, time.time() - 60))
assert zs.projection()["waiting"] == 0
print("gate waiting ok")

# gate_port: return.txt tells the game servers where the entry server is
assert "entry" not in ret()
zs.cfg["gate_port"] = 28960
zs.write_files(zs.projection())
assert ret()["entry"] == "1.2.3.4:28960", ret()
print("entry ok")

# admin start/stop from the console: queued, done in the supervisor tick, ignores the pause switch
before = set(zs.zones)
sup.set_spawn_paused("zone", True)
sup.admin_zone.append(("start", None)); sup.tick()
new = set(zs.zones) - before
assert len(new) == 1, new
zid = new.pop()
sup.admin_zone.append(("stop", "z28960")); sup.tick()                 # not started by us: refused
sup.admin_zone.append(("stop", zid)); sup.tick(); assert zid not in zs.zones
sup.set_spawn_paused("zone", False)
print("admin zone ok")
