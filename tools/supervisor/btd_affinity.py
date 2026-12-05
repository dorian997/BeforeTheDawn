"""
Before The Dawn - pin game servers to CPU cores.

A CoD4 server runs the game on one thread, so it uses at most one core. Pinning each server to its
own core keeps busy servers from fighting over the same core and keeps one core free for the safe
zone / system, if you want that.

supervisor.json:
  "cpu_affinity": {
    "mode": "auto",        # off (default) | auto = least loaded allowed core | fixed = round robin
    "cores": [],           # cores game servers may use, [] = all cores
    "reserve": [0],        # cores never given to game servers (e.g. the safe zone's core)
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
    "mode": "off",
    "cores": [],
    "reserve": [],
    "core_reserve_pct": 10,
}

log = logging.getLogger("btd_affinity")


def core_count():
    return os.cpu_count() or 1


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
        total = cores or core_count()
        allowed = [int(c) for c in self.cfg["cores"]] or list(range(total))
        reserve = set(int(c) for c in self.cfg["reserve"])
        self.allowed = [c for c in allowed if 0 <= c < total and c not in reserve]
        if self.mode != "off" and not self.allowed:
            log.warning("cpu_affinity: no core left after 'reserve', affinity is off")
            self.mode = "off"
        self.next_index = 0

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

    def choose(self, need_cpu, placed):
        """Core for a server that needs need_cpu % of one core, or None when no core has room
        (only in auto mode). placed: (core, estimated cpu %) of the running servers."""
        if not self.enabled:
            return None
        if self.mode == "fixed":
            core = self.allowed[self.next_index % len(self.allowed)]
            self.next_index += 1
            return core
        load = self.loads(placed)
        core = min(self.allowed, key=lambda c: (load[c], c))
        if load[core] + need_cpu > self.capacity():
            return None
        return core
