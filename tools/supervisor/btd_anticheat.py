#!/usr/bin/env python3
"""
Before The Dawn - reads btd_data/anticheat.log (written by the game servers, btd_general/_anticheat.gsc)
and turns it into a list of suspicious players for the console tab "Sumnjivi".

Log line:  time|guid|server|kind|points|total|name|detail     (one per event, all servers append to it)

Only the Python standard library is needed. The console config (console.admin.anticheat):
    "window_hours": 24,     points older than this do not count
    "alert_points": 15,     one Discord message when a player reaches this many points in the window
    "tail_kb": 2048         how much of the end of a big file is read at start
"""

import collections
import os
import threading
import time

DEFAULTS = {"window_hours": 24, "alert_points": 15, "tail_kb": 2048, "file": ""}
KINDS = ("snap", "head", "wall", "rate", "cur", "xp", "flood")


def parse_line(line):
    """-> dict or None for a line that is not an anti cheat event."""
    parts = line.rstrip("\r\n").split("|", 7)
    if len(parts) != 8:
        return None
    t, guid, server, kind, points, total, name, detail = parts
    try:
        t, points, total = int(t), int(points), int(total)
    except ValueError:
        return None
    if not guid or kind not in KINDS or points <= 0 or t <= 0:
        return None
    return {"t": t, "guid": guid, "server": server, "kind": kind, "points": points, "total": total,
            "name": name, "detail": detail}


class AntiCheat:
    def __init__(self, path, cfg=None, discord=None):
        c = dict(DEFAULTS)
        c.update(cfg or {})
        self.cfg = c
        self.path = path
        self.discord = discord
        self.lock = threading.Lock()
        self.events = collections.defaultdict(collections.deque)   # guid -> events, oldest first
        self.cleared = {}                                          # guid -> time of the last "clear"
        self.alerted = {}                                          # guid -> time the Discord message was sent
        self.offset = None
        self.inode = None

    # ------------------------------------------------------------------ reading

    def update(self, now=None):
        """Reads what was appended since the last call. Cheap enough to call every few seconds."""
        now = now if now is not None else time.time()
        try:
            st = os.stat(self.path)
        except OSError:
            return 0
        new = []
        with self.lock:
            if self.offset is None or st.st_size < self.offset or self.inode != getattr(st, "st_ino", None):
                # first read, or the file was replaced / truncated: start again from the tail
                self.offset = max(0, st.st_size - int(self.cfg["tail_kb"]) * 1024)
                self.inode = getattr(st, "st_ino", None)
                self.events.clear()
                skip_first = self.offset > 0
            else:
                skip_first = False
            if st.st_size > self.offset:
                try:
                    with open(self.path, "rb") as f:
                        f.seek(self.offset)
                        data = f.read(st.st_size - self.offset)
                except OSError:
                    return 0
                # only whole lines; a half written one is read next time
                end = data.rfind(b"\n")
                if end >= 0:
                    chunk = data[:end + 1]
                    self.offset += len(chunk)
                    lines = chunk.decode("utf-8", "replace").splitlines()
                    if skip_first and lines:
                        lines = lines[1:]
                    for line in lines:
                        ev = parse_line(line)
                        if ev:
                            self.events[ev["guid"]].append(ev)
                            new.append(ev)
            self._expire(now)
        self._alert(now)
        return len(new)

    def _expire(self, now):
        limit = now - float(self.cfg["window_hours"]) * 3600
        for guid in list(self.events):
            q = self.events[guid]
            while q and q[0]["t"] < limit:
                q.popleft()
            if not q:
                del self.events[guid]
                self.alerted.pop(guid, None)

    # ------------------------------------------------------------------ views

    def suspects(self, now=None, min_points=1):
        """Players with points in the window, most points first."""
        now = now if now is not None else time.time()
        out = []
        with self.lock:
            for guid, q in self.events.items():
                cut = self.cleared.get(guid, 0)
                evs = [e for e in q if e["t"] > cut]
                points = sum(e["points"] for e in evs)
                if points < min_points or not evs:
                    continue
                kinds = collections.Counter()
                for e in evs:
                    kinds[e["kind"]] += e["points"]
                last = evs[-1]
                out.append({"guid": guid, "name": last["name"], "points": points, "kinds": dict(kinds),
                            "events": len(evs), "last": last["t"], "server": last["server"],
                            "recent": [{"t": e["t"], "kind": e["kind"], "points": e["points"], "detail": e["detail"]}
                                       for e in evs[-8:]]})
        out.sort(key=lambda s: (-s["points"], -s["last"]))
        return out[:200]

    def clear(self, guid, now=None):
        """A moderator looked at the player and found nothing: forget the points so far."""
        with self.lock:
            self.cleared[str(guid)] = int(now if now is not None else time.time())
            self.alerted.pop(str(guid), None)

    # ------------------------------------------------------------------ alerts

    def _alert(self, now):
        if not self.discord or not getattr(self.discord, "enabled", False):
            return
        need = int(self.cfg["alert_points"])
        if need <= 0:
            return
        for s in self.suspects(now, need):
            if s["guid"] in self.alerted:
                continue
            self.alerted[s["guid"]] = now
            kinds = ", ".join("%s %d" % (k, v) for k, v in sorted(s["kinds"].items(), key=lambda kv: -kv[1]))
            self.discord.send("🚨 Sumnjiv igrač **%s** (GUID %s): %d bodova (%s). Zadnji server: %s"
                              % (s["name"][:40], s["guid"], s["points"], kinds, s["server"] or "-"), "alerts")
