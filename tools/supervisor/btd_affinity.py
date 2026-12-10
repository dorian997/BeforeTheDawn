"""
Before The Dawn - pin game servers to CPU cores.

A CoD4 server runs the game on one thread, so it uses at most one core. Pinning each server to its
own core keeps busy servers from fighting over the same core and keeps one core free for the safe
zone / system, if you want that.

supervisor.json:
  "cpu_affinity": {
    "mode": "auto",        # auto (default) = emptiest allowed core | fixed = round robin | off
    "cores": [],           # cores game servers may use, [] = all cores
    "reserve": [0],        # cores never given to game servers, default: core 0 if 3+ cores
    "max_per_core": 2,     # with auto: match servers per core (0 = no limit); extra matches queue
    "lobby_cores": [1],    # cores for lobby/safe zone servers (default: first allowed core)
    "lobby_per_core": 5,   # lobby servers per core, they are light (4-6 share one core)
    "types": {},           # override the type ("lobby"/"match") per request name or server id
    "servers": {"lobby3": 2, "g27961": 3},   # optional fixed core per request name or server id
    "core_reserve_pct": 10 # with auto: a core is full when its servers' estimated CPU would pass
                           # 100 - this (percent of that one core)
  }

"Estimated CPU" is the resource check's estimate for a full server (btd_resources.py), so a core
is filled with as many servers as it can carry, and a new match waits in the queue when no allowed
core has room.

Setting the affinity: os.sched_setaffinity on Linux (standard library), psutil if installed, and
SetProcessAffinityMask through ctypes on Windows. The safe zone is not started by the supervisor;
pin it in its start script: Windows "start /affinity 1 cod4x18_dedrun.exe ..." (mask, 1 = core 0),
Linux systemd "CPUAffinity=0" in btd-lobby@.service or "taskset -c 0 ./start_lobby.sh".
"""

import logging
import os

try:
    import psutil  # optional
except ImportError:  # pragma: no cover
    psutil = None

AFFINITY_DEFAULTS = {
    "mode": "auto",
    "cores": [],
    "reserve": None,         # None = keep core 0 free when the host has 3+ cores, else nothing
    "max_per_core": 2,       # match servers per core in auto mode, 0 = no limit
    "lobby_cores": None,     # cores for lobby (safe zone) servers, None = first allowed core
                             # (only when other cores remain for matches)
    "lobby_per_core": 5,     # lobby servers per core (they are light), 0 = no limit
    "types": {},             # {"z28961": "match", "lobby3": "lobby"}: override the server type
    "core_reserve_pct": 10,
    "servers": {},           # {"lobby3": 2, "g27961": 3}: fixed core for a request name or server id
}

log = logging.getLogger("btd_affinity")


def core_count():
    return os.cpu_count() or 1


def usable_cores():
    """Cores this process may run on (respects cpuset/taskset restrictions where the OS tells us)."""
    if hasattr(os, "sched_getaffinity"):
        try:
            return sorted(os.sched_getaffinity(0))
        except OSError:
            pass
    return list(range(core_count()))


def set_affinity(process, cores):
    """Pins a subprocess.Popen (or anything with .pid) to the given cores. True if it worked."""
    cores = sorted(set(int(c) for c in cores))
    if not cores:
        return False
    pid = getattr(process, "pid", None)
    if not pid:
        return False
    if hasattr(os, "sched_setaffinity"):
        try:
            os.sched_setaffinity(pid, cores)
            return True
        except OSError as e:
            log.warning("could not pin pid %s to cores %s: %s", pid, cores, e)
            return False
    if psutil is not None:
        try:
            psutil.Process(pid).cpu_affinity(cores)
            return True
        except Exception as e:
            log.warning("could not pin pid %s to cores %s: %s", pid, cores, e)
            return False
    if os.name == "nt":
        try:
            import ctypes
            mask = 0
            for c in cores:
                mask |= 1 << c
            handle = getattr(process, "_handle", None)
            if handle is None:
                return False
            from ctypes import wintypes
            fn = ctypes.windll.kernel32.SetProcessAffinityMask
            fn.argtypes = [wintypes.HANDLE, ctypes.c_size_t]
            fn.restype = wintypes.BOOL
            ok = bool(fn(int(handle), mask))
            if not ok:
                log.warning("could not pin pid %s to cores %s: error %s", pid, cores, ctypes.GetLastError())
            return ok
        except Exception as e:
            log.warning("could not pin pid %s to cores %s: %s", pid, cores, e)
    return False


class CorePlanner:
    """Chooses a core for each new game server."""

    def __init__(self, cfg=None, cores=None):
        self.cfg = dict(AFFINITY_DEFAULTS)
        self.cfg.update(cfg or {})
        self.mode = str(self.cfg["mode"]).lower()
        if self.mode not in ("auto", "fixed"):
            self.mode = "off"
        total = cores or core_count()
        usable = set(range(total)) if cores else set(usable_cores())
        reserve = self.cfg["reserve"]
        if reserve is None:
            reserve = [0] if len(usable) >= 3 else []
        reserve = set(int(c) for c in reserve)
        try:
            wanted = [int(c) for c in self.cfg["cores"]] or sorted(usable)
        except (TypeError, ValueError):
            log.warning("cpu_affinity: bad 'cores' value, using all cores")
            wanted = sorted(usable)
        self.allowed = [c for c in wanted if c in usable and c not in reserve]
        if self.mode != "off" and (not self.allowed or len(usable) < 2):
            log.warning("cpu_affinity: nothing to pin to (cores %s, reserve %s), affinity is off",
                        sorted(usable), sorted(reserve))
            self.mode = "off"
        self.next_index = 0
        try:
            lobby = self.cfg["lobby_cores"]
            lobby = [int(c) for c in lobby] if lobby is not None else None
        except (TypeError, ValueError):
            log.warning("cpu_affinity: bad 'lobby_cores', using default")
            lobby = None
        if lobby is None:
            lobby = self.allowed[:1] if len(self.allowed) >= 2 else []
        self.lobby_cores = [c for c in lobby if c in self.allowed]
        self.match_cores = [c for c in self.allowed if c not in self.lobby_cores] or list(self.allowed)
        if not self.lobby_cores:
            self.lobby_cores = list(self.allowed)
        self.types = {str(k): str(v).lower() for k, v in (self.cfg["types"] or {}).items()}
        self.fixed = {}
        for key, core in (self.cfg["servers"] or {}).items():
            try:
                core = int(core)
            except (TypeError, ValueError):
                core = -1
            if core in usable:
                self.fixed[str(key)] = core
            else:
                log.warning("cpu_affinity: server %r wants core %r which is not available, using auto", key, core)

    def kind(self, default, *keys):
        """"lobby" or "match" for a server: configured type, else the default for how it was started."""
        for key in keys:
            if key is not None and self.types.get(str(key)) in ("lobby", "match"):
                return self.types[str(key)]
        return default

    def assigned(self, *keys):
        """Core configured by hand for a request name or server id, or None."""
        if not self.enabled:
            return None
        for key in keys:
            if key is not None and str(key) in self.fixed:
                return self.fixed[str(key)]
        return None

    @property
    def enabled(self):
        return self.mode in ("auto", "fixed")

    def capacity(self):
        return 100.0 - float(self.cfg["core_reserve_pct"])

    def loads(self, placed):
        """placed: list of (core, estimated cpu %). Returns {core: estimated cpu %}."""
        load = {c: 0.0 for c in self.allowed}
        for core, cpu in placed:
            if core in load:
                load[core] += cpu
        return load

    def choose(self, need_cpu, placed, kind="match"):
        """Core for a server that needs need_cpu % of one core, or None when no core has room
        (only in auto mode). placed: (core, estimated cpu %) of the running servers."""
        if not self.enabled:
            return None
        if self.mode == "fixed":
            cores = self.lobby_cores if kind == "lobby" else self.match_cores
            core = cores[self.next_index % len(cores)]
            self.next_index += 1
            return core
        load = self.loads(placed)
        cores = self.lobby_cores if kind == "lobby" else self.match_cores
        count = {c: 0 for c in self.allowed}
        for core, _cpu in placed:
            if core in count:
                count[core] += 1
        limit = int(self.cfg["lobby_per_core" if kind == "lobby" else "max_per_core"] or 0)
        # spread evenly: fewest servers first, then lowest estimated load, then lowest number
        for core in sorted(cores, key=lambda c: (count[c], load[c], c)):
            if limit and count[core] >= limit:
                continue
            if kind != "lobby" and load[core] + need_cpu > self.capacity():
                continue
            return core
        return None
