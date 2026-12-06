"""
Before The Dawn - leaderboard file for the safe zones.

GSC can't list a folder, so it can't read every player file to build a top list. The supervisor
does it instead: every `interval` seconds it reads btd_data/players/*.txt and writes the top
players of each category to btd_data/leaderboard.txt, which every safe zone reads (read only).
This module is the only writer of that file, and writes it atomically (temp file + rename), so
several safe zones reading it at once never see half a file and never overwrite each other.
The player files are only read here, never changed.

Categories (key in the player file -> key in leaderboard.txt):
    st_kills      kills   zombie kills
    st_best_wave  wave    highest wave reached in one match
    xp            xp      experience (the safe zone shows it as a level)
    st_boss       boss    boss kills
    st_earned     earned  currency earned in total

leaderboard.txt:
    updated=<epoch>       players=<players with a name>      top=<rows per category>
    kills0=<value>|<name>  kills1=...  wave0=...  xp0=...  boss0=...  earned0=...

Only changed files are read again (by modification time), so a scan of thousands of players
costs very little. Config (supervisor.json, "leaderboard"):
    {"enabled": true, "interval": 120, "top": 10}
"""

import logging
import os
import re
import time

CATEGORIES = [
    ("kills", "st_kills"),
    ("wave", "st_best_wave"),
    ("xp", "xp"),
    ("boss", "st_boss"),
    ("earned", "st_earned"),
]

DEFAULTS = {"enabled": True, "interval": 120, "top": 10}

_BAD_NAME_CHARS = re.compile(r"[^A-Za-z0-9 _.\-\[\]()]")


def clean_name(name):
    """Names are shown in a menu and stored as key=value|name: keep plain characters only."""
    name = re.sub(r"\^[0-9]", "", name or "")
    name = _BAD_NAME_CHARS.sub("", name).strip()[:24]
    return name or "Player"


def read_kv(path):
    data = {}
    try:
        with open(path, "r", encoding="latin-1") as f:
            for line in f:
                line = line.rstrip("\r\n")
                if "=" not in line:
                    continue
                key, value = line.split("=", 1)
                if key:
                    data[key] = value
    except OSError:
        return None
    return data


def to_int(value):
    try:
        return int(value)
    except (TypeError, ValueError):
        return 0


class Leaderboard:
    def __init__(self, data_dir, config=None, clock=time.monotonic, wall=time.time):
        self.cfg = dict(DEFAULTS)
        self.cfg.update(config or {})
        self.enabled = bool(self.cfg["enabled"])
        self.players_dir = os.path.join(data_dir, "players")
        self.path = os.path.join(data_dir, "leaderboard.txt")
        self.clock = clock
        self.wall = wall
        self.log = logging.getLogger("btd_leaderboard")
        self.cache = {}     # file name -> (mtime, size, row or None)
        self.next_run = 0.0

    def tick(self):
        if not self.enabled:
            return
        now = self.clock()
        if now < self.next_run:
            return
        self.next_run = now + max(10, to_int(self.cfg["interval"]))
        self.write(self.build())

    def scan(self):
        """Returns {file name: row}; a row is {"name": str, "st_kills": int, ...}."""
        try:
            names = os.listdir(self.players_dir)
        except OSError:
            return {}
        rows = {}
        seen = set()
        for fn in names:
            if not fn.endswith(".txt"):
                continue
            seen.add(fn)
            path = os.path.join(self.players_dir, fn)
            try:
                st = os.stat(path)
            except OSError:
                continue
            cached = self.cache.get(fn)
            if cached and cached[0] == st.st_mtime and cached[1] == st.st_size:
                row = cached[2]
            else:
                data = read_kv(path)
                row = None
                if data is not None and data.get("name"):
                    row = {"name": clean_name(data["name"])}
                    for _, key in CATEGORIES:
                        row[key] = to_int(data.get(key))
                self.cache[fn] = (st.st_mtime, st.st_size, row)
            if row:
                rows[fn] = row
        for fn in list(self.cache):
            if fn not in seen:
                del self.cache[fn]
        return rows

    def build(self):
        rows = self.scan()
        top = max(1, min(25, to_int(self.cfg["top"])))
        out = {"updated": str(int(self.wall())), "players": str(len(rows)), "top": str(top)}
        for cat, key in CATEGORIES:
            ranked = [r for r in rows.values() if r[key] > 0]
            ranked.sort(key=lambda r: (-r[key], r["name"].lower()))
            for i, r in enumerate(ranked[:top]):
                out["%s%d" % (cat, i)] = "%d|%s" % (r[key], r["name"])
        return out

    def write(self, data):
        tmp = self.path + ".tmp"
        try:
            with open(tmp, "w", encoding="latin-1", newline="\n", errors="replace") as f:
                for key, value in data.items():
                    f.write("%s=%s\n" % (key, value))
            os.replace(tmp, self.path)
        except OSError as e:
            self.log.error("can't write %s: %s", self.path, e)
