"""
Before The Dawn - per-map match statistics.

The supervisor calls observe() for every game server on each tick. A match starts when the
heartbeat says in_match and ends when it says anything else, or the server is stopped. Real
players only (bots do not start a match). Matches shorter than min_seconds are ignored.
Stored in <data_dir>/maps/stats.json:
  {"<map>": {"played": n, "last_played": epoch, "total_seconds": s, "total_wave": w, "best_wave": w, "players": p}}
"""

import json
import logging
import os
import threading
import time


class MapStats:
    def __init__(self, data_dir, wall=time.time, min_seconds=30):
        self.dir = os.path.join(data_dir, "maps")
        self.path = os.path.join(self.dir, "stats.json")
        self.wall = wall
        self.min_seconds = min_seconds
        self.log = logging.getLogger("btd_mapstats")
        self.lock = threading.Lock()
        self.active = {}        # server id -> {"map", "start", "wave", "players"}
        self.stats = {}
        os.makedirs(self.dir, exist_ok=True)
        try:
            with open(self.path, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict):
                self.stats = data
        except (OSError, ValueError):
            pass

    def observe(self, server_id, game_map, in_match, wave, players):
        cur = self.active.get(server_id)
        if in_match:
            if cur is None:
                cur = self.active[server_id] = {"map": game_map, "start": self.wall(), "wave": 0, "players": 0}
            cur["wave"] = max(cur["wave"], int(wave or 0))
            cur["players"] = max(cur["players"], int(players or 0))
        elif cur is not None:
            self.finish(server_id)

    def finish(self, server_id):
        cur = self.active.pop(server_id, None)
        if not cur or not cur["map"]:
            return
        now = self.wall()
        seconds = max(0, now - cur["start"])
        if seconds < self.min_seconds:
            return
        with self.lock:
            s = self.stats.setdefault(cur["map"], {"played": 0, "last_played": 0, "total_seconds": 0,
                                                  "total_wave": 0, "best_wave": 0, "players": 0})
            s["played"] += 1
            s["last_played"] = int(now)
            s["total_seconds"] += int(seconds)
            s["total_wave"] += cur["wave"]
            s["best_wave"] = max(s["best_wave"], cur["wave"])
            s["players"] += cur["players"]
            self.save()

    def save(self):
        tmp = self.path + ".tmp"
        try:
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(self.stats, f, indent=1, sort_keys=True)
            os.replace(tmp, self.path)
        except OSError as e:
            self.log.warning("cannot write %s: %s", self.path, e)

    def snapshot(self):
        with self.lock:
            return {k: dict(v) for k, v in self.stats.items()}
