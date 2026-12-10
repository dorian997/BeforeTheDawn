"""Run: python3 test_resources.py  (fake machine numbers, starts nothing)"""
import os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import btd_resources as R
import btd_supervisor as S


class FakeProbe:
    """A 4 core machine with 8 GB RAM. Tests set the free RAM, the busy CPU and each process."""
    cores = 4

    def __init__(self):
        self.total, self.avail = 8192.0, 6000.0
        self.busy = 0.0      # cpu seconds the machine was busy, grows as the test sets load
        self.wall = 0.0
        self.procs = {}      # pid -> [rss_mb, cpu_seconds]

    def memory(self): return self.total, self.avail
    def cpu_times(self): return self.busy, self.wall * self.cores
    def process(self, pid):
        p = self.procs.get(pid)
        return None if p is None else (p[0], p[1])

    def run(self, seconds, load_pct):
        """Advance time; the machine is load_pct (of one core) busy, split over the processes."""
        self.wall += seconds
        self.busy += seconds * load_pct / 100.0


t = [0.0]
clock = lambda: t[0]

# ---- model: defaults, then learned from servers in a match
probe = FakeProbe()
mon = R.ResourceMonitor({"reserve_mem_mb": 500, "reserve_cpu_pct": 10, "sample_interval": 5}, probe=probe, clock=clock)
m = mon.model()
assert not m["learned"] and mon.estimate(4) == (150 + 8 * 4, 5 + 3 * 4)

# two servers: 4 players -> 200 MB / 20 %, 16 players -> 320 MB / 56 %  => 10 MB/player, 3 %/player
probe.procs = {11: [200.0, 0.0], 12: [320.0, 0.0]}
servers = {"g1": (11, 4, True), "g2": (12, 16, True)}
mon.sample(servers)
for i in range(1, 6):
    t[0] = i * 5
    probe.run(5, 76 + 30)  # the two servers + 30 % for the rest of the machine
    probe.procs[11][1] += 5 * 0.20
    probe.procs[12][1] += 5 * 0.56
    mon.sample(servers)
m = mon.model()
print("model", {k: round(v, 2) if isinstance(v, float) else v for k, v in m.items()})
assert m["learned"] and abs(m["mem_per_player"] - 10) < 0.01 and abs(m["mem_base"] - 160) < 0.01
assert abs(m["cpu_per_player"] - 3) < 0.01 and abs(m["cpu_base"] - 8) < 0.01
assert abs(mon.cpu_busy_pct() - 106) < 0.5

# ---- check: CPU 400 - 10 % reserve = 360, busy 106 -> 254 free before the growth of running servers.
# Both servers have 16 slots: g1 can still grow by 12 players (36 %), g2 is full.
running = {"g1": 16, "g2": 16}
free_mem, free_cpu, _ = mon.free(running)
print("free", round(free_mem), round(free_cpu))
assert abs(free_cpu - (360 - 106 - 36)) < 0.5            # 218
assert abs(free_mem - (6000 - 500 - 120)) < 0.5          # g1 may still use 120 MB more
ok, why = mon.check(64, running)                          # 64 slots: 8 + 192 = 200 % CPU -> fits
assert ok, why
probe.avail = 1000.0                                      # little RAM left: 1000-500-120 = 380 MB
mon.sample(servers, force=True)
ok, why = mon.check(64, running); print("64 slots:", ok, why)
assert not ok and "RAM" in why
ok, why = mon.check(4, running); print("4 slots:", ok, why)   # 160 + 40 = 200 MB -> fits
assert ok
assert mon.max_slots(running) == 22                       # 160 + 10*22 = 380
print("capacity", mon.capacity(running))

# ---- nothing measurable -> always allowed
class NoProbe:
    cores = 2
    def memory(self): return None
    def cpu_times(self): return None
    def process(self, pid): return None
blind = R.ResourceMonitor({}, probe=NoProbe(), clock=clock)
blind.sample({}, force=True)
assert blind.check(64, {}) == (True, "")

# ---- fit_line edge cases
assert R.fit_line([], 3) is None
assert R.fit_line([(4, 100), (4, 120)], 5) == (90.0, 5)
assert R.fit_line([(0, 100), (10, 50)], 5)[1] == 0.0       # never a negative per-player cost
print("monitor OK")

# ---- supervisor: queue when the machine is full, slots passed to the server
class FakeProc:
    n = 100
    def __init__(self, cmd):
        self.cmd = cmd; self.rc = None; self.returncode = None
        FakeProc.n += 1; self.pid = FakeProc.n
    def poll(self): return self.rc
    def terminate(self): self.rc = 0; self.returncode = 0
    def wait(self, timeout=None): return self.rc
    def kill(self): self.rc = -9

procs = []
def popen(cmd, **kw):
    p = FakeProc(cmd); procs.append(p); return p

t[0] = 0.0
probe = FakeProbe()
probe.avail = 1200.0     # 1200 - 512 reserve = 688 MB for game servers
d = tempfile.mkdtemp()
sup = S.Supervisor({"data_dir": d, "max_servers": 5, "maps": {"enabled": False},
                    "resources": {"sample_interval": 1}, "cpu_affinity": {"mode": "off"}}, popen=popen, clock=clock)
sup.resources.probe = probe
sup.cfg["server_args"] = ["+set", "sv_maxclients", "8"] + sup.cfg["server_args"]   # like the Linux example
rq = os.path.join(d, "requests"); asg = os.path.join(d, "assign")
assign = lambda n: S.read_kv(os.path.join(asg, n + ".txt"))

# default estimate: 150 + 8*slots MB. A: 32 slots = 406 MB -> starts. B: 32 slots -> no RAM left.
# C: 4 slots = 182 MB would fit, but B was first, so C waits behind it.
S.write_kv(os.path.join(rq, "a.txt"), {"slots": "32"})
sup.tick()
t[0] = 1; S.write_kv(os.path.join(rq, "b.txt"), {"slots": "32"}); sup.tick()
t[0] = 2; S.write_kv(os.path.join(rq, "c.txt"), {"slots": "4"}); sup.tick()
print("A", assign("a"), "B", assign("b"), "C", assign("c"))
assert assign("a")["state"] == "starting"
assert assign("b")["state"] == "waiting" and assign("b")["queue"] == "1" and "RAM" in assign("b")["reason"]
assert assign("c")["state"] == "waiting" and assign("c")["queue"] == "2"
cmd = procs[0].cmd
assert cmd[cmd.index("btd_match_slots") + 1] == "32" and cmd[cmd.index("sv_maxclients") + 1] == "33"
assert cmd.index("sv_maxclients") < cmd.index("+map") and cmd.count("sv_maxclients") == 1
cap = S.read_kv(os.path.join(d, "capacity.txt"))
print("capacity.txt", cap)
assert cap["max_slots"] == "16"     # 688 - 406 = 282 MB -> 150 + 8*16 = 278

# B gives up (lobby cancelled) -> C fits now and starts
os.remove(os.path.join(rq, "b.txt"))
t[0] = 3; sup.tick()
print("C", assign("c"))
assert assign("c")["state"] == "starting" and len(procs) == 2
cmd = procs[1].cmd
assert cmd[cmd.index("btd_match_slots") + 1] == "4"

# a request without slots (older safe zone) uses default_slots and passes no slot dvars
t[0] = 4; S.write_kv(os.path.join(rq, "d.txt"), {}); sup.tick()
print("D", assign("d"))
assert assign("d")["state"] == "waiting"     # 150 + 8*24 = 342 > 688 - 406 - 182 = 100
probe.avail = 2000.0
t[0] = 5; sup.tick()
assert assign("d")["state"] == "starting" and "btd_match_slots" not in procs[2].cmd
assert sup.servers["g28963"].slots == 24   # default_slots
print("supervisor OK")

# ---- command line check reads capacity.txt
assert R.main(["--check", "--slots", "4", "--data-dir", d, "--max-age", "100000"]) == 0
S.write_kv(os.path.join(d, "capacity.txt"), {"updated": str(int(__import__("time").time())), "max_slots": "3"})
assert R.main(["--check", "--slots", "4", "--data-dir", d]) == 1
print("ALL OK")

# ---- cost model from the monitoring console (cost.txt) replaces CPU / per-player numbers
import time as _time
d3 = tempfile.mkdtemp()
probe = FakeProbe()
mon = R.ResourceMonitor({"sample_interval": 1}, probe=probe, clock=clock, data_dir=d3)
S.write_kv(os.path.join(d3, "cost.txt"), {"ready": "0", "cpu_base": "1", "cpu_per_player": "1", "cpu_per_zombie": "1",
                                          "updated": str(int(_time.time()))})
mon.sample({}, force=True)
assert mon.model()["source"] == "config"           # ready=0 -> fallback
S.write_kv(os.path.join(d3, "cost.txt"), {"ready": "1", "cpu_base": "4", "cpu_per_player": "0.5", "cpu_per_zombie": "0.8",
                                          "mem_per_player_kb": "2048", "mem_per_zombie_kb": "512", "r2": "0.06",
                                          "updated": str(int(_time.time()))})
mon.sample({}, force=True)
assert mon.model()["source"] == "config"           # ready=1 from an old console but R² 0.06 -> not used
S.write_kv(os.path.join(d3, "cost.txt"), {"ready": "1", "cpu_base": "4", "cpu_per_player": "0.5", "cpu_per_zombie": "0.8",
                                          "mem_per_player_kb": "2048", "mem_per_zombie_kb": "512", "r2": "0.9",
                                          "updated": str(int(_time.time()))})
mon.sample({}, force=True)
m = mon.model(); print("console model", m["source"], mon.estimate(4, zombies=50))
assert m["source"] == "console"
assert mon.estimate(4, zombies=50) == (150 + 2 * 4 + 0.5 * 50, 4 + 0.5 * 4 + 0.8 * 50)
S.write_kv(os.path.join(d3, "cost.txt"), {"ready": "1", "cpu_base": "4", "cpu_per_player": "0.5", "cpu_per_zombie": "0.8",
                                          "r2": "0.9", "updated": str(int(_time.time()) - 1000)})
mon.sample({}, force=True)
assert mon.model()["source"] == "config"           # too old -> fallback
print("cost model OK")
