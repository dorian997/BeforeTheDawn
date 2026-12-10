#!/usr/bin/env python3
"""
Before The Dawn - admin and moderation tools for the monitoring console.

Used by btd_console.py. Everything here is optional and off unless supervisor.json has
console.admin.enabled = true. Only the Python standard library is needed.

  console.admin:
    "enabled": true,
    "rcon_password": "...",       rcon_password of the CoD4 servers (server.cfg). No spaces in it.
    "users": [                    who may log in. role "admin" or "moderator".
        {"user": "darijari", "password": "pbkdf2$...", "role": "admin"},
        {"user": "mod1",     "password": "pbkdf2$...", "role": "moderator"}
    ],
    "session_minutes": 60,        a login stays valid this long
    "poll_interval": 5,           seconds between rcon "status" queries (player list, ban enforcement)
    "mod_max_ban_minutes": 1440,  longest ban a moderator may give (admins may also ban permanently)
    "allow_remote": false,        true = allow admin login when the console is not on 127.0.0.1.
                                  The page is plain HTTP, so put HTTPS (nginx) or an SSH tunnel in front.
    "log_files": {"games_mp": "/home/cod4/server/mods/btd_revamped/games_mp.log"},   logs admins may read
    "zones": {"28960": "other rcon password"}      optional rcon password per safe zone port
    "alerts": {"cpu": 90, "mem": 90, "disk_free_gb": 5, "hold": 20, "cooldown": 300},
    "discord": {"webhook": "https://discord.com/api/webhooks/...", "alerts": true, "actions": true,
                "summary_minutes": 0, "mention": ""}

Make a password hash with:  python3 btd_modtools.py hash

What an admin can do (everything is written to btd_data/audit.log with who, when, what):
  moderator: see players on every server, kick, temporary ban (up to mod_max_ban_minutes),
             say to a whole server, tell to one player
  admin:     all of that, plus permanent ban, unban, restart the match (map_restart),
             stop a game server (the supervisor starts a new one when a lobby asks for it)
Bans are kept by the console (btd_data/bans.json), not by the game servers, so one ban holds on
every server of this host: a banned player is kicked within poll_interval seconds of joining any
server the console can reach by rcon.
"""

import base64
import collections
import hashlib
import hmac
import json
import logging
import os
import re
import secrets
import socket
import sys
import threading
import time
import urllib.error
import urllib.request

import btd_anticheat

log = logging.getLogger("btd_modtools")

ROLES = {"moderator": 1, "admin": 2}
PBKDF2_ITERATIONS = 200000

ADMIN_DEFAULTS = {
    "enabled": False,
    "rcon_password": "",
    "users": [],
    "session_minutes": 60,
    "poll_interval": 5.0,
    "mod_max_ban_minutes": 1440,
    "allow_remote": False,
    "log_files": {},
    # raw rcon commands the console may send (first word only; arguments lose ; and quotes)
    "rcon_allowed": ["status", "map_restart", "fast_restart", "map_rotate", "map", "say", "serverinfo"],
    "zones": {},
    "ban_match_ip": False,
    "max_login_failures": 5,        # per address, then locked out for lockout_seconds
    "lockout_seconds": 300,
    "alerts": {"cpu": 90, "mem": 90, "disk_free_gb": 5, "hold": 20, "cooldown": 300},
    "discord": {"webhook": "", "alerts": True, "actions": True, "summary_minutes": 0, "mention": ""},
    "anticheat": json.loads(json.dumps(btd_anticheat.DEFAULTS)),   # reads btd_data/anticheat.log, see btd_anticheat.py
}


# =============================================================================== passwords

def hash_password(password, iterations=PBKDF2_ITERATIONS):
    salt = secrets.token_bytes(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, iterations)
    return "pbkdf2$%d$%s$%s" % (iterations, base64.b64encode(salt).decode(), base64.b64encode(digest).decode())


def verify_password(stored, given):
    """stored is a pbkdf2$ hash (recommended) or, for a quick start, a plain text password."""
    stored = stored or ""
    if stored.startswith("pbkdf2$"):
        try:
            _, it, salt, digest = stored.split("$")
            test = hashlib.pbkdf2_hmac("sha256", given.encode("utf-8"), base64.b64decode(salt), int(it))
            return hmac.compare_digest(test, base64.b64decode(digest))
        except (ValueError, TypeError):
            return False
    return bool(stored) and hmac.compare_digest(stored.encode("utf-8"), given.encode("utf-8"))


# =============================================================================== input hygiene

_BAD = re.compile(r'[\x00-\x1f\x7f;"\\]')


def clean_text(text, limit=100):
    """Text that goes into an rcon command: no ';' (would start another command), no quotes,
    backslashes or control characters (a newline would start another command too)."""
    return _BAD.sub(" ", str(text or "")).strip()[:limit]


# =============================================================================== audit log

class AuditLog:
    """Append-only JSON lines: who did what, when, from where."""

    def __init__(self, path, keep=200):
        self.path = path
        self.recent = collections.deque(maxlen=keep)
        self.lock = threading.Lock()
        try:
            with open(path, "r", encoding="utf-8") as f:
                for line in f.readlines()[-keep:]:
                    try:
                        self.recent.append(json.loads(line))
                    except ValueError:
                        pass
        except OSError:
            pass

    def add(self, user, action, detail="", ok=True, addr=""):
        entry = {"t": int(time.time()), "user": user, "action": action, "detail": detail, "ok": bool(ok), "addr": addr}
        with self.lock:
            self.recent.append(entry)
            try:
                with open(self.path, "a", encoding="utf-8") as f:
                    f.write(json.dumps(entry, ensure_ascii=False) + "\n")
            except OSError as e:
                log.warning("admin: could not write the audit log: %s", e)
        return entry

    def tail(self, n=100):
        with self.lock:
            return list(self.recent)[-n:]


# =============================================================================== rcon

class RconError(Exception):
    pass


def rcon(host, port, password, command, timeout=1.5, quiet=0.35):
    """Sends one rcon command over UDP and returns the text the server prints back."""
    if not password:
        raise RconError("rcon lozinka nije podešena")
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.settimeout(timeout)
        ip = socket.gethostbyname(host)
        sock.sendto(b"\xff\xff\xff\xffrcon " + password.encode("utf-8") + b" " + command.encode("utf-8"), (ip, port))
        parts = []
        wait = timeout
        while True:
            sock.settimeout(wait)
            try:
                data, addr = sock.recvfrom(65535)
            except socket.timeout:
                break
            except OSError as e:
                raise RconError(str(e))
            if addr[0] != ip or not data.startswith(b"\xff\xff\xff\xff"):
                continue
            text = data[4:].decode("latin-1", "replace")
            if text.startswith("print"):
                text = text[5:].lstrip("\n") if text[5:6] == "\n" else text[5:]
            parts.append(text)
            wait = quiet     # more packets follow quickly, otherwise we are done
        out = "".join(parts)
    finally:
        sock.close()
    low = out.lower()
    if "invalid password" in low or "bad rcon" in low or "no rconpassword" in low:
        raise RconError("server je odbio rcon lozinku")
    if not parts:
        raise RconError("server ne odgovara na rcon")
    return out


_STATUS_LINE = re.compile(r"^\s*(\d+)\s+(-?\d+|CNCT|ZMBI)\s+(\d+|CNCT|ZMBI)\s+(\S+)\s+(.*?)\s+(-?\d+)\s+(\S+)\s+(\d+)\s+(\d+)\s*$")
_COLOR = re.compile(r"\^[0-9:;]")


def parse_rcon_status(text):
    """Players from the rcon "status" output: [{slot, score, ping, guid, name, ip, bot}]."""
    players = []
    for line in text.splitlines():
        m = _STATUS_LINE.match(line)
        if not m:
            continue
        slot, score, ping, guid, name, _lastmsg, addr, _qport, _rate = m.groups()
        bot = addr.lower() == "bot"
        players.append({"slot": int(slot), "score": int(score) if score.lstrip("-").isdigit() else 0,
                        "ping": int(ping) if ping.isdigit() else 999, "guid": guid,
                        "name": _COLOR.sub("", name).strip(), "ip": addr.rsplit(":", 1)[0] if not bot else "",
                        "bot": bot})
    return players


# =============================================================================== bans

class BanList:
    def __init__(self, path):
        self.path = path
        self.lock = threading.Lock()
        self.bans = []
        try:
            with open(path, "r", encoding="utf-8") as f:
                self.bans = json.load(f)
        except (OSError, ValueError):
            self.bans = []

    def _save(self):
        tmp = self.path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(self.bans, f, ensure_ascii=False, indent=1)
        os.replace(tmp, self.path)

    def active(self, now=None):
        now = now or time.time()
        with self.lock:
            live = [b for b in self.bans if not b.get("until") or b["until"] > now]
            if len(live) != len(self.bans):
                self.bans = live
                try:
                    self._save()
                except OSError as e:
                    log.warning("admin: could not save bans.json: %s", e)
            return list(live)

    def add(self, guid, ip, name, reason, by, minutes=0):
        now = time.time()
        entry = {"guid": guid, "ip": ip, "name": name, "reason": reason, "by": by, "t": int(now),
                 "until": int(now + minutes * 60) if minutes else 0}
        with self.lock:
            self.bans = [b for b in self.bans if b["guid"] != guid]
            self.bans.append(entry)
            self._save()
        return entry

    def remove(self, guid):
        with self.lock:
            before = len(self.bans)
            self.bans = [b for b in self.bans if b["guid"] != guid]
            if len(self.bans) != before:
                self._save()
            return len(self.bans) != before

    def match(self, player, match_ip=False, now=None):
        for b in self.active(now):
            if player["guid"] not in ("0", "", "BOT") and b["guid"] == player["guid"]:
                return b
            if match_ip and player.get("ip") and b.get("ip") and b["ip"] == player["ip"]:
                return b
        return None


# =============================================================================== discord

class Discord:
    """Posts to a Discord webhook from a background thread, so a slow Discord never slows the console."""

    def __init__(self, cfg, opener=urllib.request.urlopen):
        self.cfg = cfg
        self.opener = opener
        self.queue = collections.deque(maxlen=50)
        self.wake = threading.Event()
        self.thread = None
        self.sent = 0

    @property
    def enabled(self):
        return bool(self.cfg.get("webhook"))

    def send(self, text, kind="alerts"):
        if not self.enabled or not self.cfg.get(kind, True):
            return False
        mention = self.cfg.get("mention") if kind == "alerts" else ""
        self.queue.append(((mention + " " if mention else "") + text)[:1900])
        if self.thread is None:
            self.thread = threading.Thread(target=self._run, name="btd-discord", daemon=True)
            self.thread.start()
        self.wake.set()
        return True

    def _run(self):
        while True:
            self.wake.wait()
            self.wake.clear()
            while self.queue:
                self.post(self.queue.popleft())
                time.sleep(1.0)    # stay far below Discord's rate limit

    def post(self, text):
        body = json.dumps({"content": text, "allowed_mentions": {"parse": ["roles", "users"]}}).encode("utf-8")
        req = urllib.request.Request(self.cfg["webhook"], data=body, method="POST",
                                     headers={"Content-Type": "application/json", "User-Agent": "BTDConsole/1"})
        try:
            with self.opener(req, timeout=10) as r:
                r.read()
            self.sent += 1
        except (urllib.error.URLError, OSError, ValueError) as e:
            # warning, not error: error lines raise alerts, which would send to Discord again
            log.warning("admin: Discord webhook failed: %s", getattr(e, "reason", e))


# =============================================================================== alerts

class Alerts:
    """Turns each console snapshot into alerts: raised when a condition holds for `hold` seconds,
    resolved when it clears. Each change goes to the history and (optionally) to Discord."""

    def __init__(self, cfg, discord=None):
        self.cfg = cfg
        self.discord = discord
        self.since = {}                 # key -> time the condition started
        self.active = {}                # key -> {"key", "text", "since"}
        self.history = collections.deque(maxlen=100)
        self.last_log_alert = 0.0
        self.told = collections.deque(maxlen=200)    # error lines already reported
        self.last_summary = time.time()

    def conditions(self, snap):
        c, out = self.cfg, {}
        h = snap["host"]
        if h.get("cpu") is not None and h["cpu"] >= c["cpu"]:
            out["cpu"] = "CPU računala %.0f %%" % h["cpu"]
        if h.get("mem_total") and h["mem_used"] / h["mem_total"] * 100 >= c["mem"]:
            out["mem"] = "RAM računala %.0f %%" % (h["mem_used"] / h["mem_total"] * 100)
        if h.get("disk_free") is not None and h["disk_free"] < c["disk_free_gb"] * 1024 ** 3:
            out["disk"] = "Na disku je slobodno samo %.1f GB" % (h["disk_free"] / 1024 ** 3)
        for z in snap["zones"]:
            if not z["online"]:
                out["zone:" + z["address"]] = "Safe zona %s je offline" % z["name"]
        for g in snap["games"]:
            if g["state"] == "failed":
                out["game:" + g["id"]] = "Game server %s je u grešci" % g["id"]
            elif g["heartbeat_ago"] is not None and g["heartbeat_ago"] > 30 and g["state"] != "starting":
                out["game:" + g["id"]] = "Game server %s se ne javlja %d s" % (g["id"], g["heartbeat_ago"])
        return out

    def update(self, snap, now=None):
        now = now or time.time()
        cond = self.conditions(snap)
        hold = float(self.cfg.get("hold", 20))
        for key, text in cond.items():
            self.since.setdefault(key, now)
            if key not in self.active and now - self.since[key] >= hold:
                self.active[key] = {"key": key, "text": text, "since": int(now)}
                self._event("raised", text, now)
        for key in list(self.since):
            if key not in cond:
                del self.since[key]
                if key in self.active:
                    self._event("resolved", self.active.pop(key)["text"], now)
        # error lines in the supervisor log: one message per cooldown, with the newest new line
        fresh = [l for l in (snap.get("log") or []) if (" ERROR " in l or " CRITICAL " in l) and l not in self.told]
        for l in fresh:
            self.told.append(l)
        if fresh and now - self.last_log_alert >= float(self.cfg.get("cooldown", 300)):
            self.last_log_alert = now
            self._event("log", "Greška u logu: " + fresh[-1][:300], now)
        return list(self.active.values())

    def _event(self, kind, text, now):
        self.history.append({"t": int(now), "kind": kind, "text": text})
        icon = {"raised": "🔴", "resolved": "🟢", "log": "🟠"}.get(kind, "")
        log.info("alert %s: %s", kind, text)
        if self.discord:
            self.discord.send("%s **BTD** %s" % (icon, text) + (" (riješeno)" if kind == "resolved" else ""))

    def summary(self, snap, minutes, now=None):
        """Periodic player count message for Discord. Returns True when one was sent."""
        now = now or time.time()
        if not minutes or not self.discord or now - self.last_summary < minutes * 60:
            return False
        self.last_summary = now
        s = snap["summary"]
        return self.discord.send("📊 **BTD** igrači: %d · mečevi: %d · game serveri: %d · safe zone online: %d/%d" % (
            s["players"], s["matches"], s["games"], s["zones_online"], s["zones"]), "alerts")


# =============================================================================== service

class AdminError(Exception):
    def __init__(self, message, code=400):
        super().__init__(message)
        self.code = code


class AdminService:
    """Login sessions, the rcon player list, moderation actions, bans, audit log, alerts."""

    def __init__(self, console, cfg):
        self.console = console
        c = dict(ADMIN_DEFAULTS)
        c.update(cfg or {})
        for k in ("alerts", "discord", "anticheat"):
            merged = dict(ADMIN_DEFAULTS[k])
            merged.update((cfg or {}).get(k) or {})
            c[k] = merged
        self.cfg = c
        data_dir = console.sup.cfg["data_dir"]
        self.audit = AuditLog(c.get("audit_file") or os.path.join(data_dir, "audit.log"))
        self.bans = BanList(c.get("bans_file") or os.path.join(data_dir, "bans.json"))
        self.discord = Discord(c["discord"])
        self.alerts = Alerts(c["alerts"], self.discord)
        chat_cfg = dict(btd_anticheat.CHAT_DEFAULTS)
        chat_cfg.update(c["anticheat"].get("chat") or {})
        c["anticheat"]["chat"] = chat_cfg
        ab_cfg = dict(btd_anticheat.AUTOBAN_DEFAULTS)
        ab_cfg.update(c["anticheat"].get("autoban") or {})
        c["anticheat"]["autoban"] = ab_cfg
        self.anticheat = btd_anticheat.AntiCheat(c["anticheat"].get("file") or os.path.join(data_dir, "anticheat.log"),
                                                 c["anticheat"], self.discord)
        self.chatwatch = btd_anticheat.ChatWatch(self._chat_files, data_dir, self.anticheat.path, chat_cfg)
        self.mutes = btd_anticheat.ChatMutes(os.path.join(data_dir, "chatmutes.json"), chat_cfg)
        self.mute_applied = {}          # guid -> (server, slot) the mute command was sent for
        self.sessions = {}              # token -> {"user", "role", "expires", "addr"}
        self.failures = {}              # address -> (count, locked until)
        self.players = {}               # target id -> {"name", "kind", "players": [...], "error", "time"}
        self.lock = threading.Lock()
        self.streams = 0
        self.last_kick = {}             # guid -> time of the last enforcement kick
        self.users = {u["user"]: u for u in c["users"] if u.get("user") and u.get("role") in ROLES}

    # --------------------------------------------------------------- login

    def login(self, user, password, addr):
        now = time.time()
        count, until = self.failures.get(addr, (0, 0))
        if until > now:
            raise AdminError("previše neuspjelih prijava, pokušaj kasnije", 429)
        rec = self.users.get(user)
        # always verify something, so a wrong user name takes as long as a wrong password
        ok = verify_password(rec["password"] if rec else hash_password("x", 1000), password) and rec is not None
        if not ok:
            count += 1
            locked = now + float(self.cfg["lockout_seconds"]) if count >= int(self.cfg["max_login_failures"]) else 0
            self.failures[addr] = (0 if locked else count, locked)
            self.audit.add(clean_text(user, 40), "login", "neuspjela prijava", False, addr)
            raise AdminError("pogrešno korisničko ime ili lozinka", 401)
        self.failures.pop(addr, None)
        token = secrets.token_urlsafe(32)
        with self.lock:
            self.sessions = {t: s for t, s in self.sessions.items() if s["expires"] > now}
            self.sessions[token] = {"user": user, "role": rec["role"], "addr": addr,
                                    "expires": now + float(self.cfg["session_minutes"]) * 60}
        self.audit.add(user, "login", "", True, addr)
        return token, {"user": user, "role": rec["role"]}

    def session(self, token):
        s = self.sessions.get(token or "")
        if s and s["expires"] > time.time():
            return s
        self.sessions.pop(token or "", None)
        return None

    def logout(self, token):
        s = self.sessions.pop(token or "", None)
        if s:
            self.audit.add(s["user"], "logout", "", True, s["addr"])

    # --------------------------------------------------------------- targets and players

    def targets(self):
        """{target id: {"name", "kind", "host", "port", "password"}} for every server we can reach."""
        out = {}
        qhost = self.console.cfg["query_host"]
        for s in list(self.console.sup.servers.values()):
            out[s.server_id] = {"name": s.server_id, "kind": "game", "host": qhost, "port": s.port,
                                "password": self.cfg["rcon_password"]}
        for z in self.console.cfg.get("zones") or []:
            if not z.get("port"):
                continue
            port = int(z["port"])
            out["z%d" % port] = {"name": z.get("name") or "Safe zone", "kind": "zone",
                                 "host": z.get("host", "127.0.0.1"), "port": port,
                                 "password": z.get("rcon_password") or self.cfg["zones"].get(str(port)) or self.cfg["rcon_password"]}
        return out

    def poll(self):
        """rcon status of every server: refreshes the player list and kicks banned players."""
        try:
            self.anticheat.update()
        except Exception:
            log.exception("admin: reading anticheat.log failed")
        try:
            self._autoban_step()
        except Exception:
            log.exception("admin: automatic ban failed")
        try:
            self._chat_step()
        except Exception:
            log.exception("admin: chat filter failed")
        targets = self.targets()
        result = {}
        for tid, t in targets.items():
            entry = {"name": t["name"], "kind": t["kind"], "port": t["port"], "players": [], "error": "", "time": time.time()}
            try:
                entry["players"] = [p for p in parse_rcon_status(rcon(t["host"], t["port"], t["password"], "status")) if not p["bot"]]
            except RconError as e:
                entry["error"] = str(e)
            except OSError as e:
                entry["error"] = str(e)
            result[tid] = entry
            for p in entry["players"]:
                ban = self.bans.match(p, self.cfg["ban_match_ip"])
                if ban and time.time() - self.last_kick.get(p["guid"], 0) > 30:
                    self.last_kick[p["guid"]] = time.time()
                    self._kick_slot(t, p["slot"], "Ban: " + (ban.get("reason") or "-"))
                    self.audit.add("sustav", "ban_enforce", "%s (%s) na %s" % (p["name"], p["guid"], t["name"]))
        with self.lock:
            self.players = result
        return result

    def _autoban_step(self):
        """Bans a player whose cheat confidence (btd_anticheat.confidence) is at least `confidence` percent
        and who showed at least `min_signals` different kinds of signal. The ban message says where to appeal."""
        ab = self.cfg["anticheat"]["autoban"]
        if not ab.get("enabled"):
            return
        need = int(ab["confidence"])
        banned = {b["guid"] for b in self.bans.active()}
        with self.lock:
            online = {p["guid"]: (tid, p) for tid, e in self.players.items() for p in e["players"]}
        for s in self.anticheat.suspects(min_points=1):
            if s["confidence"] < need or s["signals"] < int(ab["min_signals"]):
                continue
            guid = s["guid"]
            if guid in banned or guid in ("0", "") or guid in [str(g) for g in ab.get("whitelist") or []]:
                continue
            invite = clean_text(ab.get("discord_invite"), 40)
            appeal = (" Ako mislis da ban nije valjan, javi se na Discord: " + invite) if invite else " Ako mislis da ban nije valjan, javi se adminima na Discordu."
            reason = clean_text("Cheat (%d%% sigurnost).%s" % (s["confidence"], appeal), 140)
            found = online.get(guid)
            ip = found[1]["ip"] if found else ""
            self.bans.add(guid, ip, s["name"], reason, "anticheat", int(ab.get("minutes") or 0))
            self.anticheat.clear(guid)       # an unban later starts from zero
            kinds = ", ".join("%s %d" % (k, v) for k, v in sorted(s["kinds"].items(), key=lambda kv: -kv[1]))
            detail = "automatski ban %s (%s): sigurnost %d%%, %d signala (%s)" % (s["name"], guid, s["confidence"], s["signals"], kinds)
            self.audit.add("anticheat", "autoban", detail)
            self.discord.send("⛔ " + detail, "actions")
            if found:
                target = self.targets().get(found[0])
                if target is not None:
                    try:
                        self._kick_slot(target, found[1]["slot"], "Ban: " + reason)
                    except (RconError, OSError) as e:
                        log.warning("admin: autoban kick failed: %s", e)

    def _chat_files(self):
        files = self.cfg["anticheat"]["chat"].get("files") or [p for n, p in self.cfg["log_files"].items() if n != "supervisor"]
        return [p for p in files if p]

    def _chat_step(self):
        """Profanity found in the game logs: points in anticheat.log, a warning to the player and, after
        `strikes` hits, a chat mute (24 h, then doubled each time) that is kept per GUID."""
        chat = self.cfg["anticheat"]["chat"]
        hits = self.chatwatch.poll()
        if hits:
            self.anticheat.update()
        with self.lock:
            online = {p["guid"]: (tid, p) for tid, e in self.players.items() for p in e["players"]}
        action = chat.get("action", "log")
        now = time.time()
        if action in ("warn", "mute"):
            for h in hits:
                found = online.get(h["guid"])
                if self.mutes.active(h["guid"], now):
                    continue                    # already muted: the mute is re-applied below
                if action == "mute":
                    res = self.mutes.strike(h["guid"], h["name"], now)
                else:
                    res = ("warn", 0, 0)
                if res[0] == "mute":
                    self.audit.add("sustav", "chat_mute", "%s (%s): %g h zbog psovki" % (h["name"], h["guid"], res[1]))
                    self.discord.send("🔇 **%s** (GUID %s) isključen iz chata na %g h zbog psovki." % (h["name"][:40], h["guid"], res[1]), "actions")
                    self.mute_applied.pop(h["guid"], None)
                    if found:
                        self._say_to(found, "Isključen si iz chata na %g h zbog psovki." % res[1])
                elif found:
                    left = "" if res[0] == "warn" and not res[1] else " Upozorenje %d/%d." % (res[1], res[1] + res[2])
                    self._say_to(found, "Ne psuj, molimo!" + left)
        # keep mutes in force: apply to players who are online, lift them when they expire
        if action == "mute":
            for guid, (tid, p) in online.items():
                key = (tid, p["slot"])
                if self.mutes.active(guid, now):
                    if self.mute_applied.get(guid) != key:
                        self._chat_cmd(tid, chat.get("mute_command"), p)
                        self.mute_applied[guid] = key
                elif guid in self.mute_applied:
                    self._chat_cmd(tid, chat.get("unmute_command"), p)
                    del self.mute_applied[guid]

    def _say_to(self, found, text):
        tid, p = found
        target = self.targets().get(tid)
        if target is None:
            return
        try:
            rcon(target["host"], target["port"], target["password"], 'tell %d "%s"' % (p["slot"], clean_text(text, 100)))
        except (RconError, OSError) as e:
            log.warning("admin: chat warning failed: %s", e)

    def _chat_cmd(self, tid, template, p):
        target = self.targets().get(tid)
        if target is None or not template:
            return
        cmd = str(template).replace("{slot}", str(int(p["slot"]))).replace("{guid}", re.sub(r"\W", "", p["guid"]))
        try:
            rcon(target["host"], target["port"], target["password"], cmd)
        except (RconError, OSError) as e:
            log.warning("admin: chat command '%s' failed: %s", cmd, e)

    def poll_loop(self):
        while True:
            try:
                self.poll()
            except Exception:
                log.exception("admin: polling failed")
            time.sleep(float(self.cfg["poll_interval"]))

    def on_snapshot(self, snap):
        """Called by the console after every sample."""
        active = self.alerts.update(snap)
        snap["alerts"] = {"active": active, "history": list(self.alerts.history)[-20:]}
        self.alerts.summary(snap, float(self.cfg["discord"].get("summary_minutes") or 0))

    # --------------------------------------------------------------- actions

    def _kick_slot(self, target, slot, reason):
        reason = clean_text(reason, 140) or "Kick"
        return rcon(target["host"], target["port"], target["password"], 'clientkick %d "%s"' % (int(slot), reason))

    def _find_player(self, tid, slot, guid):
        """Looks the player up with a fresh rcon status, so a slot that changed hands is never hit."""
        target = self.targets().get(tid)
        if target is None:
            raise AdminError("server ne postoji (više)", 404)
        try:
            players = parse_rcon_status(rcon(target["host"], target["port"], target["password"], "status"))
        except RconError as e:
            raise AdminError("rcon: %s" % e, 502)
        for p in players:
            if p["slot"] == int(slot) and (str(guid) == p["guid"]):
                return target, p
        raise AdminError("igrač više nije na tom serveru", 404)

    def act(self, sess, req, addr=""):
        """Runs one moderation action. sess is the login session, req the JSON body."""
        action = str(req.get("action", ""))
        user, role = sess["user"], ROLES[sess["role"]]
        need = {"kick": 1, "ban": 1, "say": 1, "tell": 1, "unban": 2, "restart_match": 2, "stop_server": 2,
                "spawn_pause": 2, "spawn_resume": 2, "set_cvar": 2, "spawn_boss": 2, "rcon": 2,
                "zone_start": 2, "zone_stop": 2, "ac_clear": 1, "chat_unmute": 1,
                "perfmon_on": 2, "perfmon_off": 2,
                "update_check": 2, "update_apply": 2, "update_auto_on": 2, "update_auto_off": 2}
        if action not in need:
            raise AdminError("nepoznata radnja")
        if role < need[action]:
            self.audit.add(user, action, "odbijeno: nedovoljna prava", False, addr)
            raise AdminError("nemaš prava za tu radnju", 403)
        tid = str(req.get("server", ""))
        reason = clean_text(req.get("reason"), 80)
        try:
            detail = self._run(action, user, role, tid, req, reason)
        except AdminError as e:
            self.audit.add(user, action, "%s: %s" % (tid, e), False, addr)
            raise
        self.audit.add(user, action, detail, True, addr)
        self.discord.send("🛡️ **%s**: %s" % (user, detail), "actions")
        return detail

    def _run(self, action, user, role, tid, req, reason):
        if action == "unban":
            guid = str(req.get("guid", ""))
            if not self.bans.remove(guid):
                raise AdminError("ban ne postoji", 404)
            return "unban %s" % guid
        if action == "chat_unmute":
            guid = str(req.get("guid", ""))
            if not self.mutes.unmute(guid):
                raise AdminError("igrač nije utišan", 404)
            return "chat: skinuto utišavanje za %s" % guid
        if action == "ac_clear":
            guid = str(req.get("guid", ""))
            if not guid:
                raise AdminError("treba GUID")
            self.anticheat.clear(guid)
            return "anti cheat: obrisani bodovi za %s" % guid
        if action in ("perfmon_on", "perfmon_off"):
            on = action == "perfmon_on"
            self.console.perfmon.set_enabled(on, user)
            return "praćenje performansi %s" % ("uključeno" if on else "isključeno")
        if action.startswith("update_"):
            import btd_updater
            try:
                return "ažuriranje: " + self.console.sup.updater.console_action(action)
            except btd_updater.UpdateError as e:
                raise AdminError(str(e), 502)
        if action in ("spawn_pause", "spawn_resume"):
            kind = str(req.get("kind", "all"))
            kinds = ("game", "zone") if kind == "all" else (kind,)
            if any(k not in ("game", "zone") for k in kinds):
                raise AdminError("vrsta mora biti game, zone ili all")
            for k in kinds:
                self.console.sup.set_spawn_paused(k, action == "spawn_pause")
            return "%s stvaranja novih servera (%s)" % ("pauzirano" if action == "spawn_pause" else "nastavljeno", kind)
        if action in ("zone_start", "zone_stop"):
            sup = self.console.sup
            if not sup.zonescale.enabled:
                raise AdminError("autoscale safe zona nije uključen (safezone.enabled)")
            if action == "zone_stop":
                if tid not in sup.zonescale.zones:
                    raise AdminError("samo zone koje je pokrenuo autoscale se mogu gasiti", 404)
                sup.admin_zone.append(("stop", tid))
                return "gasim safe zonu %s" % tid
            sup.admin_zone.append(("start", None))
            return "pokrećem novu safe zonu"
        if action == "set_cvar":
            name = str(req.get("name", ""))
            limits = self.console.sup.cfg["allowed_settings"].get(name)
            if limits is None:
                raise AdminError("cvar nije u allowed_settings")
            try:
                value = int(str(req.get("value", "")).strip())
            except ValueError:
                raise AdminError("vrijednost mora biti cijeli broj")
            if not limits[0] <= value <= limits[1]:
                raise AdminError("%s mora biti od %s do %s" % (name, limits[0], limits[1]))
            games = [(t, g) for t, g in self.targets().items() if g["kind"] == "game"]
            if tid != "all":
                games = [(t, g) for t, g in games if t == tid]
            if not games:
                raise AdminError("nema takvog game servera", 404)
            done = []
            for t, g in games:
                try:
                    rcon(g["host"], g["port"], g["password"], "set %s %d" % (name, value))
                    done.append(t)
                except (RconError, OSError) as e:
                    raise AdminError("rcon %s: %s" % (t, e), 502)
            return "%s = %d na %s (vrijedi do kraja tog meča)" % (name, value, ", ".join(done))
        if action == "spawn_boss":
            boss = str(req.get("boss", "")).strip().lower()
            if not re.fullmatch(r"[1-7]|[a-z]{3,12}", boss):
                raise AdminError("boss: 1-7 ili ime (butcher reaper warlord brood tesla behemoth eye)")
            target = self.targets().get(tid)
            if target is None or target["kind"] != "game":
                raise AdminError("treba game server", 404)
            try:
                rcon(target["host"], target["port"], target["password"], "set btd_spawnboss %s" % boss)
            except (RconError, OSError) as e:
                raise AdminError("rcon: %s" % e, 502)
            return "boss %s na %s (radi samo dok traje val)" % (boss, target["name"])
        if action == "rcon":
            parts = str(req.get("command", "")).strip().split(None, 1)
            cmd = parts[0].lower() if parts else ""
            if cmd not in self.cfg["rcon_allowed"]:
                raise AdminError("naredba nije u rcon_allowed")
            arg = clean_text(parts[1], 100) if len(parts) > 1 else ""
            if cmd == "map" and not re.fullmatch(r"[A-Za-z0-9_]+", arg):
                raise AdminError("neispravno ime mape")
            target = self.targets().get(tid)
            if target is None:
                raise AdminError("server ne postoji", 404)
            try:
                out = rcon(target["host"], target["port"], target["password"], (cmd + " " + arg).strip())
            except (RconError, OSError) as e:
                raise AdminError("rcon: %s" % e, 502)
            out = re.sub(r"(?i)(g_password|\bpassword)\W+\S+", r"\1 ***", out or "")   # a game server's lock password never reaches the console
            return "rcon %s na %s: %s" % ((cmd + " " + arg).strip(), target["name"], re.sub(r"\s+", " ", out).strip()[:200])
        if action == "stop_server":
            server = self.console.sup.servers.get(tid)
            if server is None:
                raise AdminError("game server ne postoji", 404)
            self.console.sup.admin_stop.add(tid)    # the supervisor stops it in its own thread
            return "ugasio game server %s" % tid
        target = self.targets().get(tid)
        if target is None:
            raise AdminError("server ne postoji", 404)
        try:
            if action == "say":
                msg = clean_text(req.get("message"), 120)
                if not msg:
                    raise AdminError("poruka je prazna")
                rcon(target["host"], target["port"], target["password"], 'say "%s"' % msg)
                return "poruka svima na %s: %s" % (target["name"], msg)
            if action == "restart_match":
                rcon(target["host"], target["port"], target["password"], "map_restart")
                return "restart meča na %s" % target["name"]
            # kick, ban and tell need a player
            tgt, p = self._find_player(tid, req.get("slot", -1), req.get("guid", ""))
            if action == "tell":
                msg = clean_text(req.get("message"), 120)
                if not msg:
                    raise AdminError("poruka je prazna")
                rcon(tgt["host"], tgt["port"], tgt["password"], 'tell %d "%s"' % (p["slot"], msg))
                return "poruka igraču %s: %s" % (p["name"], msg)
            if action == "kick":
                self._kick_slot(tgt, p["slot"], reason or "Kick")
                return "kick %s (%s) s %s: %s" % (p["name"], p["guid"], tgt["name"], reason or "-")
            # ban
            if p["guid"] in ("0", "", "BOT"):
                raise AdminError("igrač nema GUID, ban nije moguć (koristi kick)")
            try:
                minutes = int(req.get("minutes", 0))
            except (TypeError, ValueError):
                raise AdminError("trajanje bana mora biti broj minuta")
            if minutes < 0:
                raise AdminError("trajanje bana mora biti broj minuta")
            if role < 2:
                limit = int(self.cfg["mod_max_ban_minutes"])
                if minutes <= 0 or minutes > limit:
                    raise AdminError("moderator smije banati najviše %d minuta" % limit, 403)
            self.bans.add(p["guid"], p["ip"], p["name"], reason or "-", user, minutes)
            self._kick_slot(tgt, p["slot"], "Ban: %s" % (reason or "-"))
            return "ban %s (%s) %s: %s" % (p["name"], p["guid"], ("%d min" % minutes) if minutes else "trajno", reason or "-")
        except RconError as e:
            raise AdminError("rcon: %s" % e, 502)

    # --------------------------------------------------------------- views

    def state(self, sess):
        now = time.time()
        with self.lock:
            servers = [{"id": tid, **{k: v for k, v in e.items() if k != "time"}, "age": int(now - e["time"])}
                       for tid, e in self.players.items()]
        return {"user": sess["user"], "role": sess["role"], "servers": servers,
                "suspects": self.anticheat.suspects(), "chat_mutes": self.mutes.listing(), "bans": self.bans.active(), "audit": self.audit.tail(60),
                "log_files": self.log_sources(), "spawn_paused": dict(self.console.sup.spawn_paused),
                "allowed_settings": self.console.sup.cfg["allowed_settings"], "rcon_allowed": self.cfg["rcon_allowed"],
                "auto_zones": sorted(self.console.sup.zonescale.zones) if self.console.sup.zonescale.enabled else None,
                "update": self.console.sup.updater.status(),
                "discord": self.discord.enabled, "mod_max_ban_minutes": int(self.cfg["mod_max_ban_minutes"])}

    def read_log(self, name, lines=200):
        path = self.cfg["log_files"].get(name)
        if not path:
            raise AdminError("log nije podešen", 404)
        try:
            with open(path, "rb") as f:
                f.seek(0, os.SEEK_END)
                size = f.tell()
                f.seek(max(0, size - 256 * 1024))
                data = f.read().decode("utf-8", "replace")
        except OSError as e:
            raise AdminError("ne mogu čitati log: %s" % e.strerror, 404)
        return "\n".join(data.splitlines()[-int(lines):])

    # --------------------------------------------------------------- live log streaming

    MAX_STREAMS = 6

    def log_sources(self):
        return ["supervisor"] + sorted(n for n in self.cfg["log_files"] if n != "supervisor")

    def open_stream(self):
        """Reserves one of the MAX_STREAMS live log slots (each one holds a server thread)."""
        with self.lock:
            if self.streams >= self.MAX_STREAMS:
                raise AdminError("previše otvorenih tokova loga", 429)
            self.streams += 1

    def close_stream(self):
        with self.lock:
            self.streams = max(0, self.streams - 1)

    def stream_log(self, name, backlog=200, poll=0.5, stop=lambda: False):
        """Yields log lines forever: the last `backlog` lines first, then new ones as they are written.
        Only "supervisor" and the names in log_files can be read, never a path from the client.
        Yields None every poll when idle so the caller can send a keep-alive and notice a dead client."""
        if name == "supervisor":
            ring = self.console.log_handler.lines
            sent = list(ring)[-backlog:]
            yield from sent
            last = sent[-1] if sent else None
            while not stop():
                cur = list(ring)
                if last is not None and last in cur:
                    idx = len(cur) - 1 - cur[::-1].index(last)
                    new = cur[idx + 1:]
                else:
                    new = cur if last is None else cur
                if new:
                    last = new[-1]
                    yield from new
                else:
                    yield None
                time.sleep(poll)
            return
        path = self.cfg["log_files"].get(name)
        if not path:
            raise AdminError("log nije podešen", 404)
        try:
            f = open(path, "rb")
        except OSError as e:
            raise AdminError("ne mogu čitati log: %s" % e.strerror, 404)
        with f:
            f.seek(0, os.SEEK_END)
            f.seek(max(0, f.tell() - 128 * 1024))
            first = f.read().decode("utf-8", "replace").splitlines()[-backlog:]
            yield from first
            pos = f.tell()
            ino = os.fstat(f.fileno()).st_ino
            buf = b""
            while not stop():
                try:
                    st = os.stat(path)
                except OSError:
                    yield None
                    time.sleep(poll)
                    continue
                if st.st_ino != ino or st.st_size < pos:        # rotated or truncated: start over
                    f.close()
                    try:
                        f = open(path, "rb")
                    except OSError:
                        yield None
                        time.sleep(poll)
                        continue
                    ino, pos, buf = os.fstat(f.fileno()).st_ino, 0, b""
                f.seek(pos)
                chunk = f.read(256 * 1024)
                pos = f.tell()
                if chunk:
                    buf += chunk
                    parts = buf.split(b"\n")
                    buf = parts.pop()                              # an unfinished last line waits
                    for line in parts:
                        yield line.decode("utf-8", "replace").rstrip("\r")
                else:
                    yield None
                    time.sleep(poll)

    def start(self):
        threading.Thread(target=self.poll_loop, name="btd-admin-poll", daemon=True).start()


def main(argv=None):
    argv = argv or sys.argv[1:]
    if argv[:1] == ["hash"]:
        import getpass
        pw = getpass.getpass("Lozinka: ")
        if pw != getpass.getpass("Ponovi: "):
            print("Lozinke se ne podudaraju.")
            return 1
        print(hash_password(pw))
        return 0
    print("Korištenje: python3 btd_modtools.py hash")
    return 1


if __name__ == "__main__":
    sys.exit(main())
