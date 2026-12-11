#!/usr/bin/env python3
"""
Before The Dawn - monitoring console.

A small read-only web page, served by the supervisor, that shows what runs on this host:
the machine (CPU, RAM, network, disk), the supervisor itself, the safe zone(s), every game
server, open lobbies and running matches. It refreshes every 2 seconds.

Enable it in supervisor.json:

  "console": {
      "port": 8090,                 HTTP port of the page
      "bind": "127.0.0.1",          127.0.0.1 = only this machine (default). Any other address
                                    needs a password, otherwise the console does not start.
      "user": "admin",              HTTP Basic auth user (only used with a password)
      "password": "",               "" = no password (allowed only on 127.0.0.1 / localhost)
      "zones": [                    safe zones to watch; the supervisor does not start them
          {"name": "Safe zone", "host": "127.0.0.1", "port": 28960}
      ],
      "query_host": "127.0.0.1",    address used to query the game servers (UDP getstatus)
      "interval": 2                 seconds between samples
  }

Where the numbers come from:
  - game servers: the supervisor's own list (PID, uptime, heartbeat) and btd_data/servers/<id>.txt
  - lobbies: btd_data/requests/ and btd_data/assign/ (read only, nothing is deleted)
  - map, player names and ping: the CoD4 "getstatus" UDP query, for game servers and safe zones
  - CPU / RAM: psutil if it is installed, otherwise /proc on Linux and the Win32 API on Windows
  - network: psutil, or /proc/net/dev on Linux (without psutil, Windows shows no network numbers)
  - the safe zone process is found by "net_port <port>" in its command line (Linux, or psutil),
    on Windows without psutil by the owner of its UDP port (GetExtendedUdpTable)

Cost per zombie / per player (estimate):
  Each game server reports how many zombies are alive (heartbeat "zombies="). Every sample the
  console stores (CPU of that server process, zombies, players) and fits
      cpu = base + per_zombie * zombies + per_player * players
  by least squares over all game servers on this host (same build, same machine). CPU is in % of
  ONE core, because a CoD4 server runs its game frame on one core. RAM is fitted the same way.
  The result is written to btd_data/cost.txt so the safe zone can use it for admission control:
      cpu_base, cpu_per_zombie, cpu_per_player   % of one core
      mem_per_zombie_kb, mem_per_player_kb       resident memory
      max_zombies                                zombies one server can carry with cost_players
                                                 players before it reaches cost_cpu_target % of a core
      samples, r2, ready (1 only with enough varied samples, R² >= cost_min_r2 and no negative
      cost), cores, updated
  Settings (console section): "cost_min_samples": 60, "cost_cpu_target": 70, "cost_players": 4,
  "cost_samples": 5000 (oldest dropped first).

Endpoints:  /            the page
            /api/status  the same data as JSON
Only the Python standard library is required.
"""

import base64
import collections
import hmac
import json
import logging
import os
import re
import select
import shutil
import socket
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse

import btd_mapview
import btd_modtools
import btd_perfmon
import btd_playerlog

try:
    import psutil  # optional
except ImportError:  # pragma: no cover - depends on the host
    psutil = None

IS_WINDOWS = os.name == "nt"
IS_LINUX = sys.platform.startswith("linux")

CONSOLE_DEFAULTS = {
    "port": 8090,
    "bind": "127.0.0.1",
    "user": "admin",
    "password": "",
    "zones": [{"name": "Safe zone", "host": "127.0.0.1", "port": 28960}],
    "query_host": "127.0.0.1",
    "interval": 2.0,
    "history": 300,     # samples kept for the graphs (300 x 2 s = 10 minutes)
    "log_lines": 100,
    "cost_samples": 5000,
    "cost_min_samples": 60,
    "cost_min_r2": 0.5,         # the fit must explain at least half of the CPU changes
    "cost_min_zombie_range": 20,    # zombie counts must have varied this much
    "cost_cpu_target": 70.0,
    "cost_players": 4,
    "hitch_warn_ms": 30,        # a getstatus reply slower than this counts as a hitch (orange)
    "hitch_crit_ms": 100,       # ... slower than this, or no reply at all, is a bad hitch (red)
    "hitch_window": 60,         # seconds the worst reply time is kept for the colour
    "hitch_cooldown": 5,        # seconds between two logged events of the same server (keeps logging cheap)
    "hitch_log_lines": 8,       # lines of the game log (log_files.games_mp) attached to an event, 0 = none
    "hitch_events": 300,        # events kept in memory (and in btd_data/hitches.jsonl, trimmed at 2 MB)
    "playerlog": {},    # always-on player count history (see btd_playerlog.py): enabled, interval, keep_days
    "perfmon": {},      # optional performance monitoring, OFF by default (see btd_perfmon.py, docs/monitoring-console.md)
    "maps_cache": "",   # GameBanana cache folder for the Mape tab; "" = tools/gamebanana_cache
}

LOCAL_BINDS = ("127.0.0.1", "localhost", "::1")

log = logging.getLogger("btd_console")


# =============================================================================== log buffer

class RingLogHandler(logging.Handler):
    """Keeps the last N log lines for the page."""

    def __init__(self, size):
        super().__init__()
        self.lines = collections.deque(maxlen=size)
        self.setFormatter(logging.Formatter("%(asctime)s %(levelname)s %(message)s", "%Y-%m-%d %H:%M:%S"))

    def emit(self, record):
        try:
            self.lines.append(self.format(record))
        except Exception:  # never break logging
            pass


# =============================================================================== OS: Windows

if IS_WINDOWS:  # pragma: no cover - tested on Windows only
    import ctypes
    from ctypes import wintypes

    _k32 = ctypes.WinDLL("kernel32", use_last_error=True)

    class _FILETIME(ctypes.Structure):
        _fields_ = [("lo", wintypes.DWORD), ("hi", wintypes.DWORD)]

    class _PMC(ctypes.Structure):
        _fields_ = [("cb", wintypes.DWORD), ("PageFaultCount", wintypes.DWORD),
                    ("PeakWorkingSetSize", ctypes.c_size_t), ("WorkingSetSize", ctypes.c_size_t),
                    ("QuotaPeakPagedPoolUsage", ctypes.c_size_t), ("QuotaPagedPoolUsage", ctypes.c_size_t),
                    ("QuotaPeakNonPagedPoolUsage", ctypes.c_size_t), ("QuotaNonPagedPoolUsage", ctypes.c_size_t),
                    ("PagefileUsage", ctypes.c_size_t), ("PeakPagefileUsage", ctypes.c_size_t)]

    class _MEMSTATUS(ctypes.Structure):
        _fields_ = [("dwLength", wintypes.DWORD), ("dwMemoryLoad", wintypes.DWORD),
                    ("ullTotalPhys", ctypes.c_uint64), ("ullAvailPhys", ctypes.c_uint64),
                    ("ullTotalPageFile", ctypes.c_uint64), ("ullAvailPageFile", ctypes.c_uint64),
                    ("ullTotalVirtual", ctypes.c_uint64), ("ullAvailVirtual", ctypes.c_uint64),
                    ("ullAvailExtendedVirtual", ctypes.c_uint64)]

    _k32.OpenProcess.restype = wintypes.HANDLE
    _k32.GetTickCount64.restype = ctypes.c_uint64

    def _ft(ft):
        return ((ft.hi << 32) | ft.lo) / 1e7  # 100 ns units -> seconds

    def win_proc_times(pid):
        """(cpu seconds, rss bytes) or None."""
        h = _k32.OpenProcess(0x1000, False, pid)  # PROCESS_QUERY_LIMITED_INFORMATION
        if not h:
            return None
        try:
            c, e, k, u = _FILETIME(), _FILETIME(), _FILETIME(), _FILETIME()
            if not _k32.GetProcessTimes(h, ctypes.byref(c), ctypes.byref(e), ctypes.byref(k), ctypes.byref(u)):
                return None
            pmc = _PMC()
            pmc.cb = ctypes.sizeof(_PMC)
            rss = None
            if _k32.K32GetProcessMemoryInfo(h, ctypes.byref(pmc), pmc.cb):
                rss = pmc.WorkingSetSize
            return _ft(k) + _ft(u), rss
        finally:
            _k32.CloseHandle(h)

    def win_system_times():
        idle, kern, user = _FILETIME(), _FILETIME(), _FILETIME()
        if not _k32.GetSystemTimes(ctypes.byref(idle), ctypes.byref(kern), ctypes.byref(user)):
            return None
        total = _ft(kern) + _ft(user)  # kernel time includes idle time
        return total - _ft(idle), total

    def win_memory():
        m = _MEMSTATUS()
        m.dwLength = ctypes.sizeof(_MEMSTATUS)
        if not _k32.GlobalMemoryStatusEx(ctypes.byref(m)):
            return None
        return m.ullTotalPhys, m.ullTotalPhys - m.ullAvailPhys

    def win_uptime():
        return _k32.GetTickCount64() / 1000.0


# =============================================================================== OS: generic

_CLK_TCK = os.sysconf("SC_CLK_TCK") if IS_LINUX else 100
_PAGE = os.sysconf("SC_PAGE_SIZE") if IS_LINUX else 4096


def proc_times(pid):
    """Returns (cpu seconds used so far, rss bytes) for a process, or None if it can't be read."""
    if pid is None:
        return None
    if psutil is not None:
        try:
            p = psutil.Process(pid)
            t = p.cpu_times()
            return t.user + t.system, p.memory_info().rss
        except Exception:
            return None
    if IS_LINUX:
        try:
            with open("/proc/%d/stat" % pid, "r") as f:
                stat = f.read()
            # the process name (field 2) may contain spaces; fields after ")" are fixed
            fields = stat[stat.rindex(")") + 2:].split()
            cpu = (int(fields[11]) + int(fields[12])) / _CLK_TCK   # utime, stime
            with open("/proc/%d/statm" % pid, "r") as f:
                rss = int(f.read().split()[1]) * _PAGE
            return cpu, rss
        except (OSError, ValueError, IndexError):
            return None
    if IS_WINDOWS:
        return win_proc_times(pid)
    return None


def system_cpu_times():
    """(busy seconds, total seconds) since boot, summed over all cores."""
    if psutil is not None:
        t = psutil.cpu_times()
        total = sum(t)
        idle = t.idle + getattr(t, "iowait", 0)
        return total - idle, total
    if IS_LINUX:
        try:
            with open("/proc/stat", "r") as f:
                parts = [int(x) for x in f.readline().split()[1:]]
            idle = parts[3] + (parts[4] if len(parts) > 4 else 0)
            total = sum(parts[:8])
            return (total - idle) / _CLK_TCK, total / _CLK_TCK
        except (OSError, ValueError):
            return None
    if IS_WINDOWS:
        return win_system_times()
    return None


def system_memory():
    """(total bytes, used bytes) or None."""
    if psutil is not None:
        m = psutil.virtual_memory()
        return m.total, m.total - m.available
    if IS_LINUX:
        try:
            info = {}
            with open("/proc/meminfo", "r") as f:
                for line in f:
                    key, value = line.split(":", 1)
                    info[key] = int(value.split()[0]) * 1024
            return info["MemTotal"], info["MemTotal"] - info.get("MemAvailable", info.get("MemFree", 0))
        except (OSError, ValueError, KeyError):
            return None
    if IS_WINDOWS:
        return win_memory()
    return None


def system_net_bytes():
    """(received bytes, sent bytes) over all interfaces except loopback, or None."""
    if psutil is not None:
        total_in = total_out = 0
        for name, c in psutil.net_io_counters(pernic=True).items():
            if name == "lo" or name.lower().startswith("loopback"):
                continue
            total_in += c.bytes_recv
            total_out += c.bytes_sent
        return total_in, total_out
    if IS_LINUX:
        try:
            total_in = total_out = 0
            with open("/proc/net/dev", "r") as f:
                for line in f.readlines()[2:]:
                    name, data = line.split(":", 1)
                    if name.strip() == "lo":
                        continue
                    cols = data.split()
                    total_in += int(cols[0])
                    total_out += int(cols[8])
            return total_in, total_out
        except (OSError, ValueError, IndexError):
            return None
    return None


def system_uptime():
    if psutil is not None:
        return time.time() - psutil.boot_time()
    if IS_LINUX:
        try:
            with open("/proc/uptime", "r") as f:
                return float(f.read().split()[0])
        except (OSError, ValueError):
            return None
    if IS_WINDOWS:
        return win_uptime()
    return None


def parse_udp_table(buf):
    """{local port: pid} from a MIB_UDPTABLE_OWNER_PID buffer (GetExtendedUdpTable, IPv4)."""
    import struct
    if len(buf) < 4:
        return {}
    count = struct.unpack_from("<I", buf, 0)[0]
    ports = {}
    for i in range(count):
        off = 4 + i * 12
        if off + 12 > len(buf):
            break
        _addr, port, pid = struct.unpack_from("<III", buf, off)
        port = socket.ntohs(port & 0xFFFF)
        ports.setdefault(port, pid)
    return ports


def win_udp_ports():
    """{local UDP port: owning pid} on Windows without psutil, or {} if it can't be read."""
    try:
        import ctypes
        from ctypes import wintypes
        fn = ctypes.windll.iphlpapi.GetExtendedUdpTable
        fn.argtypes = [ctypes.c_void_p, ctypes.POINTER(wintypes.DWORD), wintypes.BOOL,
                       wintypes.ULONG, ctypes.c_int, wintypes.ULONG]
        fn.restype = wintypes.DWORD
        size = wintypes.DWORD(0)
        AF_INET, UDP_TABLE_OWNER_PID, ERROR_INSUFFICIENT_BUFFER = 2, 1, 122
        for _ in range(3):
            buf = ctypes.create_string_buffer(max(size.value, 4))
            rc = fn(buf, ctypes.byref(size), False, AF_INET, UDP_TABLE_OWNER_PID, 0)
            if rc == 0:
                return parse_udp_table(buf.raw[:size.value])
            if rc != ERROR_INSUFFICIENT_BUFFER:
                return {}
    except Exception:
        pass
    return {}


def find_pid_by_port(port):
    """PID of a process started with "net_port <port>" on its command line, or None."""
    want = str(port)

    def matches(args):
        for i, a in enumerate(args):
            if a == "net_port" and i + 1 < len(args) and args[i + 1] == want:
                return True
        return False

    if psutil is not None:
        for p in psutil.process_iter(["pid", "cmdline"]):
            try:
                if matches(p.info.get("cmdline") or []):
                    return p.info["pid"]
            except Exception:
                continue
        return None
    if IS_LINUX:
        for entry in os.listdir("/proc"):
            if not entry.isdigit():
                continue
            try:
                with open("/proc/%s/cmdline" % entry, "rb") as f:
                    args = f.read().decode("latin-1").split("\0")
            except OSError:
                continue
            if matches(args):
                return int(entry)
    if IS_WINDOWS:
        # No command lines without psutil: the process that owns the UDP port is the server.
        return win_udp_ports().get(int(port))
    return None


class CpuMeter:
    """Turns cumulative CPU seconds into a percentage of the whole machine between two samples."""

    def __init__(self):
        self.last = {}  # key -> (cpu seconds, wall time)
        self.cores = os.cpu_count() or 1

    def percent(self, key, cpu_seconds, now, cores=None):
        prev = self.last.get(key)
        self.last[key] = (cpu_seconds, now)
        if prev is None or now <= prev[1] or cpu_seconds < prev[0]:
            return None
        return max(0.0, min(100.0, (cpu_seconds - prev[0]) / (now - prev[1]) / (cores or self.cores) * 100.0))

    def forget_missing(self, keys):
        for k in list(self.last):
            if k not in keys:
                del self.last[k]


# =============================================================================== CoD4 query

_COLOR = re.compile(r"\^\d")
_PLAYER = re.compile(r'^(-?\d+)\s+(-?\d+)\s+"(.*)"\s*$')


def strip_colors(text):
    return _COLOR.sub("", text)


def parse_status_response(data):
    """Parses a getstatus reply into {"info": {...}, "players": [{name, score, ping}]}, or None."""
    header = b"\xff\xff\xff\xffstatusResponse"
    if not data.startswith(header):
        return None
    text = data[len(header):].decode("latin-1", "replace").lstrip("\r\n")
    lines = text.split("\n")
    parts = lines[0].split("\\")
    if parts and parts[0] == "":
        parts = parts[1:]
    info = {}
    for i in range(0, len(parts) - 1, 2):
        info[parts[i]] = parts[i + 1]
    players = []
    for line in lines[1:]:
        m = _PLAYER.match(line.strip())
        if m:
            players.append({"score": int(m.group(1)), "ping": int(m.group(2)), "name": strip_colors(m.group(3))})
    return {"info": info, "players": players}


def query_servers(addresses, timeout=0.6):
    """Sends getstatus to every (host, port) at once and waits up to `timeout` seconds for replies.
    Returns {(host, port): {"info", "players", "ms"}} for the servers that answered."""
    results = {}
    if not addresses:
        return results
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.setblocking(False)
        sent = {}
        wanted = {}
        for host, port in addresses:
            try:
                ip = socket.gethostbyname(host)
                sock.sendto(b"\xff\xff\xff\xffgetstatus\n", (ip, port))
                sent[(ip, port)] = time.monotonic()
                wanted[(ip, port)] = (host, port)
            except OSError:
                continue
        deadline = time.monotonic() + timeout
        while len(results) < len(sent):
            left = deadline - time.monotonic()
            if left <= 0:
                break
            ready, _, _ = select.select([sock], [], [], left)
            if not ready:
                break
            try:
                data, addr = sock.recvfrom(65535)
            except OSError:  # e.g. Windows reports "port unreachable" as an error on recv
                continue
            key = (addr[0], addr[1])
            if key not in wanted:
                continue
            parsed = parse_status_response(data)
            if parsed is None:
                continue
            parsed["ms"] = int((time.monotonic() - sent[key]) * 1000)
            results[wanted[key]] = parsed
    finally:
        sock.close()
    return results


# =============================================================================== cost estimate

def solve(a, b):
    """Solves a small linear system a x = b (Gaussian elimination). Returns None if singular."""
    n = len(b)
    m = [list(row) + [b[i]] for i, row in enumerate(a)]
    for col in range(n):
        pivot = max(range(col, n), key=lambda r: abs(m[r][col]))
        scale = max(abs(m[r][col]) for r in range(n)) or 1.0
        if abs(m[pivot][col]) < 1e-9 * scale or abs(m[pivot][col]) < 1e-12:
            return None
        m[col], m[pivot] = m[pivot], m[col]
        for r in range(n):
            if r != col:
                f = m[r][col] / m[col][col]
                for c in range(col, n + 1):
                    m[r][c] -= f * m[col][c]
    return [m[i][n] / m[i][i] for i in range(n)]


def fit_linear(rows, y_index, x_indexes):
    """Least squares y = c0 + sum(ci * xi). Returns (coefficients, r2) or None if the data can't
    separate the terms (for example the player count never changed)."""
    cols = [lambda r: 1.0] + [(lambda i: (lambda r: float(r[i])))(i) for i in x_indexes]
    k = len(cols)
    xtx = [[0.0] * k for _ in range(k)]
    xty = [0.0] * k
    ys = []
    for r in rows:
        x = [c(r) for c in cols]
        y = float(r[y_index])
        ys.append(y)
        for i in range(k):
            xty[i] += x[i] * y
            for j in range(k):
                xtx[i][j] += x[i] * x[j]
    coef = solve(xtx, xty)
    if coef is None:
        return None
    mean = sum(ys) / len(ys)
    ss_tot = sum((y - mean) ** 2 for y in ys)
    ss_res = sum((float(r[y_index]) - sum(c(r) * w for c, w in zip(cols, coef))) ** 2 for r in rows)
    r2 = 1.0 - ss_res / ss_tot if ss_tot > 0 else 0.0
    return coef, r2


def estimate_cost(samples, cfg):
    """samples: (cpu % of one core, rss bytes, zombies, players). Returns a dict for the page and cost.txt."""
    rows = list(samples)
    out = {"samples": len(rows), "ready": False, "cpu_base": None, "cpu_per_zombie": None,
           "cpu_per_player": None, "mem_per_zombie_kb": None, "mem_per_player_kb": None,
           "r2": None, "max_zombies": None, "zombies_seen": None, "note": ""}
    if len(rows) < 3:
        out["note"] = "premalo uzoraka"
        return out
    zs = [r[2] for r in rows]
    out["zombies_seen"] = "%d-%d" % (min(zs), max(zs))
    if max(zs) - min(zs) < 5:
        out["note"] = "broj zombija se još nije dovoljno mijenjao (treba raspon od barem 5)"
        return out
    # Players only become a column once their number has varied; with always the same count the
    # fit can't tell them from the base and gives nonsense (even negative) per-player costs.
    ps = [r[3] for r in rows]
    cols = [2, 3] if max(ps) - min(ps) >= 2 else [2]
    out["players_seen"] = "%d-%d" % (min(ps), max(ps))
    cpu = fit_linear(rows, 0, cols) or fit_linear(rows, 0, [2])
    if cpu is None:
        out["note"] = "podaci još ne razdvajaju zombije od ostalog"
        return out
    coef, r2 = cpu
    out["cpu_base"], out["cpu_per_zombie"] = coef[0], coef[1]
    out["cpu_per_player"] = coef[2] if len(coef) > 2 else None
    out["r2"] = r2
    mem = fit_linear(rows, 1, cols) or fit_linear(rows, 1, [2])
    if mem is not None:
        out["mem_per_zombie_kb"] = mem[0][1] / 1024.0
        if len(mem[0]) > 2:
            out["mem_per_player_kb"] = mem[0][2] / 1024.0
    players = float(cfg.get("cost_players", 4))
    room = float(cfg.get("cost_cpu_target", 70)) - coef[0] - (out["cpu_per_player"] or 0.0) * players
    if coef[1] > 0.001:
        out["max_zombies"] = max(0, int(room / coef[1]))
    min_r2 = float(cfg.get("cost_min_r2", 0.5))
    problems = []
    if len(rows) < int(cfg.get("cost_min_samples", 60)):
        problems.append("premalo uzoraka")
    if coef[1] <= 0 or (out["cpu_per_player"] is not None and out["cpu_per_player"] < 0):
        problems.append("negativan trošak")
    if r2 < min_r2:
        problems.append("R² %.2f, treba barem %.2f" % (r2, min_r2))
    zrange = int(cfg.get("cost_min_zombie_range", 20))
    if max(zs) - min(zs) < zrange:
        problems.append("zombiji %s, treba raspon od barem %d" % (out["zombies_seen"], zrange))
    out["ready"] = not problems
    if not out["ready"]:
        out["max_zombies"] = None   # an extrapolation from an unreliable fit means nothing
    if problems:
        out["note"] = "još nije pouzdano: " + ", ".join(problems)
    return out


# =============================================================================== collector

class Console:
    def __init__(self, supervisor, settings=None):
        self.sup = supervisor
        cfg = dict(CONSOLE_DEFAULTS)
        cfg.update(settings if settings is not None else (supervisor.cfg.get("console") or {}))
        self.cfg = cfg
        self.started_wall = time.time()
        self.cpu = CpuMeter()
        self.lock = threading.Lock()
        self.snapshot = {}
        self.history = collections.deque(maxlen=int(cfg["history"]))
        self.last_net = None    # (in, out, wall time)
        self.last_sys_cpu = None
        self.zone_pids = {}     # port -> pid, rechecked when the process is gone
        self.cost_samples = collections.deque(maxlen=int(cfg["cost_samples"]))
        self.last_cost_write = 0.0
        self.log_handler = RingLogHandler(int(cfg["log_lines"]))
        self.hitch_events = collections.deque(maxlen=int(cfg["hitch_events"]))
        self.hitch_last = {}    # key -> monotonic time of the last logged event
        self.ping_hist = {}     # key -> deque of (monotonic, reply ms or None)
        self.mapview = btd_mapview.MapView(supervisor, cfg.get("maps_cache") or None)
        self.perfmon = btd_perfmon.PerfMon(self)    # does nothing until switched on
        self.playerlog = btd_playerlog.PlayerLog(supervisor.cfg["data_dir"], cfg.get("playerlog"))
        self.httpd = None
        self.admin_off = ""     # why the admin tools are off, shown on the page
        self.last_401_log = 0.0
        self.admin = None       # btd_modtools.AdminService when console.admin.enabled

    # --------------------------------------------------------------- samples

    def _process(self, key, pid, now):
        if pid is None:
            return {"pid": None, "cpu": None, "rss": None}
        t = proc_times(pid)
        if t is None:
            return {"pid": pid, "cpu": None, "rss": None}
        return {"pid": pid, "cpu": self.cpu.percent(key, t[0], now), "rss": t[1]}

    def _host(self, now):
        host = {"name": socket.gethostname(), "os": sys.platform, "cores": self.cpu.cores,
                "uptime": system_uptime(), "psutil": psutil is not None}
        t = system_cpu_times()
        host["cpu"] = None
        if t is not None:
            if self.last_sys_cpu and t[1] > self.last_sys_cpu[1]:
                host["cpu"] = max(0.0, min(100.0, (t[0] - self.last_sys_cpu[0]) / (t[1] - self.last_sys_cpu[1]) * 100))
            self.last_sys_cpu = t
        mem = system_memory()
        host["mem_total"], host["mem_used"] = mem if mem else (None, None)
        net = system_net_bytes()
        host["net_in"] = host["net_out"] = None
        if net is not None:
            if self.last_net and now > self.last_net[2]:
                dt = now - self.last_net[2]
                host["net_in"] = max(0.0, (net[0] - self.last_net[0]) / dt)
                host["net_out"] = max(0.0, (net[1] - self.last_net[1]) / dt)
            self.last_net = (net[0], net[1], now)
        try:
            du = shutil.disk_usage(self.sup.cfg["data_dir"])
            host["disk_total"], host["disk_free"] = du.total, du.free
        except OSError:
            host["disk_total"] = host["disk_free"] = None
        return host

    def _lobbies(self, game_servers):
        lobbies = []
        try:
            entries = sorted(os.listdir(self.sup.requests_dir))
        except OSError:
            return lobbies
        from btd_supervisor import read_kv  # same folder as this file
        for entry in entries:
            if not entry.endswith(".txt"):
                continue
            name = entry[:-4]
            path = os.path.join(self.sup.requests_dir, entry)
            req = read_kv(path)
            if req is None or req.get("active") == "0":
                continue
            assign = read_kv(self.sup.assign_path(name)) or {}
            try:
                age = time.time() - os.path.getmtime(path)
            except OSError:
                age = None
            lobbies.append({"name": name, "map": req.get("map") or self.sup.cfg.get("default_map"),
                            "state": assign.get("state", "waiting"), "server_id": assign.get("server_id"),
                            "address": assign.get("address"), "reason": assign.get("reason"),
                            "updated_ago": age})
        return lobbies

    def hitch(self, key, ms, mono):
        """Frame hitch indicator from the getstatus round trip: the server answers from its game frame,
        so a slow or missing answer means the frame took long. Sampled every `interval` seconds, so very
        short stalls between two samples are not seen. Returns {level, max_ms, spikes, lost}."""
        c = self.cfg
        hist = self.ping_hist.setdefault(key, collections.deque(maxlen=600))
        hist.append((mono, ms))
        window = float(c["hitch_window"])
        while hist and mono - hist[0][0] > window * 5:
            hist.popleft()
        recent = [m for t, m in hist if mono - t <= window]
        worst = max([m for m in recent if m is not None] or [0])
        lost = sum(1 for m in recent if m is None)
        spikes = sum(1 for t, m in hist if m is None or m >= c["hitch_warn_ms"])
        level = "crit" if (lost or worst >= c["hitch_crit_ms"]) else "warn" if worst >= c["hitch_warn_ms"] else "ok"
        return {"level": level, "max_ms": worst, "spikes": spikes, "lost": lost, "window": int(window * 5)}

    def log_tail(self, lines):
        """Last lines of the mod's game log, to show what the game was doing at the time (read only on an event)."""
        try:
            path = ((self.sup.cfg.get("console") or {}).get("admin") or {}).get("log_files", {}).get("games_mp")
            if lines <= 0 or not path:
                return []
            with open(path, "rb") as f:
                f.seek(0, os.SEEK_END)
                f.seek(max(0, f.tell() - 16384))
                return f.read().decode("utf-8", "replace").splitlines()[-lines:]
        except OSError:
            return []

    def record_hitch(self, key, label, ms, mono, context):
        """Logs one hitch with its context. A sample is a hitch when the reply was slower than hitch_warn_ms
        or missing. One event per server per hitch_cooldown seconds, so a long stall is one line, not hundreds."""
        c = self.cfg
        if ms is not None and ms < c["hitch_warn_ms"]:
            return
        if mono - self.hitch_last.get(key, -1e9) < c["hitch_cooldown"]:
            return
        self.hitch_last[key] = mono
        ev = {"t": time.time(), "server": label, "kind": "no_reply" if ms is None else "slow_reply",
              "ms": ms, "level": "crit" if (ms is None or ms >= c["hitch_crit_ms"]) else "warn"}
        ev.update(context)
        ev["log"] = self.log_tail(int(c["hitch_log_lines"]))
        self.hitch_events.append(ev)
        log.warning("HITCH %s %s: %s | %s", label, ev["level"],
                    "no getstatus reply in 0.6 s" if ms is None else "getstatus reply %d ms" % ms,
                    " ".join("%s=%s" % (k, v) for k, v in context.items() if v is not None))
        try:
            path = os.path.join(self.sup.cfg["data_dir"], "hitches.jsonl")
            if os.path.exists(path) and os.path.getsize(path) > 2 * 1024 * 1024:
                os.replace(path, path + ".1")
            with open(path, "a", encoding="utf-8") as f:
                f.write(json.dumps(ev) + "\n")
        except OSError:
            pass

    def collect(self):
        from btd_supervisor import read_kv, to_int
        now = time.time()
        mono = self.sup.clock()
        sup_cfg = self.sup.cfg
        qhost = self.cfg["query_host"]

        servers = list(self.sup.servers.values())
        zones_cfg = self.cfg.get("zones") or []
        addresses = [(qhost, s.port) for s in servers]
        addresses += [(z.get("host", "127.0.0.1"), int(z["port"])) for z in zones_cfg if z.get("port")]
        answers = query_servers(addresses)

        games = []
        keys = {"host", "supervisor"}
        for s in servers:
            status = read_kv(self.sup.status_path(s.server_id)) or {}
            pid = getattr(s.process, "pid", None)
            key = "g:%s" % s.server_id
            keys.add(key)
            q = answers.get((qhost, s.port))
            hb = s.last_heartbeat_seen[1] if s.last_heartbeat_seen else None
            if not s.ready:
                state = "starting"
            else:
                state = status.get("state", "unknown")
            proc_info = self._process(key, pid, now)
            zombies = to_int(status.get("zombies"), None) if "zombies" in status else None
            if zombies is not None and proc_info["cpu"] is not None and state in ("in_match", "idle"):
                self.cost_samples.append((proc_info["cpu"] * self.cpu.cores, proc_info["rss"] or 0,
                                          zombies, to_int(status.get("players"))))
            if s.ready:
                self.record_hitch(key, s.server_id, q["ms"] if q else None, mono, {
                    "map": q["info"].get("mapname") if q else s.map, "state": state,
                    "wave": to_int(status.get("wave")), "zombies": zombies,
                    "players": to_int(status.get("players")), "bots": to_int(status.get("bots")),
                    "slots": to_int(status.get("slots")), "cpu_pct": round(proc_info["cpu"] * 100, 1) if proc_info["cpu"] is not None else None,
                    "rss_mb": round(proc_info["rss"] / 1048576) if proc_info["rss"] else None,
                    "heartbeat_age_s": round(mono - hb, 1) if hb is not None else None,
                    "uptime_s": round(mono - s.started),
                    "host_cpu": (self.snapshot.get("host") or {}).get("cpu"),
                })
            games.append({
                "id": s.server_id, "port": s.port, "zombies": zombies,
                "address": "%s:%d" % (sup_cfg["public_ip"], s.port),
                "request": s.request, "state": state, "core": s.core,
                "players": to_int(status.get("players")), "slots": to_int(status.get("slots")),
                "reserved": to_int(status.get("reserved")), "wave": to_int(status.get("wave")),
                "uptime": max(0.0, mono - s.started),
                "heartbeat_ago": max(0.0, mono - hb) if hb is not None else None,
                "idle_for": max(0.0, mono - s.last_busy),
                "process": proc_info,
                "map": q["info"].get("mapname") if q else None,
                "ping_ms": q["ms"] if q else None,
                "frame": self.perfmon.frame(status),    # None unless monitoring and the GSC probe are on
                "hitch": self.hitch(key, q["ms"] if q else None, mono) if s.ready else None,
                "player_list": q["players"] if q else [],
            })

        zones = []
        for z in zones_cfg:
            port = int(z.get("port", 0))
            hostname = z.get("host", "127.0.0.1")
            q = answers.get((hostname, port))
            pid = self.zone_pids.get(port)
            if pid is None or proc_times(pid) is None:
                pid = find_pid_by_port(port) if port else None
                self.zone_pids[port] = pid
            key = "z:%d" % port
            keys.add(key)
            info = q["info"] if q else {}
            auto = next((a for a in self.sup.zonescale.zones.values() if a.port == port), None)
            zones.append({
                "core": auto.core if auto else None,
                "name": z.get("name") or "Safe zone", "address": "%s:%d" % (hostname, port),
                "online": q is not None, "ping_ms": q["ms"] if q else None,
                "hostname": strip_colors(info.get("sv_hostname", "")), "map": info.get("mapname"),
                "players": len(q["players"]) if q else None,
                "max_players": to_int(info.get("sv_maxclients"), None) if q else None,
                "player_list": q["players"] if q else [],
                "process": self._process(key, pid, now),
                "hitch": self.hitch(key, q["ms"] if q else None, mono),
            })

        self.cpu.forget_missing(keys)
        host = self._host(now)
        sup = {"pid": os.getpid(), "uptime": now - self.started_wall,
               "process": self._process("supervisor", os.getpid(), now),
               "data_dir": os.path.abspath(sup_cfg["data_dir"]),
               "max_servers": sup_cfg["max_servers"],
               "ports": "%d-%d" % (sup_cfg["port_first"], sup_cfg["port_last"]),
               "public_ip": sup_cfg["public_ip"], "idle_timeout": sup_cfg["idle_timeout"]}
        lobbies = self._lobbies(games)
        matches = [g for g in games if g["state"] == "in_match"]

        cost = estimate_cost(self.cost_samples, self.cfg)
        cost["cores"] = self.cpu.cores
        cost["cpu_target"] = float(self.cfg["cost_cpu_target"])
        cost["players_assumed"] = int(self.cfg["cost_players"])
        if cost["cpu_per_zombie"] is not None and now - self.last_cost_write >= 30:
            self.write_cost(cost, now)

        players_total = sum(g["players"] for g in games) + sum(z["players"] or 0 for z in zones)
        self.perfmon.sample(now, games, zones, players_total)    # no-op while off
        self.playerlog.observe(now, players_total, dict([(g["id"], g["players"]) for g in games] +
                                                        [(z["name"], z["players"] or 0) for z in zones]))
        snap = {
            "time": now, "host": host, "supervisor": sup, "zones": zones, "games": games,
            "lobbies": lobbies, "cost": cost,
            "summary": {"players": players_total, "games": len(games), "matches": len(matches),
                        "lobbies": len(lobbies),
                        "zones_online": sum(1 for z in zones if z["online"]), "zones": len(zones)},
            "log": list(self.log_handler.lines),
        }
        point = {"t": int(now), "cpu": host["cpu"],
                 "mem": (host["mem_used"] / host["mem_total"] * 100) if host["mem_total"] else None,
                 "net_in": host["net_in"], "net_out": host["net_out"], "players": players_total}
        for label, proc_info in ([(g["id"], g["process"]) for g in games] +
                                 [(z["name"], z["process"]) for z in zones if z.get("process")]):
            if proc_info.get("cpu") is not None:
                point["c:" + label] = proc_info["cpu"]          # % of one core
            if proc_info.get("rss") is not None:
                point["m:" + label] = proc_info["rss"] / 1048576.0     # MB
        snap["perf"] = self.perfmon.summary()
        snap["spawn_paused"] = dict(self.sup.spawn_paused)
        snap["version"] = self.sup.updater.version()
        snap["admin"] = {"enabled": self.admin is not None, "reason": "" if self.admin is not None else self.admin_off}
        if self.admin is not None:
            self.admin.on_snapshot(snap)
        with self.lock:
            self.history.append(point)
            snap["history"] = list(self.history)
            self.snapshot = snap
        return snap

    def write_cost(self, cost, now):
        from btd_supervisor import write_kv
        def num(v, fmt="%.3f"):
            return "" if v is None else fmt % v
        data = {"ready": "1" if cost["ready"] else "0",
                "cpu_base": num(cost["cpu_base"]), "cpu_per_zombie": num(cost["cpu_per_zombie"]),
                "cpu_per_player": num(cost["cpu_per_player"]),
                "mem_per_zombie_kb": num(cost["mem_per_zombie_kb"], "%.1f"),
                "mem_per_player_kb": num(cost["mem_per_player_kb"], "%.1f"),
                "max_zombies": "" if cost["max_zombies"] is None else str(cost["max_zombies"]),
                "cost_cpu_target": num(cost["cpu_target"], "%.0f"),
                "cost_players": str(cost["players_assumed"]),
                "samples": str(cost["samples"]), "r2": num(cost["r2"]), "cores": str(cost["cores"]),
                "updated": str(int(now))}
        try:
            write_kv(os.path.join(self.sup.cfg["data_dir"], "cost.txt"), data)
            self.last_cost_write = now
        except OSError as e:
            log.warning("console: could not write cost.txt: %s", e)

    def collect_loop(self):
        while True:
            try:
                self.collect()
            except Exception:
                log.exception("console: collecting failed")
            time.sleep(float(self.cfg["interval"]))

    def get_snapshot(self):
        with self.lock:
            return self.snapshot

    # --------------------------------------------------------------- http

    COOKIE = "btd_console"
    COOKIE_SECONDS = 12 * 3600

    def console_cookie(self):
        """Signed, expiring proof that the console password was given. The page's own calls then work even when
        the browser forgets to resend the Basic credentials (it does, intermittently, on fetch calls)."""
        exp = str(int(time.time()) + self.COOKIE_SECONDS)
        sig = hmac.new(str(self.cfg.get("password") or "").encode(), b"btd-console-cookie " + exp.encode(), "sha256").hexdigest()
        return exp + "." + sig

    def cookie_ok(self, value):
        password = self.cfg.get("password") or ""
        exp, _, sig = (value or "").partition(".")
        if not password or not exp.isdigit() or int(exp) < time.time():
            return False
        good = hmac.new(password.encode(), b"btd-console-cookie " + exp.encode(), "sha256").hexdigest()
        return hmac.compare_digest(sig.encode(), good.encode())

    def check_auth(self, header, cookie=""):
        """True when no password is set, or Basic credentials or a valid console cookie are given."""
        password = self.cfg.get("password") or ""
        if not password:
            return True
        if cookie and self.cookie_ok(cookie):
            return True
        if not header or not header.startswith("Basic "):
            return False
        try:
            user, _, given = base64.b64decode(header[6:]).decode("utf-8").partition(":")
        except Exception:
            return False
        ok_user = hmac.compare_digest(user.encode(), str(self.cfg.get("user", "admin")).encode())
        ok_pass = hmac.compare_digest(given.encode(), password.encode())
        return ok_user and ok_pass

    def make_handler(self):
        console = self

        class Handler(BaseHTTPRequestHandler):
            server_version = "BTDConsole/1"

            def log_message(self, fmt, *args):  # keep the supervisor log clean
                log.debug("console http: " + fmt, *args)

            def send(self, code, body, ctype):
                self.send_response(code)
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Cache-Control", "no-store")
                self.send_header("X-Content-Type-Options", "nosniff")
                self.send_header("X-Frame-Options", "DENY")
                self.send_header("Referrer-Policy", "no-referrer")
                self.end_headers()
                self.wfile.write(body)

            def unauthorized(self):
                """Console password missing or wrong. Only the page itself may trigger the browser's Basic-auth
                prompt; /api/* calls (polled by the page's scripts) get a plain 401 so a lost credential can never
                make the "Sign in" popup reappear over and over."""
                api = self.path.startswith("/api/")
                now = time.time()
                if now - console.last_401_log > 30:      # tells why a browser keeps landing here (header lost vs wrong password)
                    console.last_401_log = now
                    h = self.headers.get("Authorization")
                    log.warning("console: 401 for %s from %s (Authorization header: %s)", self.path.split("?", 1)[0],
                                self.client_address[0], "missing" if not h else "wrong user or password")
                body = json.dumps({"error": "konzola traži prijavu, osvježi stranicu"}).encode("utf-8") if api else b""
                self.send_response(401)
                if api:
                    self.send_header("Content-Type", "application/json")
                else:
                    self.send_header("WWW-Authenticate", 'Basic realm="BTD console"')
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def cookie(self, name):
                for part in (self.headers.get("Cookie") or "").split(";"):
                    k, _, v = part.strip().partition("=")
                    if k == name:
                        return v
                return ""

            def token(self):
                return self.cookie("btd_session")

            def authed(self):
                """Checks the console password. A login by Basic header also hands out the console cookie."""
                self.give_cookie = False
                cookie = self.cookie(console.COOKIE)
                if not console.check_auth(self.headers.get("Authorization"), cookie):
                    return False
                if (self.headers.get("Authorization") or "").startswith("Basic ") and (console.cfg.get("password") or ""):
                    self.give_cookie = not console.cookie_ok(cookie)
                return True

            def end_headers(self):
                if getattr(self, "give_cookie", False):
                    self.send_header("Set-Cookie", "%s=%s; Path=/; HttpOnly; SameSite=Strict; Max-Age=%d" % (
                        console.COOKIE, console.console_cookie(), console.COOKIE_SECONDS))
                super().end_headers()

            def reply_json(self, code, obj, cookie=None):
                body = json.dumps(obj).encode("utf-8")
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Cache-Control", "no-store")
                self.send_header("X-Content-Type-Options", "nosniff")
                self.send_header("X-Frame-Options", "DENY")
                if cookie:
                    self.send_header("Set-Cookie", cookie)
                self.end_headers()
                self.wfile.write(body)

            def do_GET(self):
                if not self.authed():
                    return self.unauthorized()
                path, _, query = self.path.partition("?")
                if path == "/":
                    self.send(200, PAGE.encode("utf-8"), "text/html; charset=utf-8")
                elif path == "/api/status":
                    body = json.dumps(console.get_snapshot()).encode("utf-8")
                    self.send(200, body, "application/json")
                elif path == "/api/perf":
                    from urllib.parse import parse_qs
                    try:
                        window = int((parse_qs(query).get("window") or ["600"])[0])
                    except ValueError:
                        window = 600
                    self.send(200, json.dumps(console.perfmon.payload(window)).encode("utf-8"), "application/json")
                elif path == "/api/players":
                    from urllib.parse import parse_qs
                    q = parse_qs(query)
                    if q.get("day"):
                        obj = console.playerlog.day(q["day"][0])
                        if obj is None:
                            return self.send(400, b"bad day", "text/plain")
                    else:
                        try:
                            obj = console.playerlog.days(int((q.get("days") or ["30"])[0]))
                        except ValueError:
                            obj = console.playerlog.days(30)
                    self.send(200, json.dumps(obj).encode("utf-8"), "application/json")
                elif path == "/api/maps":
                    body = json.dumps(console.mapview.payload()).encode("utf-8")
                    self.send(200, body, "application/json")
                elif path.startswith("/maps/preview/"):
                    fpath = console.mapview.preview_path(path[len("/maps/preview/"):])
                    if not fpath:
                        return self.send(404, b"not found", "text/plain")
                    with open(fpath, "rb") as f:
                        data = f.read()
                    self.send(200, data, "image/jpeg")
                elif path.startswith("/api/admin/"):
                    self.admin_get(path, query)
                else:
                    self.send(404, b"not found", "text/plain")

            def admin_session(self):
                """The login session, or None after sending an error reply."""
                if console.admin is None:
                    self.reply_json(404, {"error": "admin nije uključen"})
                    return None
                sess = console.admin.session(self.token())
                if sess is None:
                    self.reply_json(401, {"error": "nisi prijavljen"})
                return sess

            def admin_get(self, path, query):
                if path == "/api/admin/state":
                    sess = self.admin_session()
                    if sess:
                        self.reply_json(200, console.admin.state(sess))
                elif path == "/api/admin/hitches":
                    sess = self.admin_session()
                    if sess:
                        self.reply_json(200, {"events": list(console.hitch_events)[-200:], "warn_ms": console.cfg["hitch_warn_ms"],
                                              "crit_ms": console.cfg["hitch_crit_ms"]})
                elif path == "/api/admin/logstream":
                    sess = self.admin_session()
                    if sess:
                        self.log_stream(sess, query)
                elif path == "/api/admin/log":
                    sess = self.admin_session()
                    if sess:
                        from urllib.parse import parse_qs
                        name = (parse_qs(query).get("name") or [""])[0]
                        try:
                            self.reply_json(200, {"text": console.admin.read_log(name)})
                        except btd_modtools.AdminError as e:
                            self.reply_json(e.code, {"error": str(e)})
                else:
                    self.send(404, b"not found", "text/plain")

            def log_stream(self, sess, query):
                """Server-sent events: one JSON line per log line. Ends when the client leaves or the login expires."""
                from urllib.parse import parse_qs
                name = (parse_qs(query).get("name") or [""])[0]
                admin = console.admin
                try:
                    admin.open_stream()
                except btd_modtools.AdminError as e:
                    return self.reply_json(e.code, {"error": str(e)})
                try:
                    gen = admin.stream_log(name, stop=lambda: admin.session(self.token()) is None)
                    first = next(gen, None)             # raises AdminError for an unknown log, before any headers
                    self.send_response(200)
                    self.send_header("Content-Type", "text/event-stream")
                    self.send_header("Cache-Control", "no-store")
                    self.send_header("X-Accel-Buffering", "no")
                    self.send_header("X-Content-Type-Options", "nosniff")
                    self.send_header("Connection", "close")
                    self.end_headers()
                    self.close_connection = True
                    admin.audit.add(sess["user"], "log_stream", name, True, self.client_address[0])
                    item, beat = first, time.time()
                    while True:
                        if item is None:
                            if time.time() - beat < 5:
                                item = next(gen, False)
                                if item is False:
                                    break
                                continue
                            beat = time.time()
                            self.wfile.write(b": keep-alive\n\n")
                        else:
                            self.wfile.write(b"data: " + json.dumps(item).encode("utf-8") + b"\n\n")
                        self.wfile.flush()
                        item = next(gen, False)
                        if item is False:
                            break
                except btd_modtools.AdminError as e:
                    self.reply_json(e.code, {"error": str(e)})
                except OSError:                         # the browser closed the stream
                    pass
                finally:
                    admin.close_stream()

            def do_POST(self):
                if not self.authed():
                    return self.unauthorized()
                path = self.path.split("?", 1)[0]
                if not path.startswith("/api/admin/") or console.admin is None:
                    return self.send(404, b"not found", "text/plain")
                # CSRF: a custom header only our own page can set (cross-site forms cannot), JSON only,
                # and the Origin, when the browser sends one, must be this very host.
                origin = self.headers.get("Origin")
                if (self.headers.get("X-BTD-Admin") != "1" or
                        not (self.headers.get("Content-Type") or "").startswith("application/json") or
                        (origin and urlparse(origin).netloc != (self.headers.get("Host") or ""))):
                    return self.reply_json(403, {"error": "zahtjev odbijen"})
                try:
                    length = int(self.headers.get("Content-Length") or 0)
                    if length > 8192:
                        return self.reply_json(413, {"error": "zahtjev je prevelik"})
                    req = json.loads(self.rfile.read(length) or b"{}")
                    if not isinstance(req, dict):
                        raise ValueError
                except ValueError:
                    return self.reply_json(400, {"error": "neispravan JSON"})
                addr = self.client_address[0]
                try:
                    if path == "/api/admin/login":
                        token, who = console.admin.login(str(req.get("user", "")), str(req.get("password", "")), addr)
                        cookie = "btd_session=%s; Path=/; HttpOnly; SameSite=Strict; Max-Age=%d" % (
                            token, int(float(console.admin.cfg["session_minutes"]) * 60))
                        return self.reply_json(200, who, cookie)
                    if path == "/api/admin/logout":
                        console.admin.logout(self.token())
                        return self.reply_json(200, {"ok": True}, "btd_session=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0")
                    sess = self.admin_session()
                    if sess is None:
                        return
                    if path == "/api/admin/action":
                        return self.reply_json(200, {"ok": True, "detail": console.admin.act(sess, req, addr)})
                    self.send(404, b"not found", "text/plain")
                except btd_modtools.AdminError as e:
                    self.reply_json(e.code, {"error": str(e)})

        return Handler

    def start(self):
        bind = str(self.cfg["bind"])
        if bind not in LOCAL_BINDS and not self.cfg.get("password"):
            log.error("console: refusing to listen on %s without a password; set console.password "
                      "or use bind 127.0.0.1", bind)
            return False
        logging.getLogger().addHandler(self.log_handler)
        admin_cfg = self.cfg.get("admin") or {}
        self.admin_off = ("U supervisor.json u \"console\" nema sekcije \"admin\" s \"enabled\": true. Dodaj je "
                          "(primjer: tools/supervisor/supervisor.example.json), pa restartaj supervisor." )
        if admin_cfg and not admin_cfg.get("enabled"):
            self.admin_off = "console.admin.enabled nije true. Postavi ga na true i restartaj supervisor."
        if admin_cfg.get("enabled"):
            if bind not in LOCAL_BINDS and not admin_cfg.get("allow_remote"):
                self.admin_off = ("Konzola sluša na %s, pa admin ostaje ugašen. Postavi bind na 127.0.0.1 (uz SSH tunel ili "
                                  "HTTPS proxy) ili console.admin.allow_remote na true." % bind)
                log.error("console: admin tools stay off: the console listens on %s. Use bind 127.0.0.1 "
                          "(with an SSH tunnel or HTTPS proxy) or set console.admin.allow_remote", bind)
            elif not admin_cfg.get("users"):
                self.admin_off = "console.admin.users je prazan. Dodaj korisnika (lozinka: python3 btd_modtools.py hash)."
                log.error("console: admin tools stay off: console.admin.users is empty")
            else:
                self.admin = btd_modtools.AdminService(self, admin_cfg)
                if not self.admin.cfg["rcon_password"]:
                    log.warning("console: console.admin.rcon_password is empty, kick, ban and messages will not work")
                self.admin.start()
                log.info("console: admin tools on for %s", ", ".join(sorted(self.admin.users)))
        self.collect()
        threading.Thread(target=self.collect_loop, name="btd-console-collect", daemon=True).start()
        class Server(ThreadingHTTPServer):
            address_family = socket.AF_INET6 if ":" in bind else socket.AF_INET
            daemon_threads = True

        try:
            self.httpd = Server((bind, int(self.cfg["port"])), self.make_handler())
        except OSError as e:
            log.error("console: could not listen on %s:%s: %s", bind, self.cfg["port"], e)
            return False
        threading.Thread(target=self.httpd.serve_forever, name="btd-console-http", daemon=True).start()
        log.info("console: http://%s:%d/%s", "127.0.0.1" if bind in ("0.0.0.0", "::") else bind,
                 self.httpd.server_address[1], "" if not self.cfg.get("password") else " (password protected)")
        return True


def start(supervisor, port=None):
    """Starts the console if supervisor.json has a "console" section (or a port is given).
    Returns the Console, or None when it is disabled or could not start."""
    settings = supervisor.cfg.get("console")
    if settings is None and port is None:
        return None
    settings = dict(settings or {})
    if settings.get("enabled") is False and port is None:
        return None
    if port is not None:
        settings["port"] = port
    console = Console(supervisor, settings)
    return console if console.start() else None


# =============================================================================== page

PAGE = r"""<!DOCTYPE html>
<html lang="hr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>BTD konzola</title>
<style>
:root{
  --surface-0:#111111; --surface-1:#191919; --surface-2:#232323; --line:#383838;
  --text-primary:#efefef; --text-secondary:#9c9c9c;
  --series-1:#338ced; --series-2:#e76624;
  --good:#0aac23; --warning:#fbb315; --critical:#dc3c3d;
}
*{box-sizing:border-box}
body{margin:0;background:var(--surface-0);color:var(--text-primary);font:14px/1.4 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
header{display:flex;align-items:baseline;gap:16px;padding:16px 24px;border-bottom:1px solid var(--line)}
header h1{font-size:18px;margin:0}
header .meta{color:var(--text-secondary);font-size:13px}
main{padding:16px 24px;display:grid;gap:16px}
.tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:12px}
.tile{background:var(--surface-1);border-radius:8px;padding:12px 14px}
.tile .label{color:var(--text-secondary);font-size:12px;text-transform:uppercase;letter-spacing:.04em}
.tile .value{font-size:26px;font-weight:600;font-variant-numeric:tabular-nums}
.tile .sub{color:var(--text-secondary);font-size:12px}
.charts{display:grid;grid-template-columns:repeat(auto-fit,minmax(260px,1fr));gap:12px}
.card{background:var(--surface-1);border-radius:8px;padding:12px 14px;overflow-x:auto}
.card h2{font-size:14px;margin:0 0 8px;font-weight:600}
.card h2 .now{float:right;font-weight:400;color:var(--text-secondary);font-variant-numeric:tabular-nums}
.legend{display:flex;gap:12px;color:var(--text-secondary);font-size:12px;margin-bottom:4px}
.legend i{display:inline-block;width:10px;height:2px;vertical-align:middle;margin-right:4px}
svg.spark{width:100%;height:90px;display:block}
.tip{position:fixed;pointer-events:none;background:var(--surface-2);border:1px solid var(--line);border-radius:6px;padding:4px 8px;font-size:12px;display:none;white-space:nowrap}
table{width:100%;border-collapse:collapse;font-variant-numeric:tabular-nums}
th{color:var(--text-secondary);font-weight:500;text-align:left;font-size:12px;padding:6px 8px;border-bottom:1px solid var(--line)}
td{padding:6px 8px;border-bottom:1px solid var(--surface-2);vertical-align:top}
td.num,th.num{text-align:right}
.status{display:inline-flex;align-items:center;gap:6px}
.status::before{content:"";width:8px;height:8px;border-radius:50%;background:var(--text-secondary)}
.status.good::before{background:var(--good)} .status.warning::before{background:var(--warning)} .status.critical::before{background:var(--critical)}
.muted{color:var(--text-secondary)}
.players{color:var(--text-secondary);font-size:12px}
pre.log{margin:0;max-height:260px;overflow:auto;font:12px/1.5 ui-monospace,Consolas,monospace;color:var(--text-secondary);white-space:pre-wrap}
.err{color:var(--critical)}
button,input,select{font:inherit;color:var(--text-primary);background:var(--surface-2);border:1px solid var(--line);border-radius:6px;padding:4px 10px}
button{cursor:pointer} button:hover{border-color:var(--text-secondary)}
button.danger{border-color:var(--critical);color:var(--critical)}
button:disabled{opacity:.4;cursor:default}
.row{display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin-bottom:8px}
.alert{padding:6px 10px;border-left:3px solid var(--critical);background:var(--surface-2);margin-bottom:6px;border-radius:4px}
.alert.ok{border-color:var(--good)}
.adm-msg{min-height:1.4em}
header{position:sticky;top:0;z-index:5;background:var(--surface-0);flex-wrap:wrap}
nav{display:flex;gap:4px}
nav button{border-color:transparent;background:transparent;color:var(--text-secondary)}
nav button.on{background:var(--surface-2);color:var(--text-primary);border-color:var(--line)}
b.critical{color:var(--critical)} b.warning{color:var(--warning)}
.tab{display:none;gap:16px}.tab.on{display:grid}
.pill{padding:2px 10px;border-radius:999px;font-size:12px;border:1px solid var(--line)}
.pill.warn{border-color:var(--warning);color:var(--warning)}.pill.ok{color:var(--good);border-color:var(--good)}
.need-admin{color:var(--text-secondary)}
.logbox{height:60vh;max-height:none}
.logbox .l{display:block}.logbox .e{color:var(--critical)}.logbox .w{color:var(--warning)}
.logbox mark{background:#fbb31555;color:inherit}
.grid2{display:grid;grid-template-columns:repeat(auto-fit,minmax(340px,1fr));gap:12px}
.mgrid{display:grid;grid-template-columns:repeat(auto-fill,minmax(190px,1fr));gap:12px;margin-top:8px}
.mcard{background:var(--surface-2);border-radius:8px;overflow:hidden;display:flex;flex-direction:column}
.mcard .pic{aspect-ratio:220/90;background:var(--surface-0) center/cover no-repeat;display:flex;align-items:center;justify-content:center;color:var(--text-secondary);font-size:12px}
.mcard .pic img{width:100%;height:100%;object-fit:cover;display:block}
.mcard .body{padding:8px 10px;display:grid;gap:2px}
.mcard .t{font-weight:600;overflow-wrap:anywhere}.mcard .s{color:var(--text-secondary);font-size:12px;overflow-wrap:anywhere}
.badge{display:inline-block;font-size:11px;padding:0 6px;border:1px solid var(--line);border-radius:999px;margin-right:4px;color:var(--text-secondary)}
.badge.good{color:var(--good);border-color:var(--good)}
.mcard a{color:var(--series-1);text-decoration:none;font-size:12px}
.bar{height:6px;background:var(--surface-2);border-radius:3px;overflow:hidden;margin-top:6px}
.bar i{display:block;height:100%;background:var(--series-1)}
</style>
</head>
<body>
<header><h1>Before The Dawn: konzola servera</h1>
  <nav id="nav"><button data-tab="t-over" class="on">Pregled</button><button data-tab="t-serv">Serveri</button><button data-tab="t-maps">Mape</button><button data-tab="t-perf">Performanse</button><button data-tab="t-hist">Povijest igrača</button>
    <button data-tab="t-play" class="adm-only" style="display:none">Igrači</button>
    <button data-tab="t-sus" class="adm-only" style="display:none">Sumnjivi</button>
    <button data-tab="t-logs" class="adm-only" style="display:none">Logovi</button>
    <button data-tab="t-hitch" class="adm-only" style="display:none">Hitchevi</button>
    <button data-tab="t-admin" id="adm-toggle" style="display:none">Admin</button></nav>
  <span class="pill" id="spawn-pill" style="display:none"></span>
  <span class="meta" id="meta">učitavam...</span></header>
<main>
<div class="tab on" id="t-over">
  <section class="tiles" id="tiles"></section>
  <section class="charts">
    <div class="card"><h2>CPU računala <span class="now" id="now-cpu"></span></h2><svg class="spark" id="ch-cpu"></svg></div>
    <div class="card"><h2>RAM računala <span class="now" id="now-mem"></span></h2><svg class="spark" id="ch-mem"></svg></div>
    <div class="card"><h2>Mreža <span class="now" id="now-net"></span></h2>
      <div class="legend"><span><i style="background:var(--series-1)"></i>ulaz</span><span><i style="background:var(--series-2)"></i>izlaz</span></div>
      <svg class="spark" id="ch-net" style="height:74px"></svg></div>
    <div class="card" style="grid-column:1/-1"><h2>CoD4 serveri: CPU <span class="now">% jedne jezgre po procesu</span></h2><div class="legend" id="lg-cpu"></div><svg class="spark" id="ch-scpu" style="height:130px"></svg></div>
    <div class="card" style="grid-column:1/-1"><h2>CoD4 serveri: RAM <span class="now">MB po procesu</span></h2><div class="legend" id="lg-mem"></div><svg class="spark" id="ch-smem" style="height:130px"></svg></div>
    <div class="card"><h2>Igrači ukupno <span class="now" id="now-players"></span></h2><svg class="spark" id="ch-players"></svg></div>
  </section>
  <section class="card" id="alerts-card" style="display:none"><h2>Upozorenja</h2><div id="alerts"></div></section>
  <section class="card"><h2>Trošak po zombiju i igraču (procjena)</h2><div id="cost"></div></section>
  <section class="card"><h2>Supervisor</h2><div id="sup"></div></section>
  <section class="card"><h2>Log supervisora</h2><pre class="log" id="log"></pre></section>
</div>
<div class="tab" id="t-serv">
  <section class="card"><h2>Stvaranje novih servera <span class="now" id="spawn-state"></span></h2>
    <div class="players">Pauza ne gasi postojeće servere: samo sprječava supervisor da pokrene nove game servere (lobiji čekaju) odnosno nove safe zone (autoscale). Stanje se pamti nakon restarta supervisora.</div>
    <div class="row" id="spawn-ctl" style="margin-top:8px"><span class="need-admin">Za upravljanje se prijavi kao admin (kartica Admin).</span></div></section>
  <section class="card"><h2>Verzija i ažuriranje <span class="now" id="upd-state"></span></h2>
    <div class="players">Serveri se ažuriraju iz izgrađenog releasea na GitHubu (mod.ff, iwd, zadnji commit). Instalacija čeka da nijedan meč ne traje, pa se safe zone restartaju.</div>
    <div id="upd-info" style="margin-top:6px"></div>
    <div class="row" id="upd-ctl" style="margin-top:8px"><span class="need-admin">Za upravljanje se prijavi kao admin (kartica Admin).</span></div></section>
  <section class="card"><h2>Safe zone (lobby serveri)</h2><div id="zones"></div></section>
  <section class="card"><h2>Game serveri</h2><div id="games"></div></section>
  <section class="card"><h2>Lobiji (čekaju server ili početak meča)</h2><div id="lobbies"></div></section>
  <section class="card adm-only" style="display:none"><h2>Upravljanje serverima</h2><div id="adm-servers"></div></section>
  <section class="card adm-only" style="display:none" id="adm-ctl"><h2>Postavke, boss i naredbe</h2>
    <div class="row"><b>Safe zone:</b><span id="zone-ctl"></span></div>
    <div class="row"><b>Server:</b><select id="ctl-srv"></select></div>
    <div class="row"><b>Cvar:</b><select id="ctl-cvar"></select><input id="ctl-val" type="number" style="width:100px"><span class="muted" id="ctl-range"></span>
      <button id="ctl-set">Postavi</button><span class="muted">vrijedi do kraja tog meča</span></div>
    <div class="row"><b>Boss:</b><select id="ctl-boss"><option>butcher</option><option>reaper</option><option>warlord</option><option>brood</option><option>tesla</option><option>behemoth</option><option>eye</option></select>
      <button id="ctl-spawn" class="danger">Spawnaj boss</button><span class="muted">samo dok traje val</span></div>
    <div class="row"><b>rcon:</b><select id="ctl-cmd"></select><input id="ctl-arg" placeholder="argument" size="24" maxlength="100"><button id="ctl-send">Pošalji</button></div>
  </section>
</div>
<div class="tab" id="t-hist">
  <section class="card"><h2>Igrači po danima <span class="now" id="ph-note"></span></h2>
    <div class="row"><label class="muted">Razdoblje <select id="ph-range"><option value="7">7 dana</option><option value="14">14 dana</option><option value="30" selected>30 dana</option><option value="90">90 dana</option></select></label>
      <label class="muted">Dan <select id="ph-day"></select></label>
      <button id="ph-prev">&larr;</button><button id="ph-next">&rarr;</button></div>
    <div class="legend"><span><i style="background:var(--series-1)"></i>vrh dana</span><span><i style="background:var(--series-2)"></i>prosjek</span></div>
    <svg class="spark" id="ph-days" style="height:150px"></svg>
    <div class="players">Klikni stupac za odabir dana. Brojevi dolaze iz supervisora i bilježe se stalno (jedan uzorak u minuti), neovisno o kartici Performanse. Prosjek je prosjek uzoraka dok je konzola radila, pa rupe ne računaju kao 0 igrača.</div></section>
  <section class="grid2">
    <div class="card"><h2>Odabrani dan po satima <span class="now" id="ph-hnote"></span></h2>
      <div class="legend"><span><i style="background:var(--series-1)"></i>prosjek</span><span><i style="background:var(--series-2)"></i>vrh</span></div>
      <svg class="spark" id="ph-hours" style="height:150px"></svg></div>
    <div class="card"><h2>Odabrani dan po minutama <span class="now" id="ph-mnote"></span></h2>
      <div class="legend"><span><i style="background:var(--series-1)"></i>igrači</span></div>
      <svg class="spark" id="ph-line" style="height:150px"></svg></div>
  </section>
  <section class="card"><h2>Po serveru, odabrani dan</h2><div id="ph-servers"></div></section>
</div>
<div class="tab" id="t-maps">
  <section class="tiles" id="maps-tiles"></section>
  <section class="card"><h2>Mape na našim serverima <span class="now" id="maps-count"></span></h2>
    <div class="players">Standardne mape, instalirane mape i mape iz rotacije servera.</div><div class="mgrid" id="maps-srv"></div></section>
  <section class="card"><h2>Katalog GameBanana (CoD4) <span class="now" id="cat-count"></span></h2>
    <div class="row"><input id="cat-filter" placeholder="Traži po imenu, autoru ili tagu..." style="min-width:260px"></div>
    <div class="players">Samo popis i pregledne slike: mape se ne preuzimaju ovdje. Instaliraju se kroz izbornik mapa u igri.</div>
    <div class="mgrid" id="maps-cat"></div><div class="row" style="margin-top:8px"><button id="cat-more" style="display:none">Prikaži još</button></div></section>
</div>
<div class="tab" id="t-play">
  <section class="card"><h2>Igrači</h2>
    <div class="row">
      <input id="adm-reason" placeholder="razlog (kick / ban)" size="30" maxlength="80">
      <label class="muted">ban minuta <input id="adm-minutes" type="number" min="0" value="60" style="width:80px"></label>
      <input id="pl-filter" placeholder="traži ime / GUID / IP" size="24">
      <span class="muted" id="adm-hint"></span></div>
    <div id="adm-players"></div></section>
  <section class="card"><h2>Banovi</h2><div id="adm-bans"></div></section>
</div>
<div class="tab" id="t-sus">
  <section class="card"><h2>Sumnjivi igrači <span class="now" id="sus-n"></span></h2>
    <div class="muted" style="margin-bottom:8px">Server sam ne kicka (osim ako je <code>btd_ac_autokick</code> uključen): bodove daju provjere u modu (snap, headshot postotak, zid, brzina ubijanja, nagli rast valute/XP, flood menija).
      Bodovi vrijede zadnjih sati koje podesiš u <code>anticheat.window_hours</code>. Kick i ban rade samo dok je igrač online; "Čist" briše njegove bodove.</div>
    <div id="sus-list"></div></section>
  <section class="card"><h2>Utišani u chatu</h2><div id="sus-mutes"></div></section>
</div>
<div class="tab" id="t-logs">
  <section class="card"><h2>Live log <span class="now" id="lg-state"></span></h2>
    <div class="row"><select id="lg-src"></select>
      <input id="lg-filter" placeholder="filter (tekst ili /regex/)" size="30">
      <button id="lg-pause">Pauza</button><button id="lg-clear">Očisti</button>
      <label class="muted"><input type="checkbox" id="lg-follow" checked> prati kraj</label>
      <label class="muted"><input type="checkbox" id="lg-errs"> samo greške/upozorenja</label>
      <label class="muted"><input type="checkbox" id="lg-chat"> samo chat</label>
      <button id="lg-dl">Spremi</button></div>
    <pre class="log logbox" id="lg-box"></pre></section>
</div>
<div class="tab" id="t-perf">
  <section class="card"><h2>Performanse (opcionalno) <span class="now" id="pf-state"></span></h2>
    <div class="players">Pokazuje može li procesor nositi još game servera: opterećenje svake jezgre, steal time VPS-a (hipervizor oduzima CPU), CPU svakog servera s jezgrom na kojoj radi, te hitcheve i broj igrača na istoj vremenskoj osi. Dok je ugašeno ne mjeri se ništa, nema povijesti, a ni GSC mjerenje frameova ne radi. Uključuje i isključuje admin; stanje se pamti u btd_data/perfmon.json.</div>
    <div class="row" style="margin-top:8px"><span id="pf-ctl"><span class="need-admin">Za uključivanje se prijavi kao admin (kartica Admin).</span></span>
      <select id="pf-win"><option value="600">zadnjih 10 min</option><option value="1800">30 min</option><option value="3600">60 min</option></select>
      <span class="muted" id="pf-probe"></span></div></section>
  <div id="pf-body" style="display:none">
  <section class="card"><h2>Jezgre: opterećenje <span class="now">% svake jezgre</span></h2><div class="legend" id="pf-lg-core"></div><svg class="spark" id="pf-core" style="height:130px"></svg>
    <div id="pf-cores" style="margin-top:8px"></div></section>
  <section class="card"><h2>Steal time VPS-a <span class="now" id="pf-steal-now"></span></h2>
    <div class="legend"><span><i style="background:var(--series-2)"></i>steal %</span><span><i style="background:var(--series-1)"></i>opterećenje %</span><span><i style="background:#0aac23"></i>iowait %</span></div>
    <svg class="spark" id="pf-steal" style="height:90px"></svg>
    <div class="players">Steal je dio vremena kad je virtualni procesor htio raditi, a domaćin ga nije dao ovoj VM-i. Stalno iznad par posto znači da je VPS preopterećen izvana i da dodatni serveri neće pomoći, bez obzira na naše jezgre.</div></section>
  <section class="card"><h2>CPU po serveru <span class="now">% jedne jezgre</span></h2><div class="legend" id="pf-lg-cpu"></div><svg class="spark" id="pf-cpu" style="height:130px"></svg></section>
  <section class="card"><h2>Hitchevi: odgovor na getstatus <span class="now">ms, crvene crte = zabilježen hitch</span></h2><div class="legend" id="pf-lg-ms"></div><svg class="spark" id="pf-ms" style="height:110px"></svg>
    <div class="players">Nema odgovora se crta kao 600 ms (istek čekanja).</div></section>
  <section class="card"><h2>Frame time u igri <span class="now">najdulji frame u prozoru, ms</span></h2><div class="legend" id="pf-lg-f"></div><svg class="spark" id="pf-f" style="height:110px"></svg>
    <div class="players" id="pf-f-note"></div></section>
  <section class="card"><h2>Igrači po serveru</h2><div class="legend" id="pf-lg-p"></div><svg class="spark" id="pf-p" style="height:90px"></svg></section>
  </div>
</div>
<div class="tab" id="t-hitch">
  <section class="card"><h2>Hitchevi servera <span class="now" id="hi-count"></span></h2>
    <div class="players">Bilježi se kad odgovor servera na getstatus kasni (iznad praga) ili ga nema. Server odgovara iz svog game framea, pa spor odgovor znači dugačak frame. Mjeri se svake 2 s, pa vrlo kratki zastoji između dva mjerenja ne vide se. Uz svaki događaj: mapa, wave, zombiji, igrači, botovi, CPU/RAM i zadnje linije game loga. Isto ide u log supervisora (WARNING HITCH) i u btd_data/hitches.jsonl.</div>
    <div id="hi-list"></div></section>
</div>
<div class="tab" id="t-admin">
  <section class="card" id="admin">
    <h2>Admin i moderacija</h2>
    <div id="adm-off" class="alert" style="display:none"></div>
    <form id="adm-login" class="row" autocomplete="off">
      <input id="adm-user" placeholder="korisnik" autocomplete="username">
      <input id="adm-pass" type="password" placeholder="lozinka" autocomplete="current-password">
      <button type="submit">Prijava</button>
    </form>
    <div class="adm-msg" id="adm-msg"></div>
    <div id="adm-panel" style="display:none">
      <div class="row"><span id="adm-who" class="muted"></span><button id="adm-logout">Odjava</button></div>
      <h2 style="margin-top:12px">Audit log</h2><div id="adm-audit"></div>
    </div>
  </section>
</div>
</main>
<div class="tip" id="tip"></div>
<script>
"use strict";
const $ = id => document.getElementById(id);
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const dash = '<span class="muted">-</span>';
function bytes(b){ if(b==null) return null; const u=["B","KB","MB","GB","TB"]; let i=0; while(b>=1024&&i<u.length-1){b/=1024;i++} return b.toFixed(b<10&&i?1:0)+" "+u[i]; }
function rate(b){ return b==null ? null : bytes(b)+"/s"; }
function pct(v){ return v==null ? null : v.toFixed(v<10?1:0)+" %"; }
function dur(s){ if(s==null) return null; s=Math.floor(s); const d=Math.floor(s/86400),h=Math.floor(s%86400/3600),m=Math.floor(s%3600/60);
  return d? d+"d "+h+"h" : h? h+"h "+m+"m" : m? m+"m "+(s%60)+"s" : s+"s"; }
const or = (v) => v==null ? dash : esc(v);

const STATE = {
  ready:["good","spreman"], idle:["good","čeka igrače"], in_match:["good","u meču"], starting:["warning","pokreće se"],
  ending:["warning","završava"], waiting:["warning","čeka supervisor"], full:["critical","nema slobodnog servera"],
  failed:["critical","greška"], unknown:["warning","nepoznato"], online:["good","online"], offline:["critical","offline"]
};
function status(s){ const [cls,label]=STATE[s]||["",s]; return '<span class="status '+cls+'">'+esc(label)+'</span>'; }
function hitchCell(h){
  if(!h) return dash;
  const cls={ok:"good",warn:"warning",crit:"critical"}[h.level]||"";
  const txt = h.lost ? "nema odgovora" : "max "+h.max_ms+" ms";
  return '<span class="status '+cls+'" title="Najsporiji odgovor u zadnjih 60 s; skokova u zadnjih '+h.window+' s: '+h.spikes+'">'+txt+'</span>'+(h.spikes?'<div class="players">skokova: '+h.spikes+'</div>':"");
}
function proc(p){ if(!p||p.pid==null) return [dash,dash]; return [or(pct(p.cpu)), or(bytes(p.rss))]; }
function plist(list){ if(!list||!list.length) return ""; return '<div class="players">'+list.map(p=>esc(p.name)+" ("+p.ping+" ms)").join(", ")+'</div>'; }
function table(head, rows, empty){
  if(!rows.length) return '<div class="muted">'+empty+'</div>';
  return '<table><thead><tr>'+head.map(h=>'<th'+(h[1]?' class="num"':'')+'>'+h[0]+'</th>').join("")+'</tr></thead><tbody>'+
    rows.map(r=>'<tr>'+r.map((c,i)=>'<td'+(head[i][1]?' class="num"':'')+'>'+c+'</td>').join("")+'</tr>').join("")+'</tbody></table>';
}

// One-axis line chart with a hover readout. series: [{key, color}], fmt: value formatter, max: fixed top or null.
function spark(svg, hist, series, fmt, max, marks){
  const W=svg.clientWidth||300, H=svg.clientHeight||90, pad=4;
  const vals = hist.flatMap(p=>series.map(s=>p[s.key])).filter(v=>v!=null);
  const top = max ?? Math.max(1, ...vals)*1.15;
  const n = Math.max(hist.length, 2), x=i=>pad+(W-2*pad)*i/(n-1), y=v=>H-pad-(H-2*pad)*Math.min(v,top)/top;
  let out = '<line x1="0" x2="'+W+'" y1="'+(H-pad)+'" y2="'+(H-pad)+'" stroke="#383838"/>';
  for(const s of series){
    let d="", pen=false;
    hist.forEach((p,i)=>{ const v=p[s.key]; if(v==null){pen=false;return} d+=(pen?"L":"M")+x(i).toFixed(1)+" "+y(v).toFixed(1); pen=true; });
    out += '<path d="'+d+'" fill="none" stroke="'+s.color+'" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/>';
  }
  for(const t of (marks||[])){ let bi=-1, bd=1e9; hist.forEach((p,i)=>{ const dd=Math.abs(p.t-t); if(dd<bd){bd=dd;bi=i} });
    if(bi>=0) out += '<line x1="'+x(bi).toFixed(1)+'" x2="'+x(bi).toFixed(1)+'" y1="0" y2="'+(H-pad)+'" stroke="#dc3c3d" stroke-width="1" opacity=".55"/>'; }
  out += '<line class="cross" x1="0" x2="0" y1="0" y2="'+H+'" stroke="#9c9c9c" stroke-width="1" visibility="hidden"/>';
  svg.setAttribute("viewBox","0 0 "+W+" "+H);
  svg.innerHTML = out;
  svg.onmousemove = e => {
    const r=svg.getBoundingClientRect(), i=Math.round((e.clientX-r.left-pad)/(W-2*pad)*(n-1));
    const p=hist[Math.max(0,Math.min(hist.length-1,i))]; if(!p) return;
    const c=svg.querySelector(".cross"); c.setAttribute("x1",x(i)); c.setAttribute("x2",x(i)); c.setAttribute("visibility","visible");
    const t=$("tip"); t.style.display="block"; t.style.left=(e.clientX+12)+"px"; t.style.top=(e.clientY+12)+"px";
    t.innerHTML = new Date(p.t*1000).toLocaleTimeString()+" · "+series.map(s=>(s.label?esc(s.label)+" ":"")+(fmt(p[s.key])??"-")).join(" · ");
  };
  svg.onmouseleave = () => { $("tip").style.display="none"; const c=svg.querySelector(".cross"); if(c) c.setAttribute("visibility","hidden"); };
}

const PAL=["#338ced","#e76624","#0aac23","#fbb315","#a56ee0","#2ec4b6","#e05297","#9c9c9c","#c9d13a","#7aa2f7"];
function procCharts(hist){
  for(const [pre,svgId,legId,fmt] of [["c:","ch-scpu","lg-cpu",v=>v==null?null:v.toFixed(0)+" %"],["m:","ch-smem","lg-mem",v=>v==null?null:v.toFixed(0)+" MB"]]){
    const seen=new Set(); hist.forEach(p=>Object.keys(p).forEach(k=>k.startsWith(pre)&&seen.add(k.slice(2))));
    const last=hist.length?hist[hist.length-1]:{}, names=[...seen].sort((a,b)=>((last[pre+b]||0)-(last[pre+a]||0))).slice(0,PAL.length);
    const series=names.map((n,i)=>({key:pre+n,color:PAL[i],label:n}));
    $(legId).innerHTML = names.length ? series.map(s=>'<span><i style="background:'+s.color+'"></i>'+esc(s.label)+' <b>'+(fmt(last[s.key])||"-")+'</b></span>').join("") : "nema pokrenutih servera";
    spark($(svgId), hist, series, fmt, pre==="c:"?null:null);
  }
}
function render(d){
  PF_ON = !!(d.perf && d.perf.enabled); pfStatus(d.perf);
  const h=d.host, s=d.summary;
  $("meta").textContent = h.name+" · "+h.os+" · "+h.cores+" jezgri · osvježeno "+new Date(d.time*1000).toLocaleTimeString()+(h.psutil?"":" · bez psutil");
  const tile=(label,value,sub)=>'<div class="tile"><div class="label">'+label+'</div><div class="value">'+value+'</div><div class="sub">'+(sub||"&nbsp;")+'</div></div>';
  $("tiles").innerHTML =
    tile("Igrači", s.players, "safe zone + mečevi") +
    tile("Safe zone", s.zones_online+" / "+s.zones, "online") +
    tile("Game serveri", s.games, "max "+d.supervisor.max_servers) +
    tile("Mečevi", s.matches, "u tijeku") +
    tile("Lobiji", s.lobbies, "otvoreni") +
    tile("Uptime računala", or(dur(h.uptime)), "disk slobodno "+(bytes(h.disk_free)??"-"));

  const hist=d.history||[];
  $("now-cpu").textContent = pct(h.cpu)??"-";
  $("now-mem").textContent = h.mem_total ? bytes(h.mem_used)+" / "+bytes(h.mem_total) : "-";
  $("now-net").textContent = h.net_in==null ? "nema podataka" : "↓ "+rate(h.net_in)+"  ↑ "+rate(h.net_out);
  $("now-players").textContent = s.players;
  spark($("ch-cpu"), hist, [{key:"cpu",color:"var(--series-1)"}], pct, 100);
  spark($("ch-mem"), hist, [{key:"mem",color:"var(--series-1)"}], pct, 100);
  spark($("ch-net"), hist, [{key:"net_in",color:"var(--series-1)",label:"ulaz"},{key:"net_out",color:"var(--series-2)",label:"izlaz"}], rate, null);
  procCharts(hist);
  spark($("ch-players"), hist, [{key:"players",color:"var(--series-1)"}], v=>v==null?null:String(v), null);

  $("zones").innerHTML = table(
    [["Ime"],["Status"],["Adresa"],["Mapa"],["Igrači",1],["Ping",1],["Hitch"],["CPU",1],["RAM",1]].concat(PF_ON?[["Jezgra"]]:[]),
    d.zones.map(z=>{ const [c,r]=proc(z.process); return [
      esc(z.name)+(z.hostname?'<div class="players">'+esc(z.hostname)+'</div>':"")+(z.core==null?"":'<div class="players">jezgra '+z.core+'</div>')+plist(z.player_list),
      status(z.online?"online":"offline"), esc(z.address), or(z.map),
      z.players==null?dash:z.players+(z.max_players?" / "+z.max_players:""), z.ping_ms==null?dash:z.ping_ms+" ms", hitchCell(z.hitch), c, r].concat(PF_ON?[coreCell(z)]:[]); }),
    "Nijedna safe zona nije upisana u console.zones.");

  $("games").innerHTML = table(
    [["Server"],["Status"],["Adresa"],["Mapa"],["Val",1],["Zombiji",1],["Igrači",1],["Uptime",1],["Heartbeat",1],["Ping",1],["Hitch"],["CPU",1],["RAM",1]].concat(PF_ON?[["Jezgra"],["Frame"]]:[]),
    d.games.map(g=>{ const [c,r]=proc(g.process); return [
      esc(g.id)+(g.request?'<div class="players">lobi '+esc(g.request)+'</div>':"")+'<div class="players">jezgra '+(g.core==null?"nije vezan":g.core)+'</div>'+plist(g.player_list),
      status(g.state), esc(g.address), or(g.map), g.wave||dash, g.zombies==null?dash:g.zombies,
      g.players+" / "+(g.slots||"?")+(g.reserved?' <span class="muted">(+'+g.reserved+' rez.)</span>':""),
      or(dur(g.uptime)), g.heartbeat_ago==null?dash:dur(g.heartbeat_ago)+" prije",
      g.ping_ms==null?dash:g.ping_ms+" ms", hitchCell(g.hitch), c, r].concat(PF_ON?[coreCell(g), frameCell(g.frame)]:[]); }),
    "Nema pokrenutih game servera. Supervisor ih pokreće kad netko otvori lobi.");

  $("lobbies").innerHTML = table(
    [["Lobi"],["Stanje"],["Mapa"],["Server"],["Osvježen",1]],
    d.lobbies.map(l=>[esc(l.name), status(l.state)+(l.reason?' <span class="muted">'+esc(l.reason)+'</span>':""),
      or(l.map), l.server_id?esc(l.server_id)+' <span class="muted">'+esc(l.address||"")+'</span>':dash,
      l.updated_ago==null?dash:dur(l.updated_ago)+" prije"]),
    "Nema otvorenih lobija.");

  const c=d.cost, f=(v,n)=>v==null?dash:v.toFixed(n);
  $("cost").innerHTML = table(
    [["Po zombiju (CPU)",1],["Po igraču (CPU)",1],["Prazan server (CPU)",1],["Po zombiju (RAM)",1],["Max zombija*",1],["Uzorci",1],["R²",1],["Stanje"]],
    [[f(c.cpu_per_zombie,3)+" %", f(c.cpu_per_player,2)+" %", f(c.cpu_base,1)+" %",
      c.mem_per_zombie_kb==null?dash:f(c.mem_per_zombie_kb,0)+" KB", c.max_zombies==null?dash:c.max_zombies,
      c.samples+(c.zombies_seen?' <span class="muted">(zombiji '+esc(c.zombies_seen)+')</span>':""), f(c.r2,2),
      c.ready?'<span class="status good">pouzdano</span>':'<span class="status warning">'+esc(c.note||"skupljam podatke")+'</span>']], "") +
    '<div class="players" style="margin-top:6px">CPU je u % jedne jezgre (CoD4 server vrti igru na jednoj jezgri). '+
    '*Max zombija = koliko ih jedan server nosi uz '+c.players_assumed+' igrača do '+c.cpu_target+' % jezgre. '+
    'Procjena se računa iz uzoraka svih game servera; pouzdanija je što se broj zombija više mijenjao. Zapisuje se u btd_data/cost.txt.</div>';

  const sp=d.supervisor, [sc,sr]=proc(sp.process);
  $("sup").innerHTML = table(
    [["PID"],["Uptime",1],["CPU",1],["RAM",1],["Portovi"],["Javni IP"],["Gasi prazan server nakon",1],["btd_data"]],
    [[sp.pid, or(dur(sp.uptime)), sc, sr, esc(sp.ports), esc(sp.public_ip), sp.idle_timeout+" s", '<span class="muted">'+esc(sp.data_dir)+'</span>']], "");

  spawnRender(d.spawn_paused||{});
  const logEl=$("log"), atBottom = logEl.scrollTop+logEl.clientHeight >= logEl.scrollHeight-4;
  logEl.textContent = (d.log||[]).join("\n");
  if(atBottom) logEl.scrollTop = logEl.scrollHeight;
}

let authLost = false;
async function tick(){
  if(authLost) return;
  try{
    const r = await fetch("api/status", {cache:"no-store"});
    if(r.status===401){
      // The browser did not send the console password with this call. Reloading the page makes it ask again
      // (and remember it); never more than once per 15 s so a wrong password cannot make a loop.
      const last = +(sessionStorage.getItem("btd401")||0);
      if(Date.now()-last > 15000){ sessionStorage.setItem("btd401", Date.now()); location.reload(); return; }
      authLost=true; $("meta").innerHTML = '<span class="err">Prijava na konzolu je istekla. Osvježi stranicu (F5) i prijavi se ponovno.</span>'; return;
    }
    if(!r.ok) throw new Error("HTTP "+r.status);
    const d = await r.json(); render(d); admInit(d);
  }catch(e){
    $("meta").innerHTML = '<span class="err">Supervisor ne odgovara ('+esc(e.message)+'). Pokušavam ponovno...</span>';
  }
}

// ---- performance tab (optional, off by default)
let PF_ON=false, pfSummary=null;
function affLabel(a){ const o=[]; let s=a[0],p=a[0]; for(const c of a.slice(1).concat([null])){ if(c!==null&&c===p+1){p=c;continue} o.push(s===p?""+s:s+"-"+p); s=p=c; } return o.join(","); }
function coreCell(e){
  if(e.core==null) return dash;
  const aff=e.affinity&&e.affinity.length&&pfSummary&&e.affinity.length<pfSummary.cores?' <span class="muted">(dozvoljeno '+esc(affLabel(e.affinity))+')</span>':"";
  return "jezgra "+e.core+aff;
}
function frameCell(f){ if(!f) return dash; const cls=f.max>100?"critical":f.max>50?"warning":"good";
  return '<span class="status '+cls+'" title="prosjek '+f.avg+' ms, '+f.over+' % frameova iznad 50 ms, '+f.fps+' fps">max '+f.max+' ms</span>'; }
function pfStatus(p){
  pfSummary=p||null;
  $("pf-state").innerHTML = p&&p.enabled ? '<span class="status good">uključeno</span>' : '<span class="status">isključeno</span>';
  $("pf-probe").textContent = p&&p.enabled ? (p.frame_probe ? (p.probe||"frame probe: čeka server") : "frame probe isključen u konfiguraciji") : "";
  if(!p||!p.enabled) $("pf-body").style.display="none";
  pfCtl();
}
function pfCtl(){
  const on=pfSummary&&pfSummary.enabled;
  $("pf-ctl").innerHTML = (me&&me.role==="admin") ? btn(on?"Isključi praćenje":"Uključi praćenje",{action:on?"perfmon_off":"perfmon_on"},on?"danger":"")
    : '<span class="need-admin">Za uključivanje se prijavi kao admin (kartica Admin).</span>';
}
let pfBusy=false;
async function pfLoad(){
  if(pfBusy||!pfSummary||!pfSummary.enabled) return; pfBusy=true;
  try{
    const r=await fetch("api/perf?window="+$("pf-win").value,{cache:"no-store"}); if(!r.ok) return; const d=await r.json();
    if(!d.enabled||!d.points||!d.points.length){ $("pf-body").style.display="none"; return; }
    $("pf-body").style.display="";
    const pts=d.points, last=pts[pts.length-1], n=(last.cores||[]).length, ids=new Set();
    pts.forEach(p=>Object.keys(p.srv).forEach(k=>ids.add(k)));
    const names=[...ids].sort((a,b)=>((last.srv[b]&&last.srv[b].c)||0)-((last.srv[a]&&last.srv[a].c)||0));
    const rows=pts.map(p=>{ const o={t:p.t,load:p.load,steal_t:p.steal_t,iow:p.iow};
      (p.cores||[]).forEach((v,i)=>o["k"+i]=v);
      for(const id of names){ const v=p.srv[id]; if(!v) continue; o["c:"+id]=v.c; o["l:"+id]=v.ms==null?null:(v.ms<0?600:v.ms); o["f:"+id]=v.f; o["p:"+id]=v.p; }
      return o; });
    const marks=(d.hitches||[]).map(h=>h.t);
    const ser=pre=>names.map((id,i)=>({key:pre+id,color:PAL[i%PAL.length],label:id}));
    const leg=(el,series,fmtv)=>{ $(el).innerHTML=series.length?series.map(s=>'<span><i style="background:'+s.color+'"></i>'+esc(s.label)+' <b>'+(fmtv(rows[rows.length-1][s.key])||"-")+'</b></span>').join(""):"nema podataka"; };
    const ms=v=>v==null?null:v.toFixed(0)+" ms", pc=v=>v==null?null:v.toFixed(0)+" %", num=v=>v==null?null:""+v;
    const cs=[...Array(n).keys()].map(i=>({key:"k"+i,color:PAL[i%PAL.length],label:"jezgra "+i}));
    leg("pf-lg-core",cs,pc); spark($("pf-core"),rows,cs,pc,100,marks);
    const byCore={}; for(const id of names){ const v=last.srv[id]; if(v&&v.k!=null&&v.c!=null) (byCore[v.k]=byCore[v.k]||[]).push([id,v.c]); }
    $("pf-cores").innerHTML = table([["Jezgra",1],["Opterećenje",1],["Steal",1],["Serveri na jezgri"],["Zbroj servera",1]], cs.map((c,i)=>{
      const on=byCore[i]||[], sum=on.reduce((a,x)=>a+x[1],0), hot=sum>=90||(last.cores[i]||0)>=90;
      return [i, '<span class="'+((last.cores[i]||0)>=90?"err":"")+'">'+(pc(last.cores[i])||"-")+'</span>', pc(last.steal[i])||"-",
        on.length?on.map(x=>esc(x[0])+' <span class="muted">'+x[1].toFixed(0)+' %</span>').join(", "):'<span class="muted">nema</span>',
        '<span class="'+(hot?"err":"")+'">'+sum.toFixed(0)+' %'+(on.length>1&&hot?" · dijele jezgru":"")+'</span>']; }), "Nema podataka.");
    const warn=pfSummary.steal_warn;
    $("pf-steal-now").innerHTML = last.steal_t==null?"":'<span class="'+(last.steal_t>=warn?"err":"")+'">steal '+last.steal_t.toFixed(1)+' %</span> · iowait '+(last.iow==null?"-":last.iow.toFixed(1))+' %';
    const pc1=v=>v==null?null:v.toFixed(1)+" %";
    spark($("pf-steal"),rows,[{key:"steal_t",color:"var(--series-2)",label:"steal"},{key:"load",color:"var(--series-1)",label:"opt."},{key:"iow",color:"#0aac23",label:"iowait"}],pc1,100);
    const sc=ser("c:"); leg("pf-lg-cpu",sc,pc); spark($("pf-cpu"),rows,sc,pc,100);
    const sl=ser("l:"); leg("pf-lg-ms",sl,ms); spark($("pf-ms"),rows,sl,ms,null,marks);
    const sf=ser("f:"); const anyF=rows.some(r=>sf.some(s=>r[s.key]!=null));
    leg("pf-lg-f",sf,ms); spark($("pf-f"),rows,sf,ms,null,marks);
    $("pf-f-note").textContent = anyF ? "Iznad 50 ms server ne drži 20 fps (sv_fps). Izvor: btd_general/_perflog.gsc, prozor mjerenja je nekoliko sekundi."
      : (pfSummary.frame_probe ? "Još nema podataka s game servera (treba rcon lozinka, novi build moda i server u meču)." : "GSC mjerenje je isključeno u konfiguraciji (perfmon.frame_probe).");
    const sp=ser("p:"); leg("pf-lg-p",sp,num); spark($("pf-p"),rows,sp,num,null);
  }catch(e){} finally{ pfBusy=false; }
}
setInterval(()=>{ if(document.getElementById("t-perf").classList.contains("on")) pfLoad(); }, 3000);

// ---- hitch log (admin)
async function hitchLoad(){
  try{
    const r=await fetch("api/admin/hitches"); if(!r.ok) return; const d=await r.json();
    const ev=d.events.slice().reverse();
    $("hi-count").textContent = ev.length+" događaja";
    const f=(k,v)=>v==null?"":'<span class="muted">'+k+'</span> '+esc(v)+' ';
    $("hi-list").innerHTML = ev.length ? ev.map(e=>'<div class="alert" style="border-color:var(--'+(e.level==="crit"?"critical":"warning")+')">'
      + '<b>'+new Date(e.t*1000).toLocaleTimeString()+'</b> '+esc(e.server)+' · '+(e.kind==="no_reply"?"nema odgovora":"odgovor "+e.ms+" ms")+'<br>'
      + f("mapa",e.map)+f("stanje",e.state)+f("wave",e.wave)+f("zombiji",e.zombies)+f("igrači",e.players)+f("botovi",e.bots)+f("slotovi",e.slots)
      + f("CPU %",e.cpu_pct)+f("RAM MB",e.rss_mb)+f("CPU računala",e.host_cpu)+f("heartbeat s",e.heartbeat_age_s)+f("uptime s",e.uptime_s)
      + (e.log&&e.log.length?'<pre class="log" style="max-height:120px;margin-top:4px">'+esc(e.log.join("\n"))+'</pre>':"")+'</div>').join("")
      : '<div class="muted">Nema zabilježenih hitcheva.</div>';
  }catch(e){}
}
setInterval(()=>{ if(document.getElementById("t-hitch").classList.contains("on")) hitchLoad(); }, 3000);
// ---- maps tab
let mapsData=null, catShown=60;
function ago(t){ if(!t) return dash; const s=Date.now()/1000-t; return s<90?"upravo":dur(s)+" prije"; }
function mstat(m){
  return m.played ? '<div class="s">Odigrano: <b>'+m.played+'</b> · zadnji put: '+ago(m.last_played)+'<br>Prosj. wave: '+m.avg_wave+' (najbolji '+m.best_wave+') · prosj. trajanje: '+m.avg_minutes+' min</div>'
    : '<div class="s">Još nije igrana</div>';
}
function mcard(m){
  const pic = m.preview ? '<img loading="lazy" referrerpolicy="no-referrer" src="'+esc(m.preview)+'" alt="" onerror="this.replaceWith(document.createTextNode(\'nema slike\'))">' : 'nema slike';
  const badges = (m.kind==="stock"?'<span class="badge">standardna</span>':m.kind==="installed"?'<span class="badge good">instalirana</span>':"")
    + (m.rotation?'<span class="badge good">u rotaciji</span>':"") + (m.installed?'<span class="badge good">instalirana</span>':"");
  return '<div class="mcard"><div class="pic">'+pic+'</div><div class="body"><div class="t">'+esc(m.title||m.name)+'</div>'
    + (m.map?'<div class="s">'+esc(m.map)+'</div>':"") + (m.author?'<div class="s">'+esc(m.author)+'</div>':"")
    + '<div>'+badges+'</div>' + (m.played!=null?mstat(m):"") + (m.url?'<a href="'+esc(m.url)+'" target="_blank" rel="noopener noreferrer">GameBanana</a>':"")
    + (m.tags&&m.tags.length?'<div class="s">'+m.tags.map(esc).join(", ")+'</div>':"") + '</div></div>';
}
function mapsRender(){
  if(!mapsData) return;
  const sm=mapsData.summary;
  $("maps-tiles").innerHTML = '<div class="tile"><div class="label">Instalirane mape</div><div class="value">'+sm.installed+'</div><div class="sub">preuzete s GameBanane</div></div>'
    + '<div class="tile"><div class="label">Odigrano mečeva</div><div class="value">'+sm.total_played+'</div><div class="sub">na '+sm.maps_played+' mapa</div></div>'
    + '<div class="tile" style="grid-column:span 2"><div class="label">Najigranije mape</div><div class="value" style="font-size:16px">'
    + (sm.top.length ? sm.top.map(t=>esc(t.title)+" ("+t.played+")").join(", ") : dash) + '</div></div>';
  $("maps-srv").innerHTML = mapsData.servers.map(mcard).join("") || '<div class="muted">Nema mapa.</div>';
  $("maps-count").textContent = mapsData.servers.length+" mapa";
  const q=$("cat-filter").value.trim().toLowerCase();
  const list = mapsData.catalog.filter(m=>!q || (m.name+" "+m.author+" "+m.tags.join(" ")).toLowerCase().includes(q));
  $("cat-count").textContent = list.length+" / "+mapsData.catalog.length;
  $("maps-cat").innerHTML = list.slice(0,catShown).map(mcard).join("") || '<div class="muted">'+(mapsData.cache?"Nema rezultata.":"Katalog nije dostupan (nema maps.json).")+'</div>';
  $("cat-more").style.display = list.length>catShown ? "" : "none";
}
async function mapsLoad(){
  try{ const r=await fetch("api/maps"); if(r.ok){ mapsData=await r.json(); mapsRender(); } }catch(e){}
}
document.addEventListener("DOMContentLoaded", ()=>{
  $("cat-filter").oninput = ()=>{ catShown=60; mapsRender(); };
  $("cat-more").onclick = ()=>{ catShown+=60; mapsRender(); };
});
// ---- player history (always-on, /api/players)
let phDays = [], phSel = null;
function phBars(svg, items, cfg){
  // items: [{label, a, b, tip, key}] a = bar value, b = marker value (or null)
  const W=svg.clientWidth||600, H=svg.clientHeight||150, pad=4, bot=16, n=Math.max(items.length,1);
  const top=Math.max(1,...items.map(i=>Math.max(i.a||0,i.b||0)))*1.15, bw=(W-2*pad)/n, y=v=>H-bot-(H-bot-pad)*v/top;
  let out='<line x1="0" x2="'+W+'" y1="'+(H-bot)+'" y2="'+(H-bot)+'" stroke="#383838"/>';
  const every=Math.max(1,Math.ceil(items.length/Math.max(4,Math.floor(W/46))));
  items.forEach((it,i)=>{
    const x=pad+i*bw, sel=cfg.sel&&cfg.sel===it.key;
    if(it.a!=null) out+='<rect x="'+(x+1).toFixed(1)+'" y="'+y(it.a).toFixed(1)+'" width="'+Math.max(1,bw-2).toFixed(1)+'" height="'+Math.max(0,H-bot-y(it.a)).toFixed(1)+'" fill="'+cfg.colorA+'"'+(sel?' stroke="#efefef"':'')+' opacity="'+(sel||!cfg.sel?1:.7)+'" data-i="'+i+'"/>';
    if(it.b!=null) out+='<line x1="'+(x+1).toFixed(1)+'" x2="'+(x+bw-1).toFixed(1)+'" y1="'+y(it.b).toFixed(1)+'" y2="'+y(it.b).toFixed(1)+'" stroke="'+cfg.colorB+'" stroke-width="2"/>';
    if(i%every===0) out+='<text x="'+(x+bw/2).toFixed(1)+'" y="'+(H-3)+'" font-size="10" fill="#9c9c9c" text-anchor="middle">'+esc(it.label)+'</text>';
  });
  out+='<text x="'+pad+'" y="11" font-size="10" fill="#9c9c9c">'+Math.round(top/1.15)+'</text>';
  svg.setAttribute("viewBox","0 0 "+W+" "+H); svg.innerHTML=out;
  svg.onmousemove=e=>{ const r=svg.getBoundingClientRect(), i=Math.floor((e.clientX-r.left-pad)/bw), it=items[i]; const t=$("tip");
    if(!it){ t.style.display="none"; return; } t.style.display="block"; t.style.left=(e.clientX+12)+"px"; t.style.top=(e.clientY+12)+"px"; t.innerHTML=it.tip; svg.style.cursor=cfg.onpick?"pointer":""; };
  svg.onmouseleave=()=>{ $("tip").style.display="none"; };
  svg.onclick=e=>{ if(!cfg.onpick) return; const r=svg.getBoundingClientRect(), i=Math.floor((e.clientX-r.left-pad)/bw); if(items[i]) cfg.onpick(items[i].key); };
}
async function phLoad(){
  try{
    const r=await fetch("api/players?days="+$("ph-range").value,{cache:"no-store"}); if(!r.ok) return; const d=await r.json();
    phDays=d.days; $("ph-note").textContent = "čuva se "+d.keep_days+" dana, uzorak svake "+d.interval+" s";
    const sel=$("ph-day"); const keep=phSel;
    sel.innerHTML=phDays.slice().reverse().map(x=>'<option value="'+x.day+'">'+x.day+'</option>').join("");
    phSel = phDays.some(x=>x.day===keep) ? keep : (phDays.length?phDays[phDays.length-1].day:null);
    if(phSel) sel.value=phSel;
    phDraw(); phLoadDay();
  }catch(e){}
}
function phDraw(){
  if(!phDays.length){ $("ph-days").innerHTML='<text x="10" y="30" fill="#9c9c9c">Još nema podataka.</text>'; return; }
  phBars($("ph-days"), phDays.map(x=>({key:x.day,label:x.day.slice(5),a:x.peak,b:x.avg,
    tip:esc(x.day)+" · vrh "+x.peak+(x.peak_at?" u "+new Date(x.peak_at*1000).toLocaleTimeString([],{hour:"2-digit",minute:"2-digit"}):"")+" · prosjek "+x.avg+" · s igračima "+dur(x.active_min*60)})),
    {colorA:"var(--series-1)",colorB:"var(--series-2)",sel:phSel,onpick:day=>{ phSel=day; $("ph-day").value=day; phDraw(); phLoadDay(); }});
}
async function phLoadDay(){
  if(!phSel) return;
  try{
    const r=await fetch("api/players?day="+encodeURIComponent(phSel),{cache:"no-store"}); if(!r.ok) return; const d=await r.json();
    $("ph-hnote").textContent=d.day; $("ph-mnote").textContent=d.summary.samples+" uzoraka";
    phBars($("ph-hours"), d.hours.map(h=>({key:h.h,label:String(h.h),a:h.avg,b:h.peak,
      tip:(h.h+":00")+(h.n?" · prosjek "+h.avg+" · vrh "+h.peak:" · nema podataka")})), {colorA:"var(--series-1)",colorB:"var(--series-2)"});
    const pts=d.series.map(s=>({t:s[0],now:s[1],peak:s[2]}));
    if(pts.length>1) spark($("ph-line"), pts, [{key:"peak",color:"var(--series-1)",label:"vrh"}], v=>v==null?null:String(v), null);
    else $("ph-line").innerHTML='<text x="10" y="30" fill="#9c9c9c">Nema podataka za ovaj dan.</text>';
    $("ph-servers").innerHTML=table([["Server"],["Vrh",1],["Prosjek",1]], d.servers.map(s=>[esc(s.id),s.peak,s.avg]), "Nitko nije bio online.");
  }catch(e){}
}
function phStep(k){ const i=phDays.findIndex(x=>x.day===phSel), j=i+k; if(i>=0&&phDays[j]){ phSel=phDays[j].day; $("ph-day").value=phSel; phDraw(); phLoadDay(); } }
document.addEventListener("DOMContentLoaded", ()=>{
  $("ph-range").onchange=phLoad; $("ph-day").onchange=()=>{ phSel=$("ph-day").value; phDraw(); phLoadDay(); };
  $("ph-prev").onclick=()=>phStep(-1); $("ph-next").onclick=()=>phStep(1);
});
setInterval(()=>{ if($("t-hist").classList.contains("on")) phLoad(); }, 60000);
// ---- admin and moderation (only when the supervisor has console.admin enabled)
let adminOn = false, adminOpen = false, me = null;
function admOnly(on){ document.querySelectorAll(".adm-only").forEach(e=>e.style.display = on ? "" : "none"); if(!on){ lgStop(); const a=document.querySelector("#nav .on"); if(a&&a.classList.contains("adm-only")) showTab("t-admin"); } }
function showTab(id){
  document.querySelectorAll(".tab").forEach(t=>t.classList.toggle("on", t.id===id));
  document.querySelectorAll("#nav button").forEach(b=>b.classList.toggle("on", b.dataset.tab===id));
  adminOpen = ["t-play","t-logs","t-admin","t-serv"].includes(id) && adminOn;
  if(adminOpen) admRefresh();
  if(id==="t-logs") lgStart(); else lgStop();
  if(id==="t-maps") mapsLoad();
  if(id==="t-hist") phLoad();
  if(id==="t-hitch") hitchLoad();
  if(id==="t-perf"){ pfCtl(); pfLoad(); }
  history.replaceState(null,"","#"+id);
}
// ---- spawn pause
function spawnRender(sp){
  const any = sp.game||sp.zone, pill=$("spawn-pill");
  pill.style.display=""; pill.className="pill "+(any?"warn":"ok");
  pill.textContent = any ? "stvaranje servera: PAUZIRANO ("+[sp.game?"game":"",sp.zone?"lobby/zone":""].filter(Boolean).join(", ")+")" : "stvaranje servera: aktivno";
  $("spawn-state").innerHTML = '<span class="status '+(any?"warning":"good")+'">'+(any?"pauzirano":"aktivno")+'</span>';
}
function spawnCtl(st){
  if(st.role!=="admin"){ $("spawn-ctl").innerHTML='<span class="need-admin">Samo admin može pauzirati stvaranje servera.</span>'; return; }
  const sp=st.spawn_paused||{};
  $("spawn-ctl").innerHTML = [["game","Game serveri"],["zone","Lobby / safe zone"]].map(([k,n])=>
    btn((sp[k]?"Nastavi: ":"Pauziraj: ")+n,{action:sp[k]?"spawn_resume":"spawn_pause",kind:k},sp[k]?"":"danger")).join("") +
    btn(sp.game&&sp.zone?"Nastavi sve":"Pauziraj sve",{action:sp.game&&sp.zone?"spawn_resume":"spawn_pause",kind:"all"},"");
}
// ---- version and updates
function updRender(st){
  const u=st.update; if(!u) return;
  const inst=u.installed, av=u.available;
  const utd=u.up_to_date;   // true | false | null (nepoznato)
  const cls = u.last_error&&utd===null ? "critical" : (utd===true?"good":(utd===false?"warning":"warning"));
  const verdict = utd===true ? "✔ NAJNOVIJA VERZIJA" : (utd===false ? "⚠ DOSTUPNO AŽURIRANJE" : "? VERZIJA NEPOZNATA");
  $("upd-state").innerHTML = '<span class="status '+(u.last_error?"critical":(u.pending?"warning":"good"))+'">'+
    (!u.enabled?"isključeno":(u.pending?"čeka: "+esc(u.pending.waiting_for||"mir"):(u.working?esc(u.working):(utd===true?"najnovije":"dostupno ažuriranje"))))+'</span>';
  const line=(k,v)=>'<div><span class="muted">'+k+':</span> '+v+'</div>';
  const ver=x=>esc(x.tag||"?")+" · "+esc((x.commit||"").slice(0,7));
  $("upd-info").innerHTML =
    '<div class="status '+cls+'" style="font-size:1.1em;margin-bottom:6px">'+verdict+
      (utd===false&&av?' <span class="muted">(instalirano '+(inst?ver(inst):"?")+' → dostupno '+ver(av)+')</span>':"")+'</div>' +
    line("Instalirana verzija", inst?ver(inst):esc(u.version)) +
    line("Zadnji build (izgrađen)", inst&&inst.built?esc(inst.built):'<span class="muted">nepoznato</span>') +
    line("Zadnja primjena na serveru", inst&&inst.applied?esc(inst.applied):'<span class="muted">nikad (preko updatera)</span>') +
    (av?line("Najnovija dostupna", ver(av)+' <span class="muted">(izgrađena '+esc(av.built||"?")+', objavljena '+esc(av.published||"?")+', '+Math.round((av.size||0)/1048576)+' MB)</span>'):line("Najnovija dostupna",'<span class="muted">još nije provjereno</span>')) +
    line("Zadnja provjera", esc(u.last_check||"nikad")+" · repo "+esc(u.repo)) +
    (u.last_error?'<div class="status critical">'+esc(u.last_error)+'</div>':"") +
    (u.failed&&u.failed.length?line("Neuspjeli buildovi", esc(u.failed.join(", "))):"");
  if(st.role!=="admin") return;
  const upToDate = utd===true;
  $("upd-ctl").innerHTML = btn("Provjeri sada",{action:"update_check"}) +
    btn(upToDate?"Primijeni (nema novog)":"Instaliraj kad nema meča",{action:"update_apply"},upToDate?"":"danger") +
    btn("Automatski: "+(u.auto?"UKLJUČENO (isključi)":"isključeno (uključi)"),{action:u.auto?"update_auto_off":"update_auto_on"}) +
    (u.enabled?"":' <span class="muted">updates.enabled je false u supervisor.json</span>');
}
// ---- live log (server-sent events)
const lg = {es:null, src:"", lines:[], paused:false, pending:0};
const LG_MAX = 5000;
function lgState(t){ $("lg-state").textContent = t ?? (lg.es ? (lg.paused ? "pauzirano ("+lg.pending+" novih)" : "uživo · "+lg.lines.length+" linija") : "isključeno"); }
// CoD4 writes chat to games_mp.log as "<time> say;<guid>;<slot>;<name>;<text>" (sayteam for team chat).
const CHAT_RE = /^\s*(\d+:\d+\s+)?(say|sayteam);([^;]*);(\d+);([^;]*);(.*)$/;
function chatLine(l){ const m=CHAT_RE.exec(l); return m ? (m[1]||"")+(m[2]==="sayteam"?"[tim] ":"")+m[5].replace(/\^[0-9:;]/g,"")+": "+m[6].replace(/[\x00-\x1f]/g,"") : null; }
function lgMatcher(){
  const f=$("lg-filter").value, errs=$("lg-errs").checked; let re=null;
  if($("lg-chat").checked){ const base=lgMatcher2(f,errs); return l=>{ const c=chatLine(l); return c!==null && base(c); }; }
  return lgMatcher2(f,errs);
}
function lgMatcher2(f, errs){ let re=null;
  if(f.length>2 && f[0]==="/" && f.endsWith("/")){ try{ re=new RegExp(f.slice(1,-1),"i"); }catch(e){} }
  const low=f.toLowerCase();
  return l => (!errs || /\b(ERROR|WARN(ING)?|CRITICAL|Exception|Traceback)\b/i.test(l)) && (!f || (re ? re.test(l) : l.toLowerCase().includes(low)));
}
function lgLine(l, m){
  if($("lg-chat").checked){ const c=chatLine(l); if(c!==null) return '<span class="l">'+esc(c)+'</span>'; }
  const cls = /\b(ERROR|CRITICAL|Exception|Traceback)\b/.test(l) ? "e" : /\bWARN(ING)?\b/.test(l) ? "w" : "";
  return '<span class="l '+cls+'">'+esc(l)+'</span>';
}
function lgRedraw(){
  const box=$("lg-box"), m=lgMatcher();
  box.innerHTML = lg.lines.filter(m).slice(-1500).map(lgLine).join("");
  lg.pending=0; if($("lg-follow").checked) box.scrollTop=box.scrollHeight; lgState();
}
function lgStop(){ if(lg.es){ lg.es.close(); lg.es=null; } lgState(); }
function lgStart(){
  lgStop(); const src=$("lg-src").value; if(!src || !adminOn) return;
  if(src!==lg.src){ lg.lines=[]; $("lg-box").innerHTML=""; } lg.src=src;
  const es = lg.es = new EventSource("api/admin/logstream?name="+encodeURIComponent(src));
  es.onmessage = ev => {
    const line = JSON.parse(ev.data); lg.lines.push(line);
    if(lg.lines.length>LG_MAX) lg.lines.splice(0, lg.lines.length-LG_MAX);
    if(lg.paused){ lg.pending++; lgState(); return; }
    if(lgMatcher()(line)){
      const box=$("lg-box"); box.insertAdjacentHTML("beforeend", lgLine(line));
      while(box.childElementCount>1500) box.removeChild(box.firstChild);
      if($("lg-follow").checked) box.scrollTop=box.scrollHeight;
    }
    lgState();
  };
  es.onerror = () => { lgState("veza prekinuta, ponovno spajanje..."); };
}
async function api(path, body){
  const opt = body===undefined ? {cache:"no-store"} :
    {method:"POST", headers:{"Content-Type":"application/json","X-BTD-Admin":"1"}, body:JSON.stringify(body)};
  const r = await fetch(path, opt), j = await r.json().catch(()=>({}));
  if(!r.ok){ const e=new Error(j.error||("HTTP "+r.status)); e.code=r.status; throw e; }
  return j;
}
function admMsg(text, bad){ $("adm-msg").innerHTML = text ? '<span class="'+(bad?"err":"")+'">'+esc(text)+'</span>' : ""; }
const btn = (label, data, cls) => '<button class="'+(cls||"")+'" data-a="'+esc(JSON.stringify(data))+'">'+label+'</button> ';

function ctlRender(st){
  const keep=$("ctl-srv").value;
  $("ctl-srv").innerHTML = '<option value="all">svi game serveri (samo cvar)</option>'+st.servers.map(x=>'<option value="'+esc(x.id)+'">'+esc(x.name)+" ("+esc(x.id)+")</option>").join("");
  if(keep) $("ctl-srv").value=keep;
  if(!$("ctl-cvar").options.length){
    $("ctl-cvar").innerHTML = Object.keys(st.allowed_settings||{}).map(k=>'<option>'+esc(k)+'</option>').join("");
    $("ctl-cmd").innerHTML = (st.rcon_allowed||[]).map(k=>'<option>'+esc(k)+'</option>').join("");
  }
  const lim=(st.allowed_settings||{})[$("ctl-cvar").value]; $("ctl-range").textContent = lim ? lim[0]+" do "+lim[1] : "";
  $("zone-ctl").innerHTML = st.auto_zones==null ? ' <span class="muted">autoscale nije uključen</span>' :
    ' '+btn("Pokreni novu zonu",{action:"zone_start"}) + st.auto_zones.map(z=>btn("Ugasi "+esc(z),{action:"zone_stop",server:z},"danger")).join("");
}
function admRender(st){
  me = st; ctlRender(st); pfCtl(); updRender(st);
  $("adm-login").style.display = "none"; $("adm-panel").style.display = "";
  admOnly(true);
  spawnCtl(st);
  $("adm-who").textContent = "Prijavljen: "+st.user+" ("+(st.role==="admin"?"admin":"moderator")+")";
  $("adm-hint").textContent = st.role==="admin" ? "ban minuta 0 = trajno" : "moderator: ban do "+st.mod_max_ban_minutes+" min";
  const adm = st.role==="admin";
  $("adm-servers").innerHTML = table([["Server"],["Igrača",1],["Radnje"]], st.servers.map(s=>[
    esc(s.name)+' <span class="muted">'+esc(s.id)+'</span>'+(s.error?'<div class="err">'+esc(s.error)+'</div>':""),
    s.players.length,
    btn("Poruka svima",{action:"say",server:s.id}) + (adm ? btn("Restart meča",{action:"restart_match",server:s.id},"danger") +
      (s.kind==="game" ? btn("Ugasi server",{action:"stop_server",server:s.id},"danger") : "") : "")]), "Nema servera.");
  const q=($("pl-filter").value||"").toLowerCase(), rows=[];
  st.servers.forEach(s=>s.players.filter(p=>!q||[p.name,p.guid,p.ip].some(v=>String(v).toLowerCase().includes(q))).forEach(p=>rows.push([esc(s.name), p.slot, esc(p.name), esc(p.guid), esc(p.ip), p.ping,
    btn("Poruka",{action:"tell",server:s.id,slot:p.slot,guid:p.guid}) + btn("Kick",{action:"kick",server:s.id,slot:p.slot,guid:p.guid},"danger") +
    btn("Ban",{action:"ban",server:s.id,slot:p.slot,guid:p.guid},"danger")])));
  $("adm-players").innerHTML = table([["Server"],["Slot",1],["Ime"],["GUID"],["IP"],["Ping",1],["Radnje"]], rows, "Nema igrača.");
  const when = t => new Date(t*1000).toLocaleString();
  const sus = st.suspects||[], online = {};
  st.servers.forEach(s=>s.players.forEach(p=>online[p.guid]={s:s,p:p}));
  $("sus-n").textContent = sus.length ? sus.length+" igrača" : "";
  $("sus-list").innerHTML = table([["Igrač"],["GUID"],["Bodovi",1],["Sigurnost",1],["Po vrsti"],["Zadnji događaji"],["Radnje"]], sus.map(x=>{
    const o = online[x.guid], tag = x.points>=30?"critical":x.points>=15?"warning":"";
    return [esc(x.name)+(o?' <span class="muted">('+esc(o.s.name)+')</span>':' <span class="muted">offline</span>'),
      esc(x.guid), '<b class="'+tag+'">'+x.points+'</b>', x.confidence+" % ("+x.signals+")",
      Object.keys(x.kinds).map(k=>esc(k)+" "+x.kinds[k]).join(", "),
      x.recent.slice().reverse().slice(0,4).map(e=>new Date(e.t*1000).toLocaleTimeString()+" "+esc(e.kind)+": "+esc(e.detail)).join("<br>"),
      (o ? btn("Kick",{action:"kick",server:o.s.id,slot:o.p.slot,guid:x.guid},"danger") + btn("Ban",{action:"ban",server:o.s.id,slot:o.p.slot,guid:x.guid},"danger") : "") +
        btn("Čist",{action:"ac_clear",guid:x.guid})];
  }), "Nema sumnjivih igrača.");
  $("sus-mutes").innerHTML = table([["Igrač"],["GUID"],["Do"],["Utišavanja",1],["Radnje"]], (st.chat_mutes||[]).map(m=>[
    esc(m.name), esc(m.guid), when(m.until), m.mutes, btn("Skini",{action:"chat_unmute",guid:m.guid})]), "Nitko nije utišan.");
  $("adm-bans").innerHTML = table([["Igrač"],["GUID"],["Razlog"],["Banirao"],["Ističe"],["Radnje"]], st.bans.map(b=>[
    esc(b.name), esc(b.guid), esc(b.reason), esc(b.by), b.until?when(b.until):"trajno",
    adm ? btn("Skini ban",{action:"unban",guid:b.guid}) : ""]), "Nema aktivnih banova.");
  $("adm-audit").innerHTML = table([["Vrijeme"],["Tko"],["Radnja"],["Detalji"]], st.audit.slice().reverse().map(a=>[
    when(a.t), esc(a.user), (a.ok?"":'<span class="err">neuspjelo </span>')+esc(a.action), esc(a.detail)]), "Prazno.");
  const sel=$("lg-src"); if(sel.options.length!==st.log_files.length)
    { sel.innerHTML = st.log_files.map(n=>'<option>'+esc(n)+'</option>').join(""); if($("t-logs").classList.contains("on")) lgStart(); }
}
async function admRefresh(){
  if(!adminOn || !adminOpen || authLost) return;
  try{ admRender(await api("api/admin/state")); }
  catch(e){ if(e.code===401){ me=null; $("adm-login").style.display=""; $("adm-panel").style.display="none"; admOnly(false); } else admMsg(e.message,true); }
}
async function admAction(data){
  const d = Object.assign({}, data);
  const reason = $("adm-reason").value;
  if(d.action==="kick"||d.action==="ban") d.reason = reason;
  if(d.action==="ban"){ d.minutes = parseInt($("adm-minutes").value||"0",10);
    if(!confirm("Banirati igrača "+(d.minutes?d.minutes+" min":"TRAJNO")+"?")) return; }
  if(d.action==="say"||d.action==="tell"){ d.message = prompt(d.action==="say"?"Poruka svim igračima na serveru:":"Poruka igraču:"); if(!d.message) return; }
  if(d.action==="zone_stop" && !confirm("Ugasiti safe zonu "+d.server+"? Igrači će biti izbačeni.")) return;
  if(d.action==="restart_match" && !confirm("Restartati meč na "+d.server+"? Igrači gube trenutni val.")) return;
  if(d.action==="stop_server" && !confirm("Ugasiti game server "+d.server+"? Igrači će biti izbačeni.")) return;
  try{ const r = await api("api/admin/action", d); admMsg("Gotovo: "+r.detail); admRefresh(); tick(); }
  catch(e){ admMsg(e.message, true); }
}
function admInit(d){
  adminOn = !!(d.admin && d.admin.enabled);
  $("adm-toggle").style.display = "";
  $("adm-off").style.display = adminOn ? "none" : "";
  $("adm-off").textContent = adminOn ? "" : "Admin je ugašen: "+((d.admin&&d.admin.reason)||"nije podešen");
  $("adm-login").style.display = (adminOn && !me) ? "" : "none";
  if(!adminOn){ adminOpen=false; }
  const al=d.alerts||{active:[],history:[]};
  $("alerts-card").style.display = (al.active.length||al.history.length) ? "" : "none";
  $("alerts").innerHTML = al.active.map(a=>'<div class="alert">'+esc(a.text)+' <span class="muted">od '+new Date(a.since*1000).toLocaleTimeString()+'</span></div>').join("") +
    (al.active.length ? "" : '<div class="alert ok">Nema aktivnih upozorenja.</div>') +
    '<div class="players">'+al.history.slice().reverse().slice(0,8).map(e=>new Date(e.t*1000).toLocaleTimeString()+" "+esc(e.text)).join("<br>")+'</div>';
}
document.addEventListener("DOMContentLoaded", ()=>{
  $("adm-login").onsubmit = async e=>{ e.preventDefault();
    try{ await api("api/admin/login", {user:$("adm-user").value, password:$("adm-pass").value}); $("adm-pass").value=""; admMsg(""); admRefresh(); }
    catch(err){ admMsg(err.message,true); } };
  $("adm-logout").onclick = async ()=>{ try{ await api("api/admin/logout",{}); }catch(e){} me=null; $("adm-login").style.display=""; $("adm-panel").style.display="none"; admOnly(false); };
  document.addEventListener("click", e=>{ const b=e.target.closest("button[data-a]"); if(b) admAction(JSON.parse(b.dataset.a)); });
  document.querySelectorAll("#nav button").forEach(b=>b.onclick=()=>showTab(b.dataset.tab));
  $("lg-src").onchange = lgStart; $("lg-filter").oninput = lgRedraw; $("lg-errs").onchange = lgRedraw; $("lg-chat").onchange = lgRedraw;
  $("lg-pause").onclick = ()=>{ lg.paused=!lg.paused; $("lg-pause").textContent = lg.paused?"Nastavi":"Pauza"; if(!lg.paused) lgRedraw(); lgState(); };
  $("lg-clear").onclick = ()=>{ lg.lines=[]; lgRedraw(); };
  $("lg-dl").onclick = ()=>{ const a=document.createElement("a"); a.href=URL.createObjectURL(new Blob([lg.lines.join("\n")],{type:"text/plain"})); a.download=(lg.src||"log")+".txt"; a.click(); };
  $("pl-filter").oninput = admRefresh;
  $("ctl-cvar").onchange = admRefresh;
  const sv=()=>$("ctl-srv").value;
  $("ctl-set").onclick = ()=>admAction({action:"set_cvar",server:sv(),name:$("ctl-cvar").value,value:$("ctl-val").value});
  $("ctl-spawn").onclick = ()=>{ if(sv()==="all"){ admMsg("Za boss odaberi jedan game server.",true); return; } if(confirm("Spawnati boss na "+sv()+"?")) admAction({action:"spawn_boss",server:sv(),boss:$("ctl-boss").value}); };
  $("ctl-send").onclick = ()=>{ if(sv()==="all"){ admMsg("Za rcon odaberi jedan server.",true); return; } admAction({action:"rcon",server:sv(),command:$("ctl-cmd").value+" "+$("ctl-arg").value}); };
  setInterval(admRefresh, 3000);
});
tick(); setInterval(tick, 2000);
</script>
</body>
</html>
"""
