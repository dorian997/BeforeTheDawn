"""
Before The Dawn - optional performance monitoring for the web console.

Answers "can this CPU carry more game servers?". Everything here is OFF by default and does nothing
while it is off: no /proc reads, no history, no rcon, and the GSC frame probe is switched off too.

When it is on (every 2 s, the console's sample interval):
  * load of every CPU core, from /proc/stat (psutil when installed)
  * VPS steal time per core and in total (the hypervisor took the CPU away from this VM)
  * for every game server / safe zone: CPU as % of one core, the core it ran on right now
    (/proc/<pid>/stat) and the cores it is allowed to use (affinity, set by btd_affinity.py)
  * getstatus latency, players and zombies per server, so graphs can be laid over each other
  * optional: real frame times from the game itself. The mod already has btd_general/_perflog.gsc;
    with "frame_probe" the console turns it on over rcon (set btd_perflog <s>) and reads avg/max frame
    time, % of frames over 50 ms and fps from the server heartbeat. When monitoring is switched off the
    probe is switched off again (the GSC loop then only wakes up every 2 s).

Switch: "console": {"perfmon": {"enabled": false}} in supervisor.json is the start state; the Admin tab
of the web console toggles it live and remembers the choice in btd_data/perfmon.json (that file wins
over the config until it is deleted).

History is kept in memory only (history_minutes, default 60), nothing is written to disk.
"""

import collections
import json
import logging
import os
import sys
import threading
import time

try:
    import psutil  # optional
except ImportError:  # pragma: no cover - depends on the host
    psutil = None

IS_LINUX = sys.platform.startswith("linux")
_CLK_TCK = os.sysconf("SC_CLK_TCK") if hasattr(os, "sysconf") else 100

PERFMON_DEFAULTS = {
    "enabled": False,           # start state; the console's admin toggle (btd_data/perfmon.json) overrides it
    "history_minutes": 60,      # how much history the graphs can show (kept in memory)
    "frame_probe": True,        # while on, also enable the GSC frame-time probe (needs an rcon password)
    "probe_seconds": 5,         # length of one frame-probe window (btd_perflog value)
    "rcon_password": "",        # "" = use console.admin.rcon_password
    "steal_warn": 5.0,          # % of CPU stolen by the hypervisor that is shown as a warning
    "max_points": 600,          # points per graph the page receives (older data is averaged)
}

log = logging.getLogger("btd_perfmon")


# =============================================================================== OS readers

def parse_proc_stat(text):
    """Per core [(busy, total, steal, iowait)] in clock ticks from the text of /proc/stat.
    busy = everything except idle, iowait and steal (steal is reported on its own). The guest
    columns are left out because the kernel already counts them in user."""
    cores = []
    for line in text.splitlines():
        if not line.startswith("cpu") or not line[3:4].isdigit():
            continue
        f = [int(x) for x in line.split()[1:]]
        f += [0] * (8 - len(f))
        user, nice, system, idle, iowait, irq, softirq, steal = f[:8]
        total = user + nice + system + idle + iowait + irq + softirq + steal
        cores.append((total - idle - iowait - steal, total, steal, iowait))
    return cores


def read_cores():
    """Per core counters [(busy, total, steal, iowait)], or None if this host can't tell."""
    if IS_LINUX:
        try:
            with open("/proc/stat", "r") as f:
                cores = parse_proc_stat(f.read())
            if cores:
                return cores
        except (OSError, ValueError):
            pass
    if psutil is not None:
        try:
            out = []
            for t in psutil.cpu_times(percpu=True):
                steal, iowait = getattr(t, "steal", 0), getattr(t, "iowait", 0)
                total = sum(t)
                out.append((total - t.idle - iowait - steal, total, steal, iowait))
            return out
        except Exception:
            return None
    return None


def core_percent(prev, cur):
    """Per core [(load %, steal %, iowait %)] between two read_cores() results."""
    out = []
    for a, b in zip(prev, cur):
        d = b[1] - a[1]
        if d <= 0:
            out.append((0.0, 0.0, 0.0))
            continue
        clamp = lambda v: max(0.0, min(100.0, v * 100.0 / d))
        out.append((clamp(b[0] - a[0]), clamp(b[2] - a[2]), clamp(b[3] - a[3])))
    return out


def proc_core(pid):
    """The core the process ran on last (field 39 of /proc/<pid>/stat), or None."""
    if pid is None:
        return None
    if IS_LINUX:
        try:
            with open("/proc/%d/stat" % pid, "r") as f:
                stat = f.read()
            return int(stat[stat.rindex(")") + 2:].split()[36])
        except (OSError, ValueError, IndexError):
            return None
    if psutil is not None:
        try:
            return psutil.Process(pid).cpu_num()
        except Exception:
            return None
    return None


def proc_affinity(pid):
    """Sorted list of the cores the process may run on, or None."""
    if pid is None:
        return None
    try:
        if hasattr(os, "sched_getaffinity"):
            return sorted(os.sched_getaffinity(pid))
        if psutil is not None:
            return sorted(psutil.Process(pid).cpu_affinity())
    except Exception:
        pass
    return None


def cores_label(cores):
    """[0,1,2,5] -> "0-2,5"."""
    if not cores:
        return ""
    out, start, prev = [], cores[0], cores[0]
    for c in list(cores[1:]) + [None]:
        if c is not None and c == prev + 1:
            prev = c
            continue
        out.append(str(start) if start == prev else "%d-%d" % (start, prev))
        start = prev = c
    return ",".join(out)


# =============================================================================== history

MAX_KEYS = ("ms", "f")      # per server values where the worst sample in a bucket is what matters


def merge_points(points):
    """Averages a bucket of history points into one (CPU, steal), keeping the worst latency/frame time."""
    if len(points) == 1:
        return points[0]
    n = len(points)
    out = {"t": points[-1]["t"], "players": points[-1]["players"]}
    for key in ("load", "steal_t", "iow"):
        vals = [p[key] for p in points if p.get(key) is not None]
        out[key] = round(sum(vals) / len(vals), 1) if vals else None
    for key in ("cores", "steal"):
        width = max(len(p[key]) for p in points)
        out[key] = [round(sum(p[key][i] for p in points if i < len(p[key])) /
                          max(1, sum(1 for p in points if i < len(p[key]))), 1) for i in range(width)]
    srv = {}
    for p in points:
        for sid, v in p["srv"].items():
            srv.setdefault(sid, []).append(v)
    out["srv"] = {}
    for sid, vs in srv.items():
        cs = [v["c"] for v in vs if v.get("c") is not None]
        m = {"c": round(sum(cs) / len(cs), 1) if cs else None, "k": vs[-1].get("k"),
             "p": vs[-1].get("p"), "z": vs[-1].get("z")}
        for key in MAX_KEYS:
            xs = [v[key] for v in vs if v.get(key) is not None]
            m[key] = max(xs) if xs else None
        out["srv"][sid] = m
    return out


def downsample(points, max_points):
    if len(points) <= max_points:
        return list(points)
    step = len(points) / float(max_points)
    out, i = [], 0.0
    while int(i) < len(points):
        j = min(len(points), max(int(i) + 1, int(i + step)))
        out.append(merge_points(points[int(i):j]))
        i += step
    return out


# =============================================================================== the monitor

class PerfMon:
    def __init__(self, console):
        self.console = console
        cfg = dict(PERFMON_DEFAULTS)
        cfg.update(console.cfg.get("perfmon") or {})
        self.cfg = cfg
        self.lock = threading.Lock()
        self.enabled = bool(cfg["enabled"])
        self.source = "config"
        self.history = collections.deque()
        self.prev_cores = None
        self.probe_applied = {}     # server id -> (pid, time) the probe was switched on for
        self.probe_state = ""       # short text for the page
        self.cores_seen = 0
        self._probing = False
        self._load_state()

    # --------------------------------------------------------------- switch

    def state_path(self):
        return os.path.join(self.console.sup.cfg["data_dir"], "perfmon.json")

    def _load_state(self):
        try:
            with open(self.state_path(), encoding="utf-8") as f:
                self.enabled = bool(json.load(f).get("enabled"))
            self.source = "admin"
        except (OSError, ValueError, AttributeError):
            pass

    def set_enabled(self, on, who=""):
        """Switches monitoring on or off (admin toggle) and remembers the choice."""
        on = bool(on)
        path = self.state_path()
        try:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            tmp = path + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump({"enabled": on, "by": who, "at": int(time.time())}, f)
            os.replace(tmp, path)
        except OSError as e:
            log.warning("perfmon: could not save the setting: %s", e)
        was, self.enabled, self.source = self.enabled, on, "admin"
        if was and not on:
            self._reset()
            self._probe_off()
        log.info("perfmon: %s by %s", "ON" if on else "OFF", who or "?")
        return on

    def _reset(self):
        with self.lock:
            self.history.clear()
        self.prev_cores = None

    # --------------------------------------------------------------- frame probe (GSC)

    def rcon_password(self):
        return self.cfg.get("rcon_password") or ((self.console.cfg.get("admin") or {}).get("rcon_password") or "")

    def frame(self, status):
        """Frame statistics out of a game server heartbeat, or None (monitoring off, probe off, stale)."""
        if not self.enabled or "frame_max" not in status:
            return None
        try:
            if time.time() - int(status.get("updated", 0)) > 30:
                return None
            return {"avg": int(status["frame_avg"]), "max": int(status["frame_max"]),
                    "over": int(status["frame_over"]), "fps": int(status["frame_fps"]),
                    "rfps": int(status.get("frame_rfps", -1))}
        except (ValueError, KeyError):
            return None

    def _rcon_all(self, targets, value):
        import btd_modtools
        pw = self.rcon_password()
        for host, port in targets:
            try:
                btd_modtools.rcon(host, port, pw, "set btd_perflog %d" % value)
            except (btd_modtools.RconError, OSError) as e:
                log.debug("perfmon: rcon %s:%s: %s", host, port, e)

    def _probe_apply(self, games, now):
        """Switches the frame probe on for game servers that don't have it yet (new process = new probe)."""
        if self._probing or not self.cfg["frame_probe"] or not self.rcon_password():
            if self.cfg["frame_probe"] and not self.rcon_password():
                self.probe_state = "frame probe treba rcon lozinku (console.admin.rcon_password)"
            return
        host = self.console.cfg["query_host"]
        todo = []
        for g in games:
            pid = (g.get("process") or {}).get("pid")
            if pid is None or g.get("state") == "starting":
                continue
            seen = self.probe_applied.get(g["id"])
            if seen and seen[0] == pid:
                continue
            self.probe_applied[g["id"]] = (pid, now)
            todo.append((host, g["port"]))
        if not todo:
            return
        self.probe_state = "frame probe uključen"
        self._probing = True

        def work():
            try:
                self._rcon_all(todo, int(self.cfg["probe_seconds"]))
            finally:
                self._probing = False
        threading.Thread(target=work, name="btd-perfmon-probe", daemon=True).start()

    def _probe_off(self):
        host = self.console.cfg["query_host"]
        targets = []
        for g in (self.console.get_snapshot().get("games") or []):
            if g["id"] in self.probe_applied:
                targets.append((host, g["port"]))
        self.probe_applied.clear()
        self.probe_state = ""
        if targets and self.rcon_password():
            threading.Thread(target=self._rcon_all, args=(targets, 0), name="btd-perfmon-probe-off", daemon=True).start()

    # --------------------------------------------------------------- sampling

    def sample(self, now, games, zones, players_total):
        """Called by the console after every collect. Does nothing while monitoring is off. Adds
        "core" and "affinity" to every game server / zone entry."""
        if not self.enabled:
            return
        cur = read_cores()
        point = {"t": int(now), "players": players_total, "cores": [], "steal": [],
                 "load": None, "steal_t": None, "iow": None, "srv": {}}
        if cur is not None:
            self.cores_seen = len(cur)
            if self.prev_cores is not None and len(self.prev_cores) == len(cur):
                pc = core_percent(self.prev_cores, cur)
                point["cores"] = [round(c[0], 1) for c in pc]
                point["steal"] = [round(c[1], 1) for c in pc]
                if pc:
                    point["load"] = round(sum(c[0] for c in pc) / len(pc), 1)
                    point["steal_t"] = round(sum(c[1] for c in pc) / len(pc), 1)
                    point["iow"] = round(sum(c[2] for c in pc) / len(pc), 1)
            self.prev_cores = cur
        cores = self.console.cpu.cores
        for g in games:
            pid = (g.get("process") or {}).get("pid")
            g["core"] = proc_core(pid)
            g["affinity"] = proc_affinity(pid)
        for z in zones:
            pid = (z.get("process") or {}).get("pid")
            z["core"] = proc_core(pid)
            z["affinity"] = proc_affinity(pid)
        for sid, e, kind in ([(g["id"], g, "g") for g in games] + [(z["name"], z, "z") for z in zones]):
            proc = e.get("process") or {}
            cpu = proc.get("cpu")
            fr = e.get("frame") or {}
            ms = e.get("ping_ms")
            point["srv"][sid] = {
                "c": round(cpu * cores, 1) if cpu is not None else None,     # % of ONE core
                "k": e.get("core"),
                "ms": ms if ms is not None else (-1 if e.get("online", True) and proc.get("pid") else None),
                "p": e.get("players"), "z": e.get("zombies"), "f": fr.get("max")}
        if point["cores"]:
            with self.lock:
                self.history.append(point)
                limit = int(float(self.cfg["history_minutes"]) * 60 / max(0.5, float(self.console.cfg["interval"])))
                while len(self.history) > max(10, limit):
                    self.history.popleft()
        if self.cfg["frame_probe"]:
            self._probe_apply(games, now)

    # --------------------------------------------------------------- output

    def summary(self):
        """Small block for /api/status."""
        return {"enabled": self.enabled, "source": self.source, "frame_probe": bool(self.cfg["frame_probe"]),
                "probe": self.probe_state, "cores": self.cores_seen or self.console.cpu.cores,
                "steal_warn": self.cfg["steal_warn"], "history_minutes": self.cfg["history_minutes"]}

    def payload(self, window=600):
        """For /api/perf: the last `window` seconds, thinned to max_points."""
        out = self.summary()
        if not self.enabled:
            return out
        window = max(30, min(int(window), int(float(self.cfg["history_minutes"]) * 60)))
        with self.lock:
            pts = list(self.history)
        if pts:
            cut = pts[-1]["t"] - window
            pts = [p for p in pts if p["t"] >= cut]
        out["points"] = downsample(pts, int(self.cfg["max_points"]))
        out["window"] = window
        out["hitches"] = [{"t": e["t"], "server": e["server"], "ms": e.get("ms"), "level": e.get("level")}
                          for e in list(self.console.hitch_events) if pts and e["t"] >= pts[0]["t"]]
        return out
