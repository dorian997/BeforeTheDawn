"""
Before The Dawn - friends and party: the shared files between the servers.

A safe zone or game server (GSC) can only read and write whole files in btd_data, can't list a
folder and can't rename, so two servers writing the same file would overwrite each other. Every
file in btd_data/social/ therefore has exactly one writer. The servers write the "source" files
(one writer each), this module reads them and is the only writer of the files the servers read.

Written by the servers (GSC, btd_lobby\\_social.gsc):
  social/presence/<server id>.txt   z28960 (safe zone) or g28961 (game server), every 3 s
      kind=zone|game  name=<zone name>  where=<text shown to friends>  updated=<getRealTime>
      count=<n>  key<i>=<player key>  name<i>=<name>  party<i>=<key of the party leader or empty>
  social/out/<player key>.txt       messages this player sent; written by the server the player is on
      count=<n>  to<i>=<key>  type<i>=freq|fok|fdel|pinv|pjoin|pleave|pkick
      id<i>=<unique id>  ts<i>=<getRealTime>  name<i>=<sender name>  arg<i>=<extra, e.g. party leader key>
  social/party/<leader key>.txt     the party of that leader, written by the server the leader is on
      (read by the members, not touched here)

Written here (read by the servers, GSC only reads them):
  social/online/<player key>.txt    where a player is now; the file exists only while they are online
      server=z28960  kind=zone|game  addr=<public ip>:<port>  where=<text>  name=<name>
      party=<leader key or empty>  updated=<epoch>
  social/in/<player key>.txt        messages for that player, from every out/ file
      count=<n>  from<j>=<sender key>  type<j>=...  id<j>=...  ts<j>=...  name<j>=...  arg<j>=...
      Only messages younger than message_ttl seconds are listed; the file is removed when there are none.

Every file is written atomically (temp file + rename), so a server never reads half a file.
Reading is cheap: only files whose modification time changed are parsed again.

Config (supervisor.json, "social"):  {"enabled": true, "interval": 3, "ttl": 300}
    interval  seconds between two runs
    ttl       seconds a message stays deliverable (a friend request can be answered for this long)
    presence_age  a presence file older than this many seconds is a server that stopped writing
    online_refresh  an unchanged online file is rewritten this often, so the servers can tell that
                    this module is alive (they treat a file older than 60 s as offline)
"""

import os
import re
import time

DEFAULTS = {"enabled": True, "interval": 3, "ttl": 300, "presence_age": 20, "online_refresh": 20,
            "max_inbox": 20, "max_players": 4000}

KEY_RE = re.compile(r"^[0-9a-z]{1,64}$")
SERVER_RE = re.compile(r"^([zg])(\d{2,5})$")
TYPES = {"freq", "fok", "fdel", "pinv", "pjoin", "pleave", "pkick"}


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


def write_kv(path, data):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="latin-1", errors="replace", newline="\n") as f:
        for key, value in data.items():
            f.write("%s=%s\n" % (key, value))
    os.replace(tmp, path)


def remove_file(path):
    try:
        os.remove(path)
    except OSError:
        pass


def to_int(value):
    try:
        return int(value)
    except (TypeError, ValueError):
        return 0


def clean(value, limit=48):
    """One line of plain text: no control characters, no newline, a sane length."""
    return re.sub(r"[\x00-\x1f\x7f]", "", value or "")[:limit]


class Social:
    def __init__(self, data_dir, config=None, public_ip="127.0.0.1", clock=time.monotonic, wall=time.time):
        self.cfg = dict(DEFAULTS)
        self.cfg.update(config or {})
        self.enabled = bool(self.cfg["enabled"])
        self.public_ip = public_ip
        self.clock = clock
        self.wall = wall
        base = os.path.join(data_dir, "social")
        self.presence_dir = os.path.join(base, "presence")
        self.out_dir = os.path.join(base, "out")
        self.online_dir = os.path.join(base, "online")
        self.in_dir = os.path.join(base, "in")
        self.party_dir = os.path.join(base, "party")
        if self.enabled:
            for d in (self.presence_dir, self.out_dir, self.online_dir, self.in_dir, self.party_dir):
                os.makedirs(d, exist_ok=True)
        self.next_run = 0.0
        self.written_online = {}    # key -> (signature, wall time of the write)
        self.written_in = {}        # key -> signature
        self.out_cache = {}         # path -> (mtime, parsed messages)
        self.online_count = 0

    # ---------------------------------------------------------------- presence -> online/

    def read_presence(self):
        """Returns {player key: entry} from every presence file that is still being written."""
        now = self.wall()
        players = {}
        try:
            names = os.listdir(self.presence_dir)
        except OSError:
            return players
        for entry in names:
            if not entry.endswith(".txt"):
                continue
            server = entry[:-4]
            m = SERVER_RE.match(server)
            if not m:
                continue
            path = os.path.join(self.presence_dir, entry)
            try:
                mtime = os.path.getmtime(path)
            except OSError:
                continue
            if now - mtime > self.cfg["presence_age"]:
                continue
            data = read_kv(path)
            if not data:
                continue
            kind = "zone" if m.group(1) == "z" else "game"
            where = clean(data.get("where")) or clean(data.get("name")) or server
            for i in range(min(to_int(data.get("count")), 200)):
                key = data.get("key%d" % i, "")
                if not KEY_RE.match(key):
                    continue
                old = players.get(key)
                if old is not None and old["mtime"] >= mtime:
                    continue    # in two places for a moment (changing server): the newer file wins
                party = data.get("party%d" % i, "")
                players[key] = {
                    "server": server, "kind": kind, "mtime": mtime,
                    "addr": "%s:%s" % (self.public_ip, m.group(2)),
                    "where": where, "name": clean(data.get("name%d" % i), 32),
                    "party": party if KEY_RE.match(party) else "",
                }
                if len(players) >= self.cfg["max_players"]:
                    return players
        return players

    def write_online(self, players):
        now = self.wall()
        for key, p in players.items():
            sig = (p["server"], p["kind"], p["where"], p["name"], p["party"])
            old = self.written_online.get(key)
            if old is not None and old[0] == sig and now - old[1] < self.cfg["online_refresh"]:
                continue
            write_kv(os.path.join(self.online_dir, key + ".txt"), {
                "server": p["server"], "kind": p["kind"], "addr": p["addr"], "where": p["where"],
                "name": p["name"], "party": p["party"], "updated": int(now),
            })
            self.written_online[key] = (sig, now)

        # Players who are gone: their file goes right away, so a friend does not stay "online".
        try:
            existing = os.listdir(self.online_dir)
        except OSError:
            existing = []
        for entry in existing:
            if not entry.endswith(".txt"):
                continue
            key = entry[:-4]
            if key not in players:
                remove_file(os.path.join(self.online_dir, entry))
                self.written_online.pop(key, None)
        self.online_count = len(players)

    # ---------------------------------------------------------------- out/ -> in/

    def read_out(self, path, sender):
        """Messages in one out/ file (cached by modification time)."""
        try:
            mtime = os.path.getmtime(path)
        except OSError:
            self.out_cache.pop(path, None)
            return []
        cached = self.out_cache.get(path)
        if cached is not None and cached[0] == mtime:
            return cached[1]
        messages = []
        data = read_kv(path) or {}
        for i in range(min(to_int(data.get("count")), 40)):
            to = data.get("to%d" % i, "")
            kind = data.get("type%d" % i, "")
            if not KEY_RE.match(to) or to == sender or kind not in TYPES:
                continue
            arg = data.get("arg%d" % i, "")
            messages.append({
                "from": sender, "to": to, "type": kind, "id": clean(data.get("id%d" % i), 24),
                "ts": to_int(data.get("ts%d" % i)), "name": clean(data.get("name%d" % i), 32),
                "arg": arg if KEY_RE.match(arg) else "",
            })
        self.out_cache[path] = (mtime, messages)
        return messages

    def route_messages(self):
        now = self.wall()
        ttl = self.cfg["ttl"]
        inbox = {}
        try:
            names = os.listdir(self.out_dir)
        except OSError:
            names = []
        seen = set()
        for entry in names:
            if not entry.endswith(".txt"):
                continue
            sender = entry[:-4]
            if not KEY_RE.match(sender):
                continue
            path = os.path.join(self.out_dir, entry)
            seen.add(path)
            try:
                if now - os.path.getmtime(path) > 86400:
                    remove_file(path)
                    self.out_cache.pop(path, None)
                    continue
            except OSError:
                continue
            for msg in self.read_out(path, sender):
                if now - msg["ts"] > ttl or msg["ts"] - now > 120 or not msg["id"]:
                    continue
                inbox.setdefault(msg["to"], []).append(msg)
        for path in list(self.out_cache):
            if path not in seen:
                del self.out_cache[path]

        for to, msgs in inbox.items():
            msgs.sort(key=lambda m: (m["ts"], m["from"], m["id"]))
            msgs = msgs[-self.cfg["max_inbox"]:]
            data = {"count": len(msgs)}
            for j, m in enumerate(msgs):
                data["from%d" % j] = m["from"]
                data["type%d" % j] = m["type"]
                data["id%d" % j] = m["id"]
                data["ts%d" % j] = m["ts"]
                data["name%d" % j] = m["name"]
                data["arg%d" % j] = m["arg"]
            sig = tuple(sorted(data.items()))
            if self.written_in.get(to) != sig:
                write_kv(os.path.join(self.in_dir, to + ".txt"), data)
                self.written_in[to] = sig

        try:
            existing = os.listdir(self.in_dir)
        except OSError:
            existing = []
        for entry in existing:
            if entry.endswith(".txt") and entry[:-4] not in inbox:
                remove_file(os.path.join(self.in_dir, entry))
                self.written_in.pop(entry[:-4], None)

    # ---------------------------------------------------------------- loop

    def tick(self):
        if not self.enabled:
            return
        now = self.clock()
        if now < self.next_run:
            return
        self.next_run = now + self.cfg["interval"]
        self.write_online(self.read_presence())
        self.route_messages()
