"""
Before The Dawn - resource check before a new game server is started.

The supervisor asks ResourceMonitor.check() before it starts a game server. The answer is based on
what the running game servers really use:

  - every sample_interval seconds the free RAM and the CPU load of the machine are read, and the RAM
    (RSS) and CPU of every game server process, together with its player count from the heartbeat
  - from the servers that are in a match, a simple model is fitted:
        RAM = mem_base + mem_per_player * players       CPU = cpu_base + cpu_per_player * players
    (least squares over the last samples; while there are no samples the est_* values from the
    config are used, and with samples from only one player count the per-player value stays at the
    config value and only the base is learned)
  - when the monitoring console (btd_console.py) has measured enough, its cost model in
    btd_data/cost.txt is used for CPU and per-player / per-zombie RAM instead (it also counts the
    zombies, which cost more CPU than the players); see cost_file below
  - a server that is started for N slots is expected to need the model value for N players, so a
    lobby of 4 players with late join turned off reserves much less than an open 64 slot server
  - a running server that has fewer players than slots can still grow; the part it has not used
    yet stays reserved for it

A new server is allowed when, after all of that, at least reserve_mem_mb of RAM and reserve_cpu_pct
of the whole CPU stay free. CPU is given in percent of one core (a server using one full core = 100),
the machine has cores*100.

Measuring: psutil if it is installed, otherwise /proc on Linux. On Windows without psutil only the
machine-wide numbers are read (Win32 API); the use of each server is then taken from the model.
When nothing can be measured the check always says yes (and logs that once).

The supervisor writes the result to btd_data/capacity.txt so other tools (and the safe zones) can see
it; "python3 btd_resources.py --check --slots 32 --data-dir <btd_data>" exits with 1 when a server
of that size would not fit (for an ExecStartPre= in systemd before a new safe zone starts).
"""

import argparse
import collections
import logging
import os
import sys
import time

try:
    import psutil  # optional
except ImportError:  # pragma: no cover - depends on the machine
    psutil = None


RESOURCE_DEFAULTS = {
    "enabled": True,
    # Always keep this much free for the OS, the safe zones, the supervisor and spikes.
    "reserve_mem_mb": 512,
    # Percent of the whole CPU (all cores) that is kept free.
    "reserve_cpu_pct": 15,
    # Starting values for one game server until real ones are measured. CPU in percent of one core.
    "est_mem_base_mb": 150,
    "est_mem_per_player_mb": 8,
    "est_cpu_base_pct": 5,
    "est_cpu_per_player_pct": 3,
    # Learn the values above from the running servers.
    "learn": True,
    # Learned values never go below this share of the config values (one quiet sample must not make
    # the next servers look free).
    "learn_floor": 0.5,
    "sample_interval": 5,
    # The machine CPU load is averaged over this many seconds.
    "cpu_window": 60,
    # Samples kept for learning.
    "max_samples": 300,
    # Cost model written by the monitoring console (btd_console.py): used while it says ready=1 and is
    # younger than cost_max_age seconds. Empty = <data_dir>/cost.txt. Fields: cpu_base, cpu_per_player,
    # cpu_per_zombie (percent of one core), mem_per_player_kb, mem_per_zombie_kb.
    "cost_file": "",
    "cost_max_age": 300,
    "cost_min_r2": 0.5,
    # Zombies of a server when its request does not say (only used with the cost model).
    "default_zombies": 250,
}


# ---------------------------------------------------------------- measuring

class SystemProbe:
    """Reads the numbers from the machine. Tests replace it with a fake."""

    def __init__(self):
        self.cores = os.cpu_count() or 1
        self.clk_tck = 100
        self.page = 4096
        if hasattr(os, "sysconf"):
            try:
                self.clk_tck = os.sysconf("SC_CLK_TCK")
                self.page = os.sysconf("SC_PAGE_SIZE")
            except (ValueError, OSError):
                pass

    def memory(self):
        """(total_mb, available_mb) or None."""
        if psutil is not None:
            m = psutil.virtual_memory()
            return m.total / 1048576.0, m.available / 1048576.0
        try:
            info = {}
            with open("/proc/meminfo", "r") as f:
                for line in f:
                    parts = line.split()
                    if len(parts) >= 2:
                        info[parts[0].rstrip(":")] = int(parts[1]) / 1024.0
            if "MemAvailable" in info:
                return info["MemTotal"], info["MemAvailable"]
            return info["MemTotal"], info.get("MemFree", 0) + info.get("Cached", 0) + info.get("Buffers", 0)
        except (OSError, KeyError, ValueError):
            pass
        return _win_memory()

    def cpu_times(self):
        """(busy_seconds, total_seconds) of the whole machine, or None."""
        if psutil is not None:
            t = psutil.cpu_times()
            total = sum(t)
            idle = t.idle + getattr(t, "iowait", 0)
            return total - idle, total
        try:
            with open("/proc/stat", "r") as f:
                values = [int(v) for v in f.readline().split()[1:]]
            idle = values[3] + (values[4] if len(values) > 4 else 0)
            total = sum(values[:8])
            return (total - idle) / float(self.clk_tck), total / float(self.clk_tck)
        except (OSError, ValueError, IndexError):
            pass
        return _win_cpu_times()

    def process(self, pid):
        """(rss_mb, cpu_seconds) of one process, or None."""
        if not pid:
            return None
        if psutil is not None:
            try:
                p = psutil.Process(pid)
                t = p.cpu_times()
                return p.memory_info().rss / 1048576.0, t.user + t.system
            except Exception:
                return None
        try:
            with open("/proc/%d/stat" % pid, "r") as f:
                stat = f.read()
            # The process name can hold spaces, the fields after ")" are fixed.
            fields = stat[stat.rindex(")") + 2:].split()
            cpu = (int(fields[11]) + int(fields[12])) / float(self.clk_tck)
            with open("/proc/%d/statm" % pid, "r") as f:
                rss = int(f.read().split()[1]) * self.page / 1048576.0
            return rss, cpu
        except (OSError, ValueError, IndexError):
            return None


def _win_memory():
    if os.name != "nt":
        return None
    try:
        import ctypes

        class MEMORYSTATUSEX(ctypes.Structure):
            _fields_ = [("dwLength", ctypes.c_ulong), ("dwMemoryLoad", ctypes.c_ulong),
                        ("ullTotalPhys", ctypes.c_ulonglong), ("ullAvailPhys", ctypes.c_ulonglong),
                        ("ullTotalPageFile", ctypes.c_ulonglong), ("ullAvailPageFile", ctypes.c_ulonglong),
                        ("ullTotalVirtual", ctypes.c_ulonglong), ("ullAvailVirtual", ctypes.c_ulonglong),
                        ("ullAvailExtendedVirtual", ctypes.c_ulonglong)]
        m = MEMORYSTATUSEX()
        m.dwLength = ctypes.sizeof(MEMORYSTATUSEX)
        if not ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(m)):
            return None
        return m.ullTotalPhys / 1048576.0, m.ullAvailPhys / 1048576.0
    except Exception:
        return None


def _win_cpu_times():
    if os.name != "nt":
        return None
    try:
        import ctypes
        from ctypes import wintypes
        idle, kernel, user = wintypes.FILETIME(), wintypes.FILETIME(), wintypes.FILETIME()
        if not ctypes.windll.kernel32.GetSystemTimes(ctypes.byref(idle), ctypes.byref(kernel), ctypes.byref(user)):
            return None
        ft = lambda t: ((t.dwHighDateTime << 32) | t.dwLowDateTime) / 1e7
        total = ft(kernel) + ft(user)   # kernel time includes idle time
        return total - ft(idle), total
    except Exception:
        return None


# ---------------------------------------------------------------- model

def fit_line(points, default_slope):
    """Least squares y = a + b*x over (x, y) points. With one distinct x the slope stays at
    default_slope and only a is fitted. Returns (a, b) or None without points."""
    if not points:
        return None
    n = float(len(points))
    mx = sum(p[0] for p in points) / n
    my = sum(p[1] for p in points) / n
    sxx = sum((p[0] - mx) ** 2 for p in points)
    if sxx < 1e-9:
        b = default_slope
    else:
        b = sum((p[0] - mx) * (p[1] - my) for p in points) / sxx
    b = max(0.0, b)
    a = max(0.0, my - b * mx)
    return a, b


class ServerUse:
    """What one game server uses now, filled in by sample()."""

    def __init__(self):
        self.rss_mb = None
        self.cpu_pct = None
        self.last_cpu = None    # (cpu_seconds, clock)


class ResourceMonitor:
    def __init__(self, cfg=None, probe=None, clock=time.monotonic, log=None, data_dir=None):
        self.cfg = dict(RESOURCE_DEFAULTS)
        self.cfg.update(cfg or {})
        self.cost_file = self.cfg["cost_file"] or (os.path.join(data_dir, "cost.txt") if data_dir else "")
        self.cost = None        # cost.txt values while they are usable
        self.probe = probe or SystemProbe()
        self.clock = clock
        self.log = log or logging.getLogger("btd_resources")
        self.enabled = bool(self.cfg["enabled"])
        self.use = {}           # server_id -> ServerUse
        self.mem = None         # (total_mb, available_mb)
        self.cpu_samples = collections.deque()   # (clock, busy_seconds, total_seconds)
        self.samples = collections.deque(maxlen=int(self.cfg["max_samples"]))  # (players, rss_mb, cpu_pct)
        self.last_sample = None
        self.warned = False

    @property
    def cores(self):
        return getattr(self.probe, "cores", None) or os.cpu_count() or 1

    # ------------------------------------------------------------ sampling

    def sample(self, servers, force=False):
        """servers: {server_id: (pid, players, in_match)}. Reads the numbers every sample_interval."""
        if not self.enabled:
            return
        now = self.clock()
        if not force and self.last_sample is not None and now - self.last_sample < self.cfg["sample_interval"]:
            return
        self.last_sample = now

        self.cost = self.read_cost()
        self.mem = self.probe.memory()
        times = self.probe.cpu_times()
        if times is not None:
            self.cpu_samples.append((now, times[0], times[1]))
            while len(self.cpu_samples) > 2 and now - self.cpu_samples[1][0] >= self.cfg["cpu_window"]:
                self.cpu_samples.popleft()

        for server_id in list(self.use):
            if server_id not in servers:
                del self.use[server_id]
        for server_id, (pid, players, in_match) in servers.items():
            use = self.use.setdefault(server_id, ServerUse())
            measured = self.probe.process(pid)
            if measured is None:
                use.rss_mb = use.cpu_pct = None
                continue
            rss, cpu_seconds = measured
            use.rss_mb = rss
            if use.last_cpu is not None and now > use.last_cpu[1]:
                use.cpu_pct = max(0.0, (cpu_seconds - use.last_cpu[0]) / (now - use.last_cpu[1]) * 100.0)
            use.last_cpu = (cpu_seconds, now)
            if in_match and use.cpu_pct is not None and self.cfg["learn"]:
                self.samples.append((max(0, int(players)), rss, use.cpu_pct))

    def cpu_busy_pct(self):
        """Machine CPU load over the window, in percent of one core (0..cores*100), or None."""
        if len(self.cpu_samples) < 2:
            return None
        first, last = self.cpu_samples[0], self.cpu_samples[-1]
        total = last[2] - first[2]
        if total <= 0:
            return None
        return (last[1] - first[1]) / total * 100.0 * self.cores

    def read_cost(self):
        if not self.cost_file:
            return None
        data = read_capacity(self.cost_file)
        if not data or data.get("ready") != "1":
            return None
        try:
            if float(data.get("r2") or 0) < float(self.cfg["cost_min_r2"]):
                return None     # older consoles said ready=1 even for a fit that explains nothing
        except ValueError:
            return None
        try:
            if time.time() - float(data.get("updated", "0")) > self.cfg["cost_max_age"]:
                return None
            # A fit can come out negative (noise); a cost is never below 0.
            return {"cpu_base": max(0.0, float(data["cpu_base"])),
                    "cpu_per_player": max(0.0, float(data["cpu_per_player"])),
                    "cpu_per_zombie": max(0.0, float(data["cpu_per_zombie"])),
                    "mem_per_player": max(0.0, float(data.get("mem_per_player_kb", 0)) / 1024.0),
                    "mem_per_zombie": max(0.0, float(data.get("mem_per_zombie_kb", 0)) / 1024.0)}
        except (KeyError, ValueError):
            return None

    # ------------------------------------------------------------ estimate

    def model(self):
        c = self.cfg
        mem_base, mem_pp = float(c["est_mem_base_mb"]), float(c["est_mem_per_player_mb"])
        cpu_base, cpu_pp = float(c["est_cpu_base_pct"]), float(c["est_cpu_per_player_pct"])
        learned = False
        if c["learn"] and self.samples:
            floor = float(c["learn_floor"])
            m = fit_line([(p, r) for p, r, _ in self.samples], mem_pp)
            u = fit_line([(p, u) for p, _, u in self.samples], cpu_pp)
            mem_base, mem_pp = max(m[0], mem_base * floor), max(m[1], mem_pp * floor)
            cpu_base, cpu_pp = max(u[0], cpu_base * floor), max(u[1], cpu_pp * floor)
            learned = True
        m = {"mem_base": mem_base, "mem_per_player": mem_pp, "mem_per_zombie": 0.0, "cpu_base": cpu_base,
             "cpu_per_player": cpu_pp, "cpu_per_zombie": 0.0, "learned": learned,
             "samples": len(self.samples), "source": "learned" if learned else "config"}
        if self.cost is not None:
            # The console fits players and zombies separately; the RAM base stays ours (it has none).
            m.update(self.cost)
            m["source"] = "console"
        return m

    def estimate(self, slots, model=None, zombies=None):
        """(ram_mb, cpu_pct) one server with this many slots needs when it is full."""
        m = model or self.model()
        slots = max(1, int(slots))
        if zombies is None:
            zombies = self.cfg["default_zombies"]
        return (m["mem_base"] + m["mem_per_player"] * slots + m["mem_per_zombie"] * zombies,
                m["cpu_base"] + m["cpu_per_player"] * slots + m["cpu_per_zombie"] * zombies)

    def free(self, running):
        """running: {server_id: slots}. Returns (free_mem_mb, free_cpu_pct, model) after the
        reserves and what the running servers may still grow into; None values when unknown."""
        m = self.model()
        free_mem = free_cpu = None
        if self.mem is not None:
            free_mem = self.mem[1] - float(self.cfg["reserve_mem_mb"])
        busy = self.cpu_busy_pct()
        if busy is not None:
            free_cpu = self.cores * 100.0 * (1.0 - float(self.cfg["reserve_cpu_pct"]) / 100.0) - busy
        for server_id, size in running.items():
            slots, zombies = size if isinstance(size, tuple) else (size, None)
            need_mem, need_cpu = self.estimate(slots, m, zombies)
            use = self.use.get(server_id)
            # Not measured (just started, or no per-process numbers): it may still need all of it.
            used_mem = use.rss_mb if use is not None and use.rss_mb is not None else 0.0
            used_cpu = use.cpu_pct if use is not None and use.cpu_pct is not None else 0.0
            if free_mem is not None:
                free_mem -= max(0.0, need_mem - used_mem)
            if free_cpu is not None:
                free_cpu -= max(0.0, need_cpu - used_cpu)
        return free_mem, free_cpu, m

    def check(self, slots, running, zombies=None):
        """Can a server with this many slots start now? running: {server_id: slots or
        (slots, zombies)}. Returns (ok, reason)."""
        if not self.enabled:
            return True, ""
        free_mem, free_cpu, m = self.free(running)
        if free_mem is None and free_cpu is None:
            if not self.warned:
                self.log.warning("can't read the free RAM / CPU of this machine, the resource check is off")
                self.warned = True
            return True, ""
        need_mem, need_cpu = self.estimate(slots, m, zombies)
        if free_mem is not None and need_mem > free_mem:
            return False, "not enough RAM (needs %d MB, %d MB free)" % (need_mem, max(0, free_mem))
        if free_cpu is not None and need_cpu > free_cpu:
            return False, "not enough CPU (needs %d%%, %d%% free)" % (need_cpu, max(0, free_cpu))
        return True, ""

    def max_slots(self, running, limit=64, zombies=None):
        """Largest server (in slots) that fits now, 0 if none."""
        best = 0
        for slots in range(1, limit + 1):
            if self.check(slots, running, zombies)[0]:
                best = slots
            else:
                break
        return best

    def capacity(self, running, limit=64):
        """key=value data for btd_data/capacity.txt."""
        free_mem, free_cpu, m = self.free(running)
        data = {
            "updated": str(int(time.time())),
            "max_slots": str(self.max_slots(running, limit)),
            "mem_per_server_base": "%d" % m["mem_base"],
            "mem_per_player": "%.1f" % m["mem_per_player"],
            "cpu_per_server_base": "%.1f" % m["cpu_base"],
            "cpu_per_player": "%.1f" % m["cpu_per_player"],
            "learned": "1" if m["learned"] else "0",
            "model": m["source"],
            "cpu_per_zombie": "%.2f" % m["cpu_per_zombie"],
        }
        if free_mem is not None:
            data["free_mem_mb"] = "%d" % free_mem
        if free_cpu is not None:
            data["free_cpu_pct"] = "%d" % free_cpu
        return data


# ---------------------------------------------------------------- command line check

def read_capacity(path):
    data = {}
    try:
        with open(path, "r") as f:
            for line in f:
                if "=" in line:
                    k, v = line.rstrip("\r\n").split("=", 1)
                    data[k] = v
    except OSError:
        return None
    return data


def main(argv=None):
    ap = argparse.ArgumentParser(description="Is there room for one more CoD4 server on this machine?")
    ap.add_argument("--check", action="store_true", help="exit 1 when it does not fit")
    ap.add_argument("--slots", type=int, default=16, help="player slots of the new server")
    ap.add_argument("--data-dir", help="btd_data folder; uses the supervisor's capacity.txt when it is fresh")
    ap.add_argument("--max-age", type=int, default=30, help="seconds capacity.txt may be old")
    args = ap.parse_args(argv)

    if args.data_dir:
        cap = read_capacity(os.path.join(args.data_dir, "capacity.txt"))
        if cap and time.time() - int(cap.get("updated", "0")) <= args.max_age:
            fits = int(cap.get("max_slots", "0")) >= args.slots
            print("supervisor: room for a server of up to %s slots" % cap.get("max_slots"))
            return 0 if fits or not args.check else 1

    # No supervisor numbers: measure now, with the default per-server values.
    mon = ResourceMonitor()
    mon.sample({}, force=True)
    time.sleep(1)
    mon.sample({}, force=True)
    ok, reason = mon.check(args.slots, {})
    print("fits" if ok else "does not fit: " + reason)
    return 0 if ok or not args.check else 1


if __name__ == "__main__":
    sys.exit(main())
