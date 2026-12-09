#!/usr/bin/env python3
"""
Before The Dawn - reads btd_data/anticheat.log (written by the game servers, btd_general/_anticheat.gsc)
and turns it into a list of suspicious players for the console tab "Sumnjivi".

Log line:  time|guid|server|kind|points|total|name|detail     (one per event, all servers append to it)

Only the Python standard library is needed. The console config (console.admin.anticheat):
    "window_hours": 24,     points older than this do not count
    "alert_points": 15,     one Discord message when a player reaches this many points in the window
    "tail_kb": 2048,        how much of the end of a big file is read at start
    "chat": {...}           profanity filter, see ChatWatch below
"""

import collections
import os
import re
import shutil
import threading
import time
import unicodedata

CHAT_DEFAULTS = {
    "enabled": True,
    "action": "mute",       # log = only points; warn = also tell the player; mute = warn, mute after `strikes` hits
    "points": 1,            # suspicion points per hit
    "strikes": 3,           # hits that lead to a mute (the counter starts again after each mute)
    "mute_hours": 24,       # first mute; every next mute of the same player is twice as long (48 h, 96 h, ...)
    "mute_command": "mute {slot}",      # rcon command that silences a player in chat (check it on your CoD4X version)
    "unmute_command": "unmute {slot}",
    "words_file": "",       # default btd_data/profanity.txt (created from profanity_default.txt)
    "files": [],            # game logs to read for chat; default: every console.admin.log_files entry except supervisor
}
AUTOBAN_DEFAULTS = {
    "enabled": True,
    "confidence": 90,       # ban at this confidence (percent), see confidence() below
    "min_signals": 2,       # at least this many different kinds of cheat signal
    "minutes": 0,           # 0 = permanent
    "discord_invite": "",   # shown in the ban message: where to appeal
    "whitelist": [],        # GUIDs that are never banned automatically
}
DEFAULTS = {"window_hours": 24, "alert_points": 15, "tail_kb": 2048, "file": "", "chat": dict(CHAT_DEFAULTS),
            "autoban": dict(AUTOBAN_DEFAULTS)}

# Confidence (see confidence()): every kind of signal turns its points into a number 0..1 with
# 1 - exp(-points / scale). A small scale means that few points are already convincing.
SCALES = {"snap": 25.0, "head": 6.0, "rate": 9.0, "cur": 10.0, "xp": 10.0, "wall": 60.0}
SIGNAL_CAP = 0.8        # one kind of signal alone never counts for more than this


def confidence(kinds):
    """kinds: {kind: points in the window}. -> (confidence 0..100, number of distinct signals).

    Each cheat signal (snap, head, wall, rate, cur, xp) gives c = min(0.8, 1 - exp(-points / scale)).
    The kinds are treated as independent evidence and combined as 1 - (1-c1)(1-c2)... so that several different
    signals add up and one kind alone can never reach 90 %. Chat and flood events are not cheating and
    do not count. A signal counts as one only when its c is at least 0.2."""
    import math
    rest, signals = 1.0, 0
    for kind, points in kinds.items():
        scale = SCALES.get(kind)
        if not scale or points <= 0:
            continue
        c = min(SIGNAL_CAP, 1.0 - math.exp(-points / scale))
        if c >= 0.2:
            signals += 1
        rest *= 1.0 - c
    return int(round((1.0 - rest) * 100)), signals
KINDS = ("snap", "head", "wall", "rate", "cur", "xp", "flood", "chat")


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
                conf, signals = confidence(kinds)
                out.append({"guid": guid, "name": last["name"], "points": points, "kinds": dict(kinds),
                            "confidence": conf, "signals": signals,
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


# =============================================================================== profanity filter

CHAT_RE = re.compile(r"^\s*(?:\d+:\d+\s+)?(say|sayteam);([^;]*);(\d+);([^;]*);(.*)$")
LEET = str.maketrans({"0": "o", "1": "i", "3": "e", "4": "a", "5": "s", "7": "t", "@": "a", "$": "s"})


def normalize(text):
    """lower case, no CoD4 colour codes, no diacritics, simple leetspeak undone; words split on anything else."""
    text = re.sub(r"\^[0-9:;]", "", text or "").lower()
    text = text.replace("đ", "dj").replace("Đ", "dj")
    text = unicodedata.normalize("NFKD", text)
    text = "".join(c for c in text if not unicodedata.combining(c))
    return text.translate(LEET)


def load_words(text):
    exact, prefix = set(), set()
    for line in (text or "").splitlines():
        w = normalize(line.split("#", 1)[0].strip())
        w = re.sub(r"[^a-z*]", "", w)
        if not w or w == "*":
            continue
        if w.endswith("*"):
            if len(w) > 2:
                prefix.add(w[:-1])
        else:
            exact.add(w)
    return exact, prefix


def find_bad_word(text, exact, prefix):
    """The first listed word in the message, or None. Whole words only (no "Scunthorpe" problem), plus * prefixes.
    Letters spaced out one by one ("k u r a c") are joined first."""
    norm = normalize(text)
    tokens = re.findall(r"[a-z]+", norm)
    joined = []
    run = ""
    for t in tokens + [""]:
        if len(t) == 1:
            run += t
            continue
        if len(run) >= 4:
            joined.append(run)
        run = ""
    for t in tokens + joined:
        if t in exact or any(t.startswith(p) for p in prefix):
            return t
    return None


class ChatWatch:
    """Follows the game server logs (games_mp.log), finds profanity in chat and appends a `chat` event to
    anticheat.log, so it shows in the same list as the other suspicions. Starts at the end of each file."""

    def __init__(self, files_fn, data_dir, log_path, cfg=None, default_words=None):
        c = dict(CHAT_DEFAULTS)
        c.update(cfg or {})
        self.cfg = c
        self.files_fn = files_fn
        self.log_path = log_path
        self.words_path = c.get("words_file") or os.path.join(data_dir, "profanity.txt")
        self.default_words = default_words or os.path.join(os.path.dirname(os.path.abspath(__file__)), "profanity_default.txt")
        self.pos = {}                    # path -> [inode, offset]
        self.words = (set(), set())
        self.words_mtime = None
        self.lock = threading.Lock()

    def _reload_words(self):
        if not os.path.exists(self.words_path):
            try:
                os.makedirs(os.path.dirname(self.words_path) or ".", exist_ok=True)
                shutil.copyfile(self.default_words, self.words_path)
            except OSError:
                pass
        try:
            m = os.stat(self.words_path).st_mtime
            if m != self.words_mtime:
                with open(self.words_path, encoding="utf-8", errors="replace") as f:
                    self.words = load_words(f.read())
                self.words_mtime = m
        except OSError:
            if self.words_mtime is None:
                try:
                    with open(self.default_words, encoding="utf-8") as f:
                        self.words = load_words(f.read())
                except OSError:
                    pass
                self.words_mtime = 0

    def poll(self, now=None):
        """-> list of hits {"guid", "slot", "name", "word", "text", "t"} found since the last call."""
        if not self.cfg.get("enabled"):
            return []
        now = int(now if now is not None else time.time())
        hits = []
        with self.lock:
            self._reload_words()
            for path in self.files_fn():
                try:
                    st = os.stat(path)
                except OSError:
                    continue
                inode = getattr(st, "st_ino", None)
                pos = self.pos.get(path)
                if pos is None:
                    self.pos[path] = [inode, st.st_size]       # first time: skip the history
                    continue
                if pos[0] != inode or st.st_size < pos[1]:
                    pos[0], pos[1] = inode, 0                  # rotated or truncated: read it all
                if st.st_size <= pos[1]:
                    continue
                try:
                    with open(path, "rb") as f:
                        f.seek(pos[1])
                        data = f.read(min(st.st_size - pos[1], 4 * 1024 * 1024))
                except OSError:
                    continue
                end = data.rfind(b"\n")
                if end < 0:
                    continue
                pos[1] += end + 1
                for line in data[:end + 1].decode("utf-8", "replace").splitlines():
                    m = CHAT_RE.match(line)
                    if not m:
                        continue
                    guid, slot, name, text = m.group(2), int(m.group(3)), m.group(4), m.group(5)
                    word = find_bad_word(text, *self.words)
                    if word and guid and guid != "0":
                        hits.append({"guid": guid, "slot": slot, "name": re.sub(r"\^[0-9:;]", "", name), "word": word,
                                     "text": re.sub(r"[\x00-\x1f|]", " ", text)[:80], "t": now})
        for h in hits:
            self._write(h)
        return hits

    def _write(self, h):
        line = "%d|%s|%s|chat|%d|%d|%s|%s\n" % (h["t"], h["guid"], "chat", int(self.cfg["points"]), int(self.cfg["points"]),
                                              h["name"].replace("|", "/"), ("%s: %s" % (h["word"], h["text"])))
        try:
            with open(self.log_path, "a", encoding="utf-8") as f:
                f.write(line)
        except OSError:
            pass


class ChatMutes:
    """Profanity strikes and chat mutes per GUID, kept in btd_data/chatmutes.json (survives restarts and
    server changes). Every `strikes` hits give a mute: mute_hours, then twice that, then four times, ..."""

    def __init__(self, path, cfg):
        self.path = path
        self.cfg = cfg
        self.lock = threading.Lock()
        self.data = {}
        try:
            import json
            with open(path, encoding="utf-8") as f:
                self.data = json.load(f)
        except (OSError, ValueError):
            self.data = {}

    def _save(self):
        import json
        tmp = self.path + ".tmp"
        try:
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(self.data, f)
            os.replace(tmp, self.path)
        except OSError:
            pass

    def strike(self, guid, name, now=None):
        """Registers one profanity hit. -> ("warn", strikes_so_far, left) or ("mute", hours, until)."""
        now = int(now if now is not None else time.time())
        need = max(1, int(self.cfg["strikes"]))
        with self.lock:
            e = self.data.setdefault(guid, {"strikes": 0, "mutes": 0, "until": 0, "name": name})
            e["name"] = name
            e["strikes"] += 1
            if e["strikes"] >= need:
                e["strikes"] = 0
                hours = float(self.cfg["mute_hours"]) * (2 ** e["mutes"])
                e["mutes"] += 1
                e["until"] = now + int(hours * 3600)
                self._save()
                return ("mute", hours, e["until"])
            self._save()
            return ("warn", e["strikes"], need - e["strikes"])

    def active(self, guid, now=None):
        now = int(now if now is not None else time.time())
        e = self.data.get(guid)
        return bool(e and e["until"] > now)

    def listing(self, now=None):
        now = int(now if now is not None else time.time())
        with self.lock:
            return sorted(({"guid": g, "name": e["name"], "until": e["until"], "mutes": e["mutes"], "strikes": e["strikes"]}
                           for g, e in self.data.items() if e["until"] > now), key=lambda x: x["until"])

    def unmute(self, guid):
        with self.lock:
            e = self.data.get(guid)
            if not e or not e["until"]:
                return False
            e["until"] = 0
            self._save()
            return True
