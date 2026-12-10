"""
Before The Dawn - always-on player count history for the web console.

Independent of the optional performance monitor (btd_perfmon, off by default). The console calls
observe() after every collect (every 2 s); once per `interval` seconds (default 60) one line is
appended to <data_dir>/players/YYYY-MM-DD.tsv (server local date):

    <epoch>\t<now>\t<peak in this interval>\t<server>=<players>\t<server>=<players>...

Only counts are stored, never names, GUIDs or IPs. Servers with 0 players are left out. A day is
about 1440 short lines (~50 KB); files older than `keep_days` (default 90) are deleted when a new
day starts. Cost per call: two integer compares, plus one small append per minute.

Reading (for /api/players): days() gives per day peak / average / hours with players, day() gives the
minute series and an hourly histogram of one day. Averages are over the samples that exist, so a gap
(supervisor or console down) does not count as zero players.
"""

import logging
import os
import re
import threading
import time

PLAYERLOG_DEFAULTS = {
    "enabled": True,        # tiny and always on; false = no files are written
    "interval": 60,         # seconds between lines
    "keep_days": 90,        # older day files are deleted
}

DAY_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
log = logging.getLogger("btd_playerlog")


def day_of(t):
    return time.strftime("%Y-%m-%d", time.localtime(t))


def clean_id(s):
    return re.sub(r"[\t=\r\n]", "_", str(s))[:40]


def parse_line(line):
    """-> (t, now, peak, {server: n}) or None for a broken line (a crash can cut the last one)."""
    f = line.rstrip("\n").split("\t")
    if len(f) < 3:
        return None
    try:
        t, cur, peak = int(f[0]), int(f[1]), int(f[2])
        srv = {}
        for item in f[3:]:
            k, _, v = item.rpartition("=")
            if k:
                srv[k] = int(v)
    except ValueError:
        return None
    return t, cur, max(cur, peak), srv


class PlayerLog:
    def __init__(self, data_dir, settings=None, wall=time.time):
        cfg = dict(PLAYERLOG_DEFAULTS)
        cfg.update(settings or {})
        self.cfg = cfg
        self.dir = os.path.join(data_dir, "players")
        self.wall = wall
        self.lock = threading.Lock()
        self.peak = 0               # highest total since the last line
        self.next_t = 0.0
        self.last_day = None
        self.cache = {}             # day -> (size, summary) for finished days

    # --------------------------------------------------------------- writing

    def observe(self, now, total, per_server):
        """Called with every console sample. per_server: {id: players}."""
        if not self.cfg["enabled"]:
            return
        total = int(total or 0)
        if total > self.peak:
            self.peak = total
        if now < self.next_t:
            return
        self.next_t = now + max(5, int(self.cfg["interval"]))
        peak, self.peak = self.peak, total
        parts = [str(int(now)), str(total), str(max(peak, total))]
        parts += ["%s=%d" % (clean_id(k), v) for k, v in sorted(per_server.items()) if v]
        day = day_of(now)
        try:
            os.makedirs(self.dir, exist_ok=True)
            with open(os.path.join(self.dir, day + ".tsv"), "a", encoding="utf-8") as f:
                f.write("\t".join(parts) + "\n")
            if day != self.last_day:
                self.last_day = day
                self.prune(now)
        except OSError as e:
            log.warning("playerlog: cannot write: %s", e)

    def prune(self, now):
        cutoff = day_of(now - int(self.cfg["keep_days"]) * 86400)
        try:
            for name in os.listdir(self.dir):
                if name.endswith(".tsv") and DAY_RE.match(name[:-4]) and name[:-4] < cutoff:
                    os.remove(os.path.join(self.dir, name))
        except OSError as e:
            log.warning("playerlog: prune failed: %s", e)

    # --------------------------------------------------------------- reading

    def _read(self, day):
        rows = []
        try:
            with open(os.path.join(self.dir, day + ".tsv"), "r", encoding="utf-8", errors="replace") as f:
                for line in f:
                    r = parse_line(line)
                    if r:
                        rows.append(r)
        except OSError:
            pass
        return rows

    @staticmethod
    def _hours(rows):
        """24 buckets (local hour of day): average of the samples, peak, sample count."""
        sums, peaks, cnt = [0] * 24, [0] * 24, [0] * 24
        for t, cur, peak, _ in rows:
            h = time.localtime(t).tm_hour
            sums[h] += cur
            cnt[h] += 1
            peaks[h] = max(peaks[h], peak)
        return [{"h": h, "avg": round(sums[h] / cnt[h], 2) if cnt[h] else None, "peak": peaks[h] if cnt[h] else None,
                 "n": cnt[h]} for h in range(24)]

    def _summary(self, day):
        rows = self._read(day)
        if not rows:
            return {"day": day, "samples": 0, "peak": 0, "avg": 0, "peak_at": None, "active_min": 0}
        peak = max(rows, key=lambda r: r[2])
        iv = max(5, int(self.cfg["interval"]))
        return {"day": day, "samples": len(rows), "peak": peak[2], "peak_at": peak[0],
                "avg": round(sum(r[1] for r in rows) / len(rows), 2),
                "active_min": round(sum(1 for r in rows if r[1] > 0) * iv / 60.0)}

    def available(self):
        try:
            return sorted(n[:-4] for n in os.listdir(self.dir) if n.endswith(".tsv") and DAY_RE.match(n[:-4]))
        except OSError:
            return []

    def days(self, count=30):
        """Newest `count` days that have data, oldest first: peak, average, minutes with players."""
        today = day_of(self.wall())
        out = []
        for day in self.available()[-max(1, min(int(count), 366)):]:
            if day == today:
                out.append(self._summary(day))
                continue
            try:
                size = os.path.getsize(os.path.join(self.dir, day + ".tsv"))
            except OSError:
                continue
            hit = self.cache.get(day)
            if not hit or hit[0] != size:
                hit = self.cache[day] = (size, self._summary(day))
            out.append(hit[1])
        return {"interval": int(self.cfg["interval"]), "keep_days": int(self.cfg["keep_days"]), "days": out}

    def day(self, day, max_points=1440):
        """One day: minute series [t, now, peak], hourly histogram and per server peak/average."""
        if not DAY_RE.match(day or ""):
            return None
        rows = self._read(day)
        series = [[t, cur, peak] for t, cur, peak, _ in rows]
        if len(series) > max_points:     # only if someone sets a very short interval
            step = len(series) / float(max_points)
            series = [series[int(i * step)] for i in range(max_points)]
        servers = {}
        for _, _, _, srv in rows:
            for k, v in srv.items():
                s = servers.setdefault(k, [0, 0, 0])
                s[0] = max(s[0], v)
                s[1] += v
                s[2] += 1
        n = len(rows) or 1
        srv_out = [{"id": k, "peak": s[0], "avg": round(s[1] / n, 2)} for k, s in servers.items()]
        srv_out.sort(key=lambda x: -x["avg"])
        return {"day": day, "interval": int(self.cfg["interval"]), "series": series,
                "hours": self._hours(rows), "servers": srv_out, "summary": self._summary(day)}
