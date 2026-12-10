#!/usr/bin/env python3
"""
Before The Dawn - game server supervisor.

Starts CoD4X game servers only when the safe zone asks for one, and stops them
again when they are no longer needed. The safe zone (GSC) cannot start processes,
so the two talk through files in the shared btd_data folder:

  btd_data/requests/<request>.txt   written by the safe zone
      map=mp_example          map to load (optional, default from config)
      active=1                0 = no longer needed (match started or lobby closed); the
                              supervisor then deletes the file. GSC writes active=0 instead of
                              deleting, so it does not depend on FS_Remove.
      created=<getRealTime>   informational
      set_<dvar>=<int>        match settings; only dvars in allowed_settings, within their
                              range, are passed to the game server as +set <dvar> <value>
      slots=<n>               player slots of the match (lobby size, or only the members when
                              late join is off); the server gets btd_match_slots / sv_maxclients
                              from it and the resource check reserves RAM/CPU for that many players
      The safe zone rewrites an active request every 30 s. A request whose file has not
      changed for request_timeout seconds (safe zone crashed or restarted) is deleted.

  btd_data/assign/<request>.txt     written by this supervisor
      server_id=g28961
      address=1.2.3.4:28961
      state=starting | ready | failed | full | waiting
      reason=...              only for failed / full / waiting
      queue=<n>               only for waiting: place in the queue (1 = next)

  btd_data/running.txt              written by this supervisor
      servers=g28961,g28962   game servers that are running now (GSC can't list folders)

  btd_data/servers/<id>.txt         written by the game server (heartbeat)
      state=idle | in_match | ending
      players=<n>
      bots=<n>                load test bots among the players; they don't keep a server alive
      updated=<getRealTime>

Lifecycle of one game server:
  1. A request appears (the lobby leader pressed Start match; the match settings are
     locked from then on) -> if the machine has room for it (btd_resources.py), start a
     server on the first free port and write assign with state=starting; otherwise
     state=waiting. Requests are served first come, first served.
  2. The first heartbeat arrives -> assign state=ready (the safe zone can now
     send players there).
  3. The safe zone marks the request active=0 (or deletes it) when the match has
     started or the lobby was disbanded. From then on the server lives while it has players.
  4. No request and no players for idle_timeout seconds -> stop the server and
     clean up its files.

Run:  python3 btd_supervisor.py --config supervisor.json
Only the Python standard library is used, so it runs on Linux and Windows.
"""

import argparse
import json
import logging
import os
import secrets
import signal
import subprocess
import sys
import time

import btd_affinity
import btd_leaderboard
import btd_mapstats
import btd_mapview
import btd_maps
import btd_resources
import btd_social
import btd_updater
import btd_zonescale

DEFAULTS = {
    # Folder that holds requests/, assign/ and servers/. Must be the same folder the
    # servers use: <fs_homepath>/<fs_game>/<btd_data_dir>
    "data_dir": "./mods/btd_revamped/btd_data",
    # Working directory and command used to start one CoD4X server.
    "server_dir": ".",
    # Relative to server_dir. Linux: cod4x18_dedrun (32-bit), Windows: cod4x18_dedrun.exe
    "server_exe": "cod4x18_dedrun.exe" if os.name == "nt" else "cod4x18_dedrun",
    # Extra arguments for every game server. {port}, {server_id}, {map} and {home} (server_dir as
    # an absolute path) are filled in. fs_basepath/fs_homepath are set so that every server and
    # this supervisor use the same <home>/mods/btd_revamped/btd_data folder on Linux and Windows.
    "server_args": [
        "+set", "dedicated", "2",
        # No Steam authorization: players with a non-Steam CoD4 are not kicked ("Steam authorization failed").
        # CVAR_INIT in CoD4X, so it only works here on the command line, not in server.cfg.
        "+set", "sv_noauth", "1",
        "+set", "fs_basepath", "{home}",
        "+set", "fs_homepath", "{home}",
        "+set", "sv_maxclients", "8",
        "+set", "net_port", "{port}",
        "+set", "fs_game", "mods/btd_revamped",
        "+set", "btd_server_role", "game",
        "+set", "btd_server_id", "{server_id}",
        "+exec", "server.cfg",
        "+map", "{map}",
    ],
    "default_map": "mp_crash",
    # Address players use to connect; the port is appended.
    "public_ip": "127.0.0.1",
    "port_first": 28961,
    "port_last": 29010,        # 50 ports
    # Resource limits (btd_resources) still decide how many fit on the machine.
    "max_servers": 20,
    # Seconds without a request and without players before a server is stopped.
    "idle_timeout": 60,
    # Seconds a new server may take to send its first heartbeat.
    "boot_timeout": 120,
    # A heartbeat older than this means the server is hung.
    "heartbeat_timeout": 30,
    "poll_interval": 1.0,
    # A request file not rewritten for this long is stale and deleted.
    "request_timeout": 120,
    # Match settings the safe zone may set: dvar -> [min, max] (whole numbers only).
    "allowed_settings": {
        "btd_zombiewaves": [5, 50],
        "btd_maxzombies": [0, 250],
        "btd_zombiehealth": [100, 2000],
        "btd_zomdmg": [1, 50],
        "btd_zomspeed": [1, 10],
        "btd_grace_time": [10, 300],
        "btd_night": [0, 1],
        "btd_ammo_drops": [0, 1],
        "btd_trader": [0, 1],
        "scr_hardcore": [0, 1],
        "btd_hardcore": [0, 1],
        "scr_pistolonly": [0, 1],
        "btd_reward_pct": [50, 300],
        "btd_boss_interval": [0, 50],   # boss wave after this many waves, 0 = off
        "btd_boss_health": [10, 1000],  # boss health in percent
        "btd_boss_dmg": [10, 1000],     # boss damage in percent
    },
    # Maps the safe zone may ask for; empty = any map name made of letters, digits and _.
    "allowed_maps": [],
    # Seconds to wait before starting a new server for a request whose server failed.
    "retry_delay": 15,
    # Player slots when a request does not say (older safe zones) and the most a request may ask for.
    "default_slots": 24,
    "max_slots": 64,
    # sv_maxclients = slots + spare_clients, so a player who reconnects still finds a free client.
    "spare_clients": 1,
    # Name of a game match server in the server browser: prefix + readable map name. The prefix is
    # written to the match config together with btd_host_prefix, so the mod renames the server when
    # the map changes (sourcecode/btd_lobby/_game.gsc).
    "hostname_prefix": "Before The Dawn ReVamped - Game Match - ",
    # Lock every game server with a random password (g_password), new for each server start. Only
    # players sent by the safe zone get it (written to btd_data/secret/<server id>.txt, which the
    # lobby servers read and put into the client's connect command). Direct connects are refused
    # with "Invalid password". false = servers stay open (the mod still needs a ticket).
    "lock_game_servers": True,
    # Resource check before a new game server starts, see btd_resources.py for all keys.
    # {"enabled": false} turns it off.
    "resources": {},
    # Pin each game server to one CPU core, see btd_affinity.py for all keys.
    # {"mode": "auto", "reserve": [0]} keeps core 0 for the safe zone. On by default (auto, 2 servers per core, core 0 kept free on 3+ cores); "mode": "off" disables.
    "cpu_affinity": {},
    # Custom maps from GameBanana (map browser in the safe zone), see btd_maps.py for all keys.
    # {"enabled": false} turns it off.
    "maps": {},
    # Automatic safe zone (lobby) servers: start extra zones before the players of the running
    # matches come back and fill the existing ones, stop them again when empty. Off by default,
    # see btd_zonescale.py for all keys. {"enabled": true} turns it on.
    "safezone": {},
    # Top players for the safe zone's leaderboard menu, written to btd_data/leaderboard.txt, see
    # btd_leaderboard.py. {"enabled": false} turns it off.
    "leaderboard": {},
    # Friends and party: merges the presence and message files of the servers into what each
    # player's server reads, see btd_social.py. {"enabled": false} turns it off.
    "social": {},
    # Automatic updates from builds published as GitHub Releases, see btd_updater.py.
    # {"enabled": true} turns the background check and the automatic install on.
    "updates": {},
}


def read_kv(path):
    """Reads a key=value file. Returns a dict, or None if it does not exist or can't be read."""
    try:
        with open(path, "r", encoding="latin-1") as f:
            data = {}
            for line in f:
                line = line.rstrip("\r\n")
                if "=" not in line:
                    continue
                key, value = line.split("=", 1)
                if key:
                    data[key] = value
            return data
    except (FileNotFoundError, PermissionError, OSError):
        return None


def write_kv(path, data):
    """Writes a key=value file atomically, so GSC never reads half a file."""
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="latin-1", newline="\n") as f:
        for key, value in data.items():
            f.write("%s=%s\n" % (key, value))
    os.replace(tmp, path)


def new_password():
    """12 letters and digits: safe in a config file and in a client "set password" command."""
    alphabet = "abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    return "".join(secrets.choice(alphabet) for _ in range(12))


def clean_cfg_text(text):
    """Text for a quoted config value: no quotes, semicolons, backslashes or line breaks."""
    return "".join(c for c in str(text) if c not in '";\\\r\n' and c.isprintable()).strip()


def remove_file(path):
    try:
        os.remove(path)
    except FileNotFoundError:
        pass


def to_int(value, default=0):
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


class GameServer:
    def __init__(self, server_id, port, request, process):
        self.server_id = server_id
        self.port = port
        self.request = request          # request name this server was started for
        self.process = process
        self.map = ""
        self.slots = 0                  # player slots it was started with
        self.zombies = None             # btd_maxzombies it was started with (None = default)
        self.players = 0
        self.in_match = False
        self.core = None                # CPU core it is pinned to (None = not pinned)
        self.started = time.monotonic()
        self.ready = False
        self.last_busy = time.monotonic()   # last time it had a request or players
        self.last_heartbeat_seen = None     # (updated value, monotonic time we saw it change)


class Supervisor:
    def __init__(self, config, popen=subprocess.Popen, clock=time.monotonic, map_threads=True):
        self.cfg = dict(DEFAULTS)
        self.cfg.update(config)
        self.popen = popen
        self.clock = clock
        self.servers = {}   # server_id -> GameServer
        self.admin_stop = set()     # server ids the console (another thread) asks us to stop
        self.admin_zone = []        # ("start", None) / ("stop", zone id) from the console
        self.spawn_paused = {"game": False, "zone": False}   # set from the console, kept in data_dir/spawn_pause.json
        self.last_running = None
        self.retry_after = {}   # request name -> clock time before which we don't retry
        self.first_seen = {}    # request name -> clock time it was first seen (queue order)
        self.resources = btd_resources.ResourceMonitor(self.cfg["resources"], clock=clock,
                                                       log=logging.getLogger("btd_resources"),
                                                       data_dir=self.cfg["data_dir"])
        self.planner = btd_affinity.CorePlanner(self.cfg["cpu_affinity"])
        self.log = logging.getLogger("btd_supervisor")

        self.requests_dir = os.path.join(self.cfg["data_dir"], "requests")
        self.assign_dir = os.path.join(self.cfg["data_dir"], "assign")
        self.servers_dir = os.path.join(self.cfg["data_dir"], "servers")
        self.zones_dir = os.path.join(self.cfg["data_dir"], "zones")
        self.secret_dir = os.path.join(self.cfg["data_dir"], "secret")
        self.last_zones = None
        for d in (self.requests_dir, self.assign_dir, self.servers_dir, self.zones_dir, self.secret_dir,
                  os.path.join(self.zones_dir, "members"),
                  os.path.join(self.cfg["data_dir"], "trades")):	# player trade journal and audit log
            os.makedirs(d, exist_ok=True)
        for name in os.listdir(self.secret_dir):	# servers do not survive a supervisor restart
            remove_file(os.path.join(self.secret_dir, name))

        self.updater = btd_updater.from_supervisor_config(self.cfg)
        self.load_spawn_pause()
        self.zonescale = btd_zonescale.ZoneScaler(self, self.cfg["safezone"], popen=popen, clock=clock)

        self.mapstats = btd_mapstats.MapStats(self.cfg["data_dir"])
        self.leaderboard = btd_leaderboard.Leaderboard(self.cfg["data_dir"], self.cfg["leaderboard"], clock=clock)

        self.social = btd_social.Social(self.cfg["data_dir"], self.cfg["social"], public_ip=self.cfg["public_ip"],
                                        clock=clock)

        self.maps = None
        if self.cfg["maps"].get("enabled", True):
            self.maps = btd_maps.MapManager(self.cfg["maps"], self.cfg["data_dir"], self.cfg["server_dir"],
                                            log=logging.getLogger("btd_maps"), test_loader=self.test_load_map,
                                            threaded=map_threads)

    # ---------------------------------------------------------------- files

    def list_requests(self):
        names = []
        for entry in os.listdir(self.requests_dir):
            if not entry.endswith(".txt"):
                continue
            path = os.path.join(self.requests_dir, entry)
            data = read_kv(path)
            if data is not None and data.get("active") == "0":
                remove_file(path)
                continue
            try:
                age = time.time() - os.path.getmtime(path)
            except OSError:
                continue
            if age > self.cfg["request_timeout"]:
                self.log.info("request %s is stale (%ds old), removing it", entry[:-4], age)
                remove_file(path)
                continue
            names.append(entry[:-4])
        return sorted(names)

    def request_path(self, name):
        return os.path.join(self.requests_dir, name + ".txt")

    def assign_path(self, name):
        return os.path.join(self.assign_dir, name + ".txt")

    def secret_path(self, server_id):
        return os.path.join(self.secret_dir, server_id + ".txt")

    def status_path(self, server_id):
        return os.path.join(self.servers_dir, server_id + ".txt")

    def write_assign(self, name, server, state, reason="", queue=0):
        data = {"state": state}
        if queue:
            data["queue"] = str(queue)
        if server is not None:
            data["server_id"] = server.server_id
            data["address"] = "%s:%d" % (self.cfg["public_ip"], server.port)
        if reason:
            data["reason"] = reason
        write_kv(self.assign_path(name), data)

    # ---------------------------------------------------------------- start / stop

    def free_port(self):
        used = {s.port for s in self.servers.values()}
        for port in range(self.cfg["port_first"], self.cfg["port_last"] + 1):
            if port not in used:
                return port
        return None

    def request_slots(self, request):
        """Player slots a request asks for, within 1..max_slots."""
        slots = to_int((request or {}).get("slots"), 0)
        if slots <= 0:
            slots = self.cfg["default_slots"]
        return max(1, min(slots, self.cfg["max_slots"]))

    def request_zombies(self, request):
        """btd_maxzombies a request asks for, or None (server default; 0 = no cap, also None)."""
        value = to_int((request or {}).get("set_btd_maxzombies"), 0)
        if value <= 0:
            return None
        low, high = self.cfg["allowed_settings"].get("btd_maxzombies", [1, 1000])
        return value if low <= value <= high else None

    def running_sizes(self):
        return {s.server_id: (s.slots, s.zombies) for s in self.servers.values()}

    def placed_cores(self):
        """(core, estimated cpu %) of the running servers that are pinned."""
        model = self.resources.model()
        return [(s.core, self.resources.estimate(s.slots, model, s.zombies)[1])
                for s in self.servers.values()
                if s.core is not None and self.planner.kind("match", s.request, s.server_id) == "match"]

    def lobby_placed(self):
        """(core, 0) for every pinned lobby: the game servers typed "lobby" and the auto zones."""
        out = [(s.core, 0.0) for s in self.servers.values()
               if s.core is not None and self.planner.kind("match", s.request, s.server_id) == "lobby"]
        out += [(a.core, 0.0) for a in self.zonescale.zones.values() if getattr(a, "core", None) is not None]
        return out

    def pin_zone(self, process, zone_id):
        """Pins an auto safe zone. Returns the core or None (never raises, a zone runs unpinned)."""
        try:
            if not self.planner.enabled:
                return None
            core = self.planner.assigned(zone_id)
            if core is None and self.planner.kind("lobby", zone_id) == "lobby":
                core = self.planner.choose(0, self.lobby_placed(), "lobby")
            elif core is None:
                core = self.planner.choose(0, self.placed_cores(), "match")
            if core is not None and btd_affinity.set_affinity(process, [core]):
                self.log.info("%s pinned to CPU core %d", zone_id, core)
                return core
        except Exception as e:
            self.log.warning("pinning %s failed: %s", zone_id, e)
        return None

    def choose_core(self, request, name=None):
        """(ok, core). ok is False when affinity is on and no allowed core has room."""
        if not self.planner.enabled:
            return True, None
        fixed = self.planner.assigned(name)
        if fixed is not None:
            return True, fixed
        need = self.resources.estimate(self.request_slots(request), None, self.request_zombies(request))[1]
        kind = self.planner.kind("match", name)
        placed = self.lobby_placed() if kind == "lobby" else self.placed_cores()
        core = self.planner.choose(need, placed, kind)
        return core is not None, core

    def match_settings(self, request):
        """Validated (map, [(dvar, value), ...]) from a request; anything not allowed is dropped."""
        request = request or {}
        game_map = request.get("map", "")
        allowed_maps = self.cfg["allowed_maps"]
        valid_name = game_map != "" and all(c.isalnum() or c == "_" for c in game_map)
        installed = self.maps.installed_maps() if self.maps else []
        if not valid_name or (allowed_maps and game_map not in allowed_maps and game_map not in installed):
            if game_map:
                self.log.warning("ignoring map %r", game_map)
            game_map = self.cfg["default_map"]

        settings = []
        allowed = self.cfg["allowed_settings"]
        for key in sorted(request):
            if not key.startswith("set_"):
                continue
            dvar = key[4:]
            if dvar not in allowed:
                self.log.warning("ignoring setting %s (not in allowed_settings)", dvar)
                continue
            value = to_int(request[key], None)
            low, high = allowed[dvar]
            if value is None or value < low or value > high:
                self.log.warning("ignoring setting %s=%r (allowed %d..%d)", dvar, request[key], low, high)
                continue
            settings.append((dvar, value))
        if request.get("slots") is not None:
            slots = self.request_slots(request)
            settings.append(("btd_match_slots", slots))
            settings.append(("sv_maxclients", slots + self.cfg["spare_clients"]))
        return game_map, settings

    def build_command(self, port, server_id, game_map, settings, extra_cfg=None):
        home = os.path.abspath(self.cfg["server_dir"])
        args = [a.format(port=port, server_id=server_id, map=game_map, home=home) for a in self.cfg["server_args"]]
        # A setting from the request replaces the same "+set <dvar> <value>" in server_args
        # (e.g. sv_maxclients), so the command line holds every dvar once.
        overridden = {dvar for dvar, _ in settings}
        i = 0
        while i < len(args) - 2:
            if args[i] == "+set" and args[i + 1] in overridden:
                del args[i:i + 3]
            else:
                i += 1
        # The engine applies every "+set" at startup, before any "+exec", so server.cfg (and the
        # btd_*.cfg it execs) would override them. The settings are therefore also written to a
        # small config that is exec'd right before +map, after server.cfg.
        extra = []
        for dvar, value in settings:
            extra += ["+set", dvar, str(value)]
        if settings or extra_cfg:
            name = self.write_match_cfg(server_id, settings, extra_cfg)
            if name:
                extra += ["+exec", name]
        # "+devmap" (instead of "+map") starts the match with cheats on, so /god, /noclip and /give work.
        map_arg = next((a for a in ("+devmap", "+map") if a in args), None)
        if map_arg:
            i = args.index(map_arg)
            args = args[:i] + extra + args[i:]
        else:
            args += extra
        return [self.server_exe()] + args

    def match_cfg_path(self, server_id):
        """<mod folder>/btd_match_<id>.cfg; the mod folder holds btd_data (see data_dir)."""
        mod_dir = os.path.dirname(os.path.abspath(self.cfg["data_dir"]))
        return os.path.join(mod_dir, "btd_match_%s.cfg" % server_id)

    def write_match_cfg(self, server_id, settings, extra_cfg=None):
        """Writes the match settings as a config; returns the name to exec, or None."""
        path = self.match_cfg_path(server_id)
        try:
            with open(path, "w", newline="\n") as f:
                f.write("// written by btd_supervisor.py for %s, deleted when the server stops\n" % server_id)
                for dvar, value in settings:
                    f.write('set %s "%s"\n' % (dvar, value))
                for dvar, value in extra_cfg or []:
                    f.write('set %s "%s"\n' % (dvar, value))
        except OSError as e:
            self.log.warning("could not write %s: %s", path, e)
            return None
        return os.path.basename(path)

    def server_exe(self):
        """Absolute path of the server binary. Popen resolves a relative program path against
        the supervisor's own folder on Windows but against cwd on Linux, so never pass one."""
        exe = self.cfg["server_exe"]
        if os.path.isabs(exe):
            return exe
        return os.path.abspath(os.path.join(self.cfg["server_dir"], exe))

    def start_server(self, request_name, request, core=None):
        port = self.free_port()
        if port is None or len(self.servers) >= self.cfg["max_servers"]:
            return None

        server_id = "g%d" % port
        game_map, settings = self.match_settings(request)
        extra = self.identity_cfg(game_map)
        password = ""
        if self.cfg["lock_game_servers"]:
            password = new_password()
            extra.append(("g_password", password))
        cmd = self.build_command(port, server_id, game_map, settings, extra)
        if password and not self.write_secret(server_id, password):
            remove_file(self.match_cfg_path(server_id))
            return False

        # A status file left by an earlier crash must not look like a fresh heartbeat.
        remove_file(self.status_path(server_id))

        self.log.info("starting %s on port %d for request %s (map %s)", server_id, port, request_name, game_map)
        try:
            process = self.popen(cmd, cwd=self.cfg["server_dir"],
                                 stdin=subprocess.DEVNULL,
                                 stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL)
        except OSError as e:
            self.log.error("could not start %s: %s", server_id, e)
            remove_file(self.secret_path(server_id))
            remove_file(self.match_cfg_path(server_id))
            return False

        server = GameServer(server_id, port, request_name, process)
        server.map = game_map
        fixed = self.planner.assigned(server_id)
        if fixed is not None:
            core = fixed
        if core is not None:
            try:
                pinned = btd_affinity.set_affinity(process, [core])
            except Exception as e:  # affinity must never stop a match from starting
                self.log.warning("pinning %s failed: %s", server_id, e)
                pinned = False
            if pinned:
                server.core = core
                self.log.info("%s pinned to CPU core %d", server_id, core)
            else:
                self.log.warning("%s could not be pinned to CPU core %d", server_id, core)
        server.slots = self.request_slots(request)
        server.zombies = self.request_zombies(request)
        server.started = self.clock()
        server.last_busy = self.clock()
        self.servers[server_id] = server
        return server

    def map_title(self, game_map):
        """Readable map name: an installed map's own name, else the stock title, else the map name."""
        info = self.maps.installed.get(game_map) if self.maps else None
        return (info or {}).get("name") or btd_mapview.STOCK_TITLES.get(game_map) or game_map

    def identity_cfg(self, game_map):
        """Server name for the browser, as config lines for the match config."""
        prefix = clean_cfg_text(self.cfg["hostname_prefix"] + "x")[:-1]
        return [("sv_hostname", prefix + clean_cfg_text(self.map_title(game_map))),
                ("btd_host_prefix", prefix)]

    def write_secret(self, server_id, password):
        try:
            write_kv(self.secret_path(server_id), {"password": password})
        except OSError as e:
            self.log.error("could not write the password file of %s: %s", server_id, e)
            return False
        return True

    def test_load_map(self, map_name):
        """Starts a throw-away game server with a newly installed map and waits for its first
        heartbeat. Runs in the map download thread. Returns (ok, message)."""
        port = self.cfg["maps"].get("test_port", btd_maps.MAP_DEFAULTS["test_port"])
        timeout = self.cfg["maps"].get("test_timeout", btd_maps.MAP_DEFAULTS["test_timeout"])
        cmd = self.build_command(port, "maptest", map_name, [])
        status = self.status_path("maptest")
        remove_file(status)
        self.log.info("test loading %s on port %d", map_name, port)
        try:
            process = self.popen(cmd, cwd=self.cfg["server_dir"], stdin=subprocess.DEVNULL,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except OSError as e:
            return False, "could not start the test server"
        try:
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                if process.poll() is not None:
                    return False, "server stopped"
                if os.path.exists(status):
                    return True, ""
                time.sleep(1)
            return False, "no heartbeat in %ds" % timeout
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
            remove_file(status)

    def stop_server(self, server, why):
        self.log.info("stopping %s (%s)", server.server_id, why)
        if server.process.poll() is None:
            server.process.terminate()
            try:
                server.process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                server.process.kill()
        remove_file(self.status_path(server.server_id))
        remove_file(self.match_cfg_path(server.server_id))
        remove_file(self.secret_path(server.server_id))
        if server.request and os.path.exists(self.request_path(server.request)):
            assign = read_kv(self.assign_path(server.request))
            if assign and assign.get("server_id") == server.server_id:
                self.write_assign(server.request, None, "failed", why)
                self.retry_after[server.request] = self.clock() + self.cfg["retry_delay"]
        self.mapstats.finish(server.server_id)
        del self.servers[server.server_id]

    # ---------------------------------------------------------------- main loop

    def spawn_pause_path(self):
        return os.path.join(self.cfg["data_dir"], "spawn_pause.json")

    def load_spawn_pause(self):
        try:
            with open(self.spawn_pause_path(), encoding="utf-8") as f:
                data = json.load(f)
            for kind in self.spawn_paused:
                self.spawn_paused[kind] = bool(data.get(kind))
        except (OSError, ValueError, AttributeError):
            pass
        if any(self.spawn_paused.values()):
            self.log.warning("spawning is paused: %s", ", ".join(k for k, v in self.spawn_paused.items() if v))

    def set_spawn_paused(self, kind, paused):
        """Pauses or resumes starting new game servers ("game") or safe zones ("zone"). Running ones stay.
        Safe to call from the console thread; the state survives a supervisor restart."""
        if kind not in self.spawn_paused:
            raise ValueError(kind)
        self.spawn_paused[kind] = bool(paused)
        tmp = self.spawn_pause_path() + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(self.spawn_paused, f)
        os.replace(tmp, self.spawn_pause_path())

    def tick(self):
        now = self.clock()
        requests = self.list_requests()

        while self.admin_stop:
            server = self.servers.get(self.admin_stop.pop())
            if server is not None:
                self.stop_server(server, "stopped by an admin from the console")

        while self.admin_zone:
            op, zid = self.admin_zone.pop(0)
            if self.zonescale.enabled:
                self.zonescale.admin_op(op, zid)

        self.sample_resources()

        # Requests whose assignment is gone (or never made) need a server. First come, first
        # served: once one has to wait for resources, the ones after it wait too.
        for name in requests:
            self.first_seen.setdefault(name, now)
        queue = 0
        for name in sorted(requests, key=lambda n: (self.first_seen[n], n)):
            assign = read_kv(self.assign_path(name))
            if assign and assign.get("state") in ("starting", "ready") and assign.get("server_id") in self.servers:
                continue
            if now < self.retry_after.get(name, 0):
                continue
            request = read_kv(self.request_path(name))
            if self.spawn_paused["game"] or self.updater.holding():
                queue += 1
                self.write_assign(name, None, "waiting", "spawning of new servers is paused by an admin" if self.spawn_paused["game"]
                                  else "the server is waiting to install an update", queue)
                continue
            if queue == 0:
                ok, why = self.resources.check(self.request_slots(request), self.running_sizes(),
                                               self.request_zombies(request))
                if not ok:
                    queue = 1
                    self.log.info("request %s waits: %s", name, why)
                    self.write_assign(name, None, "waiting", why, queue)
                    continue
                ok, core = self.choose_core(request, name)
                if not ok:
                    queue = 1
                    why = "no CPU core has room"
                    self.log.info("request %s waits: %s", name, why)
                    self.write_assign(name, None, "waiting", why, queue)
                    continue
            else:
                queue += 1
                self.write_assign(name, None, "waiting", "waiting for an earlier match", queue)
                continue
            server = self.start_server(name, request, core)
            if server is None:
                self.write_assign(name, None, "full", "max_servers reached")
            elif server is False:
                self.write_assign(name, None, "failed", "could not start the server process")
                self.retry_after[name] = now + self.cfg["retry_delay"]
            else:
                self.write_assign(name, server, "starting")

        # An assignment only answers its request: once the request is gone, so is the answer.
        for entry in os.listdir(self.assign_dir):
            if entry.endswith(".txt") and entry[:-4] not in requests:
                remove_file(os.path.join(self.assign_dir, entry))
        for name in list(self.retry_after):
            if name not in requests:
                del self.retry_after[name]
        for name in list(self.first_seen):
            if name not in requests:
                del self.first_seen[name]

        for server in list(self.servers.values()):
            if server.process.poll() is not None:
                self.stop_server(server, "process exited with code %s" % server.process.returncode)
                continue

            status = read_kv(self.status_path(server.server_id))
            has_request = server.request in requests
            if not has_request:
                server.request = None

            if status is None:
                if now - server.started > self.cfg["boot_timeout"]:
                    self.stop_server(server, "no heartbeat after %ds" % self.cfg["boot_timeout"])
                elif has_request:
                    server.last_busy = now
                continue

            # The heartbeat carries the game's own clock; we only check that it keeps changing.
            updated = status.get("updated")
            if server.last_heartbeat_seen is None or server.last_heartbeat_seen[0] != updated:
                server.last_heartbeat_seen = (updated, now)
            elif now - server.last_heartbeat_seen[1] > self.cfg["heartbeat_timeout"]:
                self.stop_server(server, "heartbeat stopped")
                continue

            if not server.ready:
                server.ready = True
                if has_request:
                    self.write_assign(server.request, server, "ready")
                self.log.info("%s is ready", server.server_id)

            players = to_int(status.get("players"))
            server.players = players
            server.in_match = status.get("state") == "in_match"
            self.mapstats.observe(server.server_id, server.map, server.in_match and players - to_int(status.get("bots")) > 0,
                                  to_int(status.get("wave")), players)
            # Load test bots (btd_loadtest_bots) count as players but never leave on their own.
            real_players = players - to_int(status.get("bots"))
            if has_request or real_players > 0:
                server.last_busy = now
            elif now - server.last_busy > self.cfg["idle_timeout"]:
                self.stop_server(server, "idle for %ds" % self.cfg["idle_timeout"])

        self.write_running()
        self.write_zones()
        self.zonescale.tick()
        self.write_capacity()
        self.leaderboard.tick()
        self.social.tick()

        if self.maps:
            try:
                self.maps.tick()
            except OSError as e:
                self.log.error("map downloads: %s", e)

    def write_zones(self):
        """Lists the safe zones that wrote their lobby file in the last minute, for the other zones
        (GSC can't list folders): zones/index.txt  zones=z28960,z28950. Removes files of zones
        that have been gone for a day."""
        now = time.time()
        zones = []
        for entry in os.listdir(self.zones_dir):
            if not (entry.startswith("z") and entry.endswith(".txt")) or entry == "index.txt":
                continue
            path = os.path.join(self.zones_dir, entry)
            try:
                age = now - os.path.getmtime(path)
            except OSError:
                continue
            if age > 86400:
                remove_file(path)
            elif age <= 60:
                zones.append(entry[:-4])
        value = ",".join(sorted(zones))
        if value != self.last_zones:
            write_kv(os.path.join(self.zones_dir, "index.txt"), {"zones": value})
            self.last_zones = value

    def sample_resources(self):
        servers = {}
        for s in self.servers.values():
            servers[s.server_id] = (getattr(s.process, "pid", None), s.players, s.in_match)
        self.resources.sample(servers)

    def write_capacity(self):
        if not self.resources.enabled or self.resources.last_sample != self.clock():
            return  # only right after a new sample
        write_kv(os.path.join(self.cfg["data_dir"], "capacity.txt"),
                 self.resources.capacity(self.running_sizes(), self.cfg["max_slots"]))

    def write_running(self):
        running = ",".join(sorted(self.servers))
        if running != self.last_running:
            write_kv(os.path.join(self.cfg["data_dir"], "running.txt"), {"servers": running})
            self.last_running = running

    def shutdown(self):
        self.updater.stop()
        for server in list(self.servers.values()):
            self.stop_server(server, "supervisor shutting down")
        self.zonescale.shutdown()
        self.write_running()

    def run(self):
        # systemd (and kill) stop the supervisor with SIGTERM: shut the game servers down cleanly.
        def on_term(signum, frame):
            raise KeyboardInterrupt
        try:
            signal.signal(signal.SIGTERM, on_term)
        except (ValueError, AttributeError):
            pass
        exe = self.server_exe()
        if not os.path.isfile(exe):
            self.log.error("server binary not found: %s (check server_dir / server_exe)", exe)
        elif os.name != "nt" and not os.access(exe, os.X_OK):
            self.log.error("server binary is not executable: run  chmod +x %s", exe)
        self.log.info("watching %s (max %d servers, ports %d-%d)", self.cfg["data_dir"],
                      self.cfg["max_servers"], self.cfg["port_first"], self.cfg["port_last"])
        try:
            while True:
                try:
                    self.tick()
                except OSError as e:
                    self.log.error("tick failed: %s", e)
                time.sleep(self.cfg["poll_interval"])
        except KeyboardInterrupt:
            pass
        finally:
            self.shutdown()


def main(argv=None):
    parser = argparse.ArgumentParser(description="Starts and stops BTD game servers on demand.")
    parser.add_argument("--config", help="JSON file with settings (see supervisor.example.json)")
    parser.add_argument("-v", "--verbose", action="store_true")
    parser.add_argument("--console-port", type=int, help="start the monitoring console on this port "
                        "(127.0.0.1 only unless console.password is set; see btd_console.py)")
    args = parser.parse_args(argv)

    logging.basicConfig(level=logging.DEBUG if args.verbose else logging.INFO,
                        format="%(asctime)s %(levelname)s %(message)s")

    config = {}
    if args.config:
        with open(args.config, "r", encoding="utf-8") as f:
            config = json.load(f)

    supervisor = Supervisor(config)
    supervisor.updater.start()    # does nothing unless "updates": {"enabled": true}
    import btd_console  # monitoring web page, off unless config has "console" or --console-port
    btd_console.start(supervisor, args.console_port)
    supervisor.run()


if __name__ == "__main__":
    sys.exit(main())
