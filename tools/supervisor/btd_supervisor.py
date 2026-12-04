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
      version=<n>             bumped by the safe zone whenever the match settings change
      set_<dvar>=<int>        match settings; only dvars in allowed_settings, within their
                              range, are passed to the game server as +set <dvar> <value>
      The safe zone rewrites an active request every 30 s. A request whose file has not
      changed for request_timeout seconds (safe zone crashed or restarted) is deleted.

  btd_data/assign/<request>.txt     written by this supervisor
      server_id=g28961
      address=1.2.3.4:28961
      state=starting | ready | failed | full
      version=<n>             settings version the server was started with
      reason=...              only for failed / full

  btd_data/running.txt              written by this supervisor
      servers=g28961,g28962   game servers that are running now (GSC can't list folders)

  btd_data/servers/<id>.txt         written by the game server (heartbeat)
      state=idle | in_match | ending
      players=<n>
      updated=<getRealTime>

Lifecycle of one game server:
  1. A request appears -> start a server on the first free port, write assign
     with state=starting.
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
import subprocess
import sys
import time

DEFAULTS = {
    # Folder that holds requests/, assign/ and servers/. Must be the same folder the
    # servers use: <fs_homepath>/<fs_game>/<btd_data_dir>
    "data_dir": "./mods/btd/btd_data",
    # Working directory and command used to start one CoD4X server.
    "server_dir": ".",
    "server_exe": "./cod4x18_dedrun",
    # Extra arguments for every game server. {port}, {server_id} and {map} are filled in.
    "server_args": [
        "+set", "dedicated", "2",
        "+set", "net_port", "{port}",
        "+set", "fs_game", "mods/btd",
        "+set", "btd_server_role", "game",
        "+set", "btd_server_id", "{server_id}",
        "+exec", "server.cfg",
        "+map", "{map}",
    ],
    "default_map": "mp_crash",
    # Address players use to connect; the port is appended.
    "public_ip": "127.0.0.1",
    "port_first": 28961,
    "port_last": 28980,
    "max_servers": 6,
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
        "btd_maxzombies": [20, 50],
        "btd_zombiehealth": [100, 2000],
        "btd_zomdmg": [1, 50],
        "btd_zomspeed": [1, 10],
        "btd_grace_time": [10, 300],
        "btd_night": [0, 1],
        "btd_ammo_drops": [0, 1],
        "btd_trader": [0, 1],
        "scr_hardcore": [0, 1],
        "scr_pistolonly": [0, 1],
        "btd_reward_pct": [50, 200],
    },
    # Maps the safe zone may ask for; empty = any map name made of letters, digits and _.
    "allowed_maps": [],
    # When the settings of a request change while its server has no players, the server is
    # restarted with the new settings once they have been unchanged for this many seconds.
    "settings_debounce": 3,
    # Seconds to wait before starting a new server for a request whose server failed.
    "retry_delay": 15,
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
        self.started = time.monotonic()
        self.version = "0"
        self.settings_key = ()
        self.ready = False
        self.last_busy = time.monotonic()   # last time it had a request or players
        self.last_heartbeat_seen = None     # (updated value, monotonic time we saw it change)


class Supervisor:
    def __init__(self, config, popen=subprocess.Popen, clock=time.monotonic):
        self.cfg = dict(DEFAULTS)
        self.cfg.update(config)
        self.popen = popen
        self.clock = clock
        self.servers = {}   # server_id -> GameServer
        self.last_running = None
        self.retry_after = {}   # request name -> clock time before which we don't retry
        self.pending_version = {}   # request name -> (version, clock time first seen)
        self.log = logging.getLogger("btd_supervisor")

        self.requests_dir = os.path.join(self.cfg["data_dir"], "requests")
        self.assign_dir = os.path.join(self.cfg["data_dir"], "assign")
        self.servers_dir = os.path.join(self.cfg["data_dir"], "servers")
        for d in (self.requests_dir, self.assign_dir, self.servers_dir):
            os.makedirs(d, exist_ok=True)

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

    def status_path(self, server_id):
        return os.path.join(self.servers_dir, server_id + ".txt")

    def write_assign(self, name, server, state, reason=""):
        data = {"state": state}
        if server is not None:
            data["server_id"] = server.server_id
            data["address"] = "%s:%d" % (self.cfg["public_ip"], server.port)
            data["version"] = server.version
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

    def match_settings(self, request):
        """Validated (map, [(dvar, value), ...]) from a request; anything not allowed is dropped."""
        request = request or {}
        game_map = request.get("map", "")
        allowed_maps = self.cfg["allowed_maps"]
        valid_name = game_map != "" and all(c.isalnum() or c == "_" for c in game_map)
        if not valid_name or (allowed_maps and game_map not in allowed_maps):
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
        return game_map, settings

    def build_command(self, port, server_id, game_map, settings):
        args = [a.format(port=port, server_id=server_id, map=game_map) for a in self.cfg["server_args"]]
        # Settings go right before +map, after +exec server.cfg, so the config can't override them.
        extra = []
        for dvar, value in settings:
            extra += ["+set", dvar, str(value)]
        if "+map" in args:
            i = args.index("+map")
            args = args[:i] + extra + args[i:]
        else:
            args += extra
        return [self.cfg["server_exe"]] + args

    def start_server(self, request_name, request):
        port = self.free_port()
        if port is None or len(self.servers) >= self.cfg["max_servers"]:
            return None

        server_id = "g%d" % port
        game_map, settings = self.match_settings(request)
        cmd = self.build_command(port, server_id, game_map, settings)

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
            return False

        server = GameServer(server_id, port, request_name, process)
        server.version = (request or {}).get("version", "0")
        server.settings_key = (game_map, tuple(settings))
        server.started = self.clock()
        server.last_busy = self.clock()
        self.servers[server_id] = server
        return server

    def server_for_request(self, name):
        for server in self.servers.values():
            if server.request == name:
                return server
        return None

    def stop_server(self, server, why, keep_assign=False):
        self.log.info("stopping %s (%s)", server.server_id, why)
        if server.process.poll() is None:
            server.process.terminate()
            try:
                server.process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                server.process.kill()
        remove_file(self.status_path(server.server_id))
        if not keep_assign and server.request and os.path.exists(self.request_path(server.request)):
            assign = read_kv(self.assign_path(server.request))
            if assign and assign.get("server_id") == server.server_id:
                self.write_assign(server.request, None, "failed", why)
                self.retry_after[server.request] = self.clock() + self.cfg["retry_delay"]
        del self.servers[server.server_id]

    # ---------------------------------------------------------------- main loop

    def tick(self):
        now = self.clock()
        requests = self.list_requests()

        # A lobby that changed its settings gets a fresh server, as long as nobody is on it yet.
        for name in requests:
            server = self.server_for_request(name)
            if server is None:
                continue
            request = read_kv(self.request_path(name))
            version = (request or {}).get("version", "0")
            if version == server.version:
                self.pending_version.pop(name, None)
                continue
            first_seen = self.pending_version.get(name)
            if first_seen is None or first_seen[0] != version:
                self.pending_version[name] = (version, now)
                continue
            if now - first_seen[1] < self.cfg["settings_debounce"]:
                continue
            status = read_kv(self.status_path(server.server_id)) or {}
            if to_int(status.get("players")) > 0:
                continue
            game_map, settings = self.match_settings(request)
            if (game_map, tuple(settings)) == server.settings_key:
                server.version = version    # nothing that matters changed
                self.write_assign(name, server, "ready" if server.ready else "starting")
                continue
            self.log.info("settings of %s changed, restarting %s", name, server.server_id)
            self.stop_server(server, "settings changed", keep_assign=True)
            self.pending_version.pop(name, None)
            new = self.start_server(name, request)
            if new:
                self.write_assign(name, new, "starting")
            else:
                self.write_assign(name, None, "failed", "could not restart the server")
                self.retry_after[name] = now + self.cfg["retry_delay"]

        # Requests whose assignment is gone (or never made) need a server.
        for name in requests:
            assign = read_kv(self.assign_path(name))
            if assign and assign.get("state") in ("starting", "ready") and assign.get("server_id") in self.servers:
                continue
            if now < self.retry_after.get(name, 0):
                continue
            server = self.start_server(name, read_kv(self.request_path(name)))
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
            if has_request or players > 0:
                server.last_busy = now
            elif now - server.last_busy > self.cfg["idle_timeout"]:
                self.stop_server(server, "idle for %ds" % self.cfg["idle_timeout"])

        self.write_running()

    def write_running(self):
        running = ",".join(sorted(self.servers))
        if running != self.last_running:
            write_kv(os.path.join(self.cfg["data_dir"], "running.txt"), {"servers": running})
            self.last_running = running

    def shutdown(self):
        for server in list(self.servers.values()):
            self.stop_server(server, "supervisor shutting down")
        self.write_running()

    def run(self):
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
    args = parser.parse_args(argv)

    logging.basicConfig(level=logging.DEBUG if args.verbose else logging.INFO,
                        format="%(asctime)s %(levelname)s %(message)s")

    config = {}
    if args.config:
        with open(args.config, "r", encoding="utf-8") as f:
            config = json.load(f)

    Supervisor(config).run()


if __name__ == "__main__":
    sys.exit(main())
