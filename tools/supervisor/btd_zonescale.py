"""
Before The Dawn - automatic safe zone (lobby) servers.

A safe zone has a fixed number of client slots (sv_maxclients, 40 by default). Players in a match
leave their zone, and when the match ends the game server sends all of them back, so a zone that
looks half empty now can be full in a few minutes. This module lets the supervisor start extra safe
zones before that happens, and stop them again when they are no longer needed.

Projected capacity
    free slots of every live safe zone                       (maxclients - players, per zone file)
  - players who are in a match and will come back            (heartbeat players + reserved tickets
                                                              of every running game server)
  = projected free slots

  Example: 2 zones with 2 free slots each, 2 matches with 24 players each: 4 - 48 = -44. With
  min_free = 8 and 40 slots per zone the supervisor starts 2 new zones (one every start_interval
  seconds) while the matches are still running. Zones that are starting count with all their slots,
  so it never starts more than needed.

  Players who wait in the queue (state=waiting) are still in a zone, so they are already counted in
  that zone's player number; they are not added a second time.

Hysteresis and cooldowns
  - scale out: projected free < min_free
  - scale in : an auto started zone is drained and stopped when it has had no players for
               idle_timeout seconds AND the projected free slots without it are still at least
               min_free + hysteresis, and more than min_zones zones are alive.
  - start_interval: at least this many seconds between two zone starts (a start takes a while, the
               numbers need time to follow).
  - drain_time: a zone that is about to stop is first taken out of zones/return.txt, so no game
               server sends anyone there. If a player shows up anyway, the stop is cancelled.
  - Only zones this supervisor started are ever stopped. Zones started by hand (btd-lobby@N,
    start_lobby.bat) are counted, never touched.

Ports
  Auto zones use port_first..port_last (default 28900-28949). They must not overlap the game server
  ports (port_first..port_last of the supervisor) or the map test port. A port is skipped when it is
  in use (UDP bind test), or when a live zone file says a zone uses it.

Resources
  A new zone only starts when btd_resources.py says the machine has room for it (RAM / CPU); a
  zone counts as a server with `slots` slots and no zombies. max_zones limits the number of zones
  alive at once (manual ones included).

Files (btd_data/zones/)
  z<port>.txt        written by each safe zone (GSC): players, maxclients, lobbies. Read here.
  index.txt          written by the supervisor (write_zones in btd_supervisor.py): zones=z28960,z28950
  return.txt         written here every few seconds, read by the game servers (GSC send_to_lobby) to
                     choose the zone a player goes back to:
                         updated=<epoch>  count=<n>  addr<i>=ip:port  free<i>=<free slots>
                     Players are spread over the zones in proportion to their free slots, so a new
                     empty zone fills first. Zones that are draining are not listed.
  scale.txt          status for humans and the console: live zones, free, returning, projected, ...

Auto zones are started like start_lobby.sh / start_lobby.bat, plus a small config
(<mod folder>/btd_zone_<port>.cfg, exec'd after server_lobby.cfg) that sets sv_maxclients, the
zone name and btd_zone_auto 1.
"""

import logging
import os
import socket
import subprocess
import time

ZONE_DEFAULTS = {
    "enabled": False,
    # Ports of auto started zones. Port 28960 is meant for the first, manual zone, 28950-28959 for more manual ones.
    "port_first": 28900,
    "port_last": 28949,       # 50 ports
    # Most zones alive at once, manual ones included.
    "max_zones": 10,
    # Never stop below this many live zones (manual ones included).
    "min_zones": 1,
    # sv_maxclients of an auto started zone, and of a zone whose file has no "maxclients" yet.
    "slots": 40,
    # Scale out when the projected free slots drop below this.
    "min_free": 8,
    # Scale in only when this many slots more than min_free would stay free without the zone.
    "hysteresis": 16,
    # Seconds an auto zone must be empty before it is drained.
    "idle_timeout": 600,
    # Seconds between two zone starts.
    "start_interval": 15,
    # Seconds a zone is hidden from return.txt before it is stopped.
    "drain_time": 15,
    # Seconds a new zone may take to write its zone file.
    "boot_timeout": 120,
    # A zone file not rewritten for this long is a dead zone (the zone writes every 2 s).
    "alive_age": 20,
    # Percent of the players in matches (and with tickets) that are expected to come back.
    "return_pct": 100,
    # btd_zone_reserve of an auto zone: its last slots are kept for players coming back from a match,
    # new players who connect into them are sent to another zone (0 = off).
    "reserve": 4,
    # Seconds a zone that failed to start is not retried.
    "retry_delay": 60,
    # Map and config of an auto zone. cfg is exec'd by the zone; name_prefix + port is its name.
    "map": "mp_sbase",
    "cfg": "server_lobby.cfg",
    # name_prefix + number is the short zone name in the lobby lists (btd_zone_name); hostname_prefix + number
    # is the name in the server browser (sv_hostname). The number is the port's place in port_first..port_last.
    "name_prefix": "Lobby #",
    "hostname_prefix": "Before The Dawn ReVamped - Lobby #",
    # Command line. {port}, {zone_id}, {map}, {cfg}, {maxclients}, {home} and {zone_cfg} are filled in.
    "server_args": [
        "+set", "dedicated", "2",
        "+set", "fs_basepath", "{home}",
        "+set", "fs_homepath", "{home}",
        "+set", "net_port", "{port}",
        "+set", "sv_maxclients", "{maxclients}",
        "+set", "fs_game", "mods/btd_revamped",
        "+set", "btd_server_role", "lobby",
        "+exec", "{cfg}",
        "+exec", "{zone_cfg}",
        "+map", "{map}",
    ],
    # Port of the entry server (btd_zone_gate). 0 = none. With it, return.txt carries "entry=<ip:port>" and
    # game servers send players coming back from a match there too, so the supervisor's zone choice
    # (one shared count) decides where they go. Parties still go straight to one zone.
    "gate_port": 0,
    # How often return.txt / scale.txt are written (seconds).
    "write_interval": 3,
}


class AutoZone:
    def __init__(self, port, process, now):
        self.port = port
        self.zone_id = "z%d" % port
        self.process = process
        self.started = now
        self.ready = False
        self.empty_since = None     # clock time since which the zone has had no players
        self.drain_until = None     # clock time at which a draining zone is stopped
        self.core = None            # CPU core it is pinned to (None = not pinned)


def zone_id(port):
    return "z%d" % port


class ZoneScaler:
    """Owned by the Supervisor; tick() is called once per supervisor tick."""

    def __init__(self, sup, cfg, popen=subprocess.Popen, clock=time.monotonic,
                 port_free=None):
        self.sup = sup
        self.cfg = dict(ZONE_DEFAULTS)
        self.cfg.update(cfg or {})
        self.popen = popen
        self.clock = clock
        self.log = logging.getLogger("btd_zonescale")
        self.zones = {}             # zone_id -> AutoZone (started by us)
        self.last_start = None
        self.failed_until = {}      # port -> clock time
        self.last_write = None
        self.port_free = port_free or self._udp_port_free
        self.state = {}
        self.enabled = bool(self.cfg["enabled"])
        if self.enabled:
            self.enabled = self.validate()

    # ---------------------------------------------------------------- setup

    def validate(self):
        c = self.cfg
        sup = self.sup.cfg
        if c["port_first"] > c["port_last"]:
            self.log.error("safezone autoscale off: port_first > port_last")
            return False
        low, high = sup["port_first"], sup["port_last"]
        test_port = (sup.get("maps") or {}).get("test_port", 29050)
        if c["port_first"] <= high and c["port_last"] >= low:
            self.log.error("safezone autoscale off: ports %d-%d overlap the game server ports %d-%d",
                           c["port_first"], c["port_last"], low, high)
            return False
        if c["port_first"] <= test_port <= c["port_last"]:
            self.log.error("safezone autoscale off: the map test port %d is in %d-%d",
                           test_port, c["port_first"], c["port_last"])
            return False
        if c["slots"] < 2 or c["slots"] > 64:
            self.log.error("safezone autoscale off: slots must be 2..64")
            return False
        self.log.info("safe zone autoscale on: ports %d-%d, %d slots each, max %d zones, min free %d",
                      c["port_first"], c["port_last"], c["slots"], c["max_zones"], c["min_free"])
        return True

    @staticmethod
    def _udp_port_free(port):
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            s.bind(("0.0.0.0", port))
            return True
        except OSError:
            return False
        finally:
            s.close()

    # ---------------------------------------------------------------- reading the zones

    def read_zones(self):
        """{zone_id: {"port", "players", "maxclients", "auto"}} for every live zone (manual and auto)."""
        from btd_supervisor import read_kv, to_int
        out = {}
        zones_dir = self.sup.zones_dir
        now = time.time()
        try:
            entries = os.listdir(zones_dir)
        except OSError:
            return out
        for entry in entries:
            if not (entry.startswith("z") and entry.endswith(".txt")):
                continue
            zid = entry[:-4]
            try:
                port = int(zid[1:])
            except ValueError:
                continue
            path = os.path.join(zones_dir, entry)
            try:
                age = now - os.path.getmtime(path)
            except OSError:
                continue
            if age > self.cfg["alive_age"]:
                continue
            data = read_kv(path) or {}
            maxclients = to_int(data.get("maxclients"), 0)
            if maxclients <= 0:
                maxclients = self.cfg["slots"]
            out[zid] = {"port": port, "players": max(0, to_int(data.get("players"), 0)),
                        "maxclients": maxclients, "auto": zid in self.zones}
        return out

    def returning_players(self):
        """Players in matches (and with tickets that are not used yet) who will come back."""
        total = 0
        for s in self.sup.servers.values():
            if not s.ready:
                continue    # still starting: its players are still in a zone
            status = self.sup_read(s.server_id) or {}
            from btd_supervisor import to_int
            real = max(0, to_int(status.get("players")) - to_int(status.get("bots")))
            total += real + max(0, to_int(status.get("reserved")))
        return int(total * self.cfg["return_pct"] / 100.0 + 0.5)

    def sup_read(self, server_id):
        from btd_supervisor import read_kv
        return read_kv(self.sup.status_path(server_id))

    # ---------------------------------------------------------------- the decision

    def projection(self, live=None):
        """Returns a dict with the numbers behind every decision."""
        live = self.read_zones() if live is None else live
        draining = {z for z, a in self.zones.items() if a.drain_until is not None}
        free = sum(max(0, z["maxclients"] - z["players"]) for zid, z in live.items() if zid not in draining)
        pending = 0     # zones that are starting: they will have all their slots
        for zid, a in self.zones.items():
            if zid not in live and a.process.poll() is None:
                pending += self.cfg["slots"]
        returning = self.returning_players()
        waiting = self.gate_waiting()
        return {"live": live, "free": free, "pending": pending, "returning": returning, "waiting": waiting,
                "projected": free + pending - returning - waiting, "draining": draining}

    def gate_waiting(self):
        """Players held at the entry server (btd_zone_gate) because every zone was full."""
        from btd_supervisor import read_kv, to_int
        path = os.path.join(self.sup.zones_dir, "gate.txt")
        try:
            if time.time() - os.path.getmtime(path) > 10:
                return 0    # the entry server is not running (or stuck): old numbers don't count
        except OSError:
            return 0
        return max(0, to_int((read_kv(path) or {}).get("waiting"), 0))

    def tick(self):
        if not self.enabled:
            return
        now = self.clock()
        live = self.read_zones()
        self.check_processes(live, now)
        p = self.projection(live)
        self.scale_out(p, live, now)
        self.scale_in(p, live, now)
        if self.last_write is None or now - self.last_write >= self.cfg["write_interval"]:
            self.write_files(self.projection())
            self.last_write = now

    def check_processes(self, live, now):
        for zid, a in list(self.zones.items()):
            if a.process.poll() is not None:
                self.log.warning("safe zone %s exited with code %s", zid, a.process.returncode)
                self.forget(a)
                self.failed_until[a.port] = now + self.cfg["retry_delay"]
                continue
            if zid in live:
                a.ready = True
            elif not a.ready and now - a.started > self.cfg["boot_timeout"]:
                self.log.error("safe zone %s wrote no zone file in %ds, stopping it", zid, self.cfg["boot_timeout"])
                self.stop(a, "no zone file")
                self.failed_until[a.port] = now + self.cfg["retry_delay"]

    def scale_out(self, p, live, now):
        c = self.cfg
        if p["projected"] >= c["min_free"]:
            return
        if getattr(self.sup, "spawn_paused", {}).get("zone"):
            self.note("spawning paused by an admin")
            return
        if self.last_start is not None and now - self.last_start < c["start_interval"]:
            return
        # Draining zones come back first: the cheapest way to get capacity.
        for a in self.zones.values():
            if a.drain_until is not None and a.port in [z["port"] for z in live.values()]:
                self.log.info("safe zone %s is needed again, cancelling the stop (projected free %d)",
                              a.zone_id, p["projected"])
                a.drain_until = None
                a.empty_since = None
                return
        if len(live) + len([z for z in self.zones if z not in live]) >= c["max_zones"]:
            self.note("max_zones reached")
            return
        ok, why = self.sup.resources.check(c["slots"], self.sup.running_sizes(), 0)
        if not ok:
            self.note("waits for resources: " + why)
            self.log.info("safe zone needed (projected free %d) but %s", p["projected"], why)
            return
        port = self.free_port(live, now)
        if port is None:
            self.note("no free port")
            self.log.warning("safe zone needed (projected free %d) but no free port in %d-%d",
                             p["projected"], c["port_first"], c["port_last"])
            return
        self.start(port, p, now)

    def admin_op(self, op, zid=None):
        """Start or stop one safe zone on request of a console admin (called from the supervisor tick).
        Only zones this scaler started can be stopped; it ignores the pause switch and max_zones."""
        now = self.clock()
        live = self.read_zones()
        if op == "stop":
            a = self.zones.get(zid)
            if a is None:
                self.log.warning("admin: zone %s was not started by the autoscaler, not stopping it", zid)
                return False
            self.stop(a, "stopped by an admin from the console")
            return True
        port = self.free_port(live, now)
        if port is None:
            self.log.warning("admin: no free safe zone port in %d-%d", self.cfg["port_first"], self.cfg["port_last"])
            return False
        return self.start(port, self.projection(live), now) is not None

    def free_port(self, live, now):
        c = self.cfg
        taken = {z["port"] for z in live.values()} | {a.port for a in self.zones.values()}
        for port in range(c["port_first"], c["port_last"] + 1):
            if port in taken or now < self.failed_until.get(port, 0):
                continue
            if not self.port_free(port):
                continue
            return port
        return None

    def scale_in(self, p, live, now):
        c = self.cfg
        alive = len(live)
        for zid, a in list(self.zones.items()):
            z = live.get(zid)
            if z is None:
                continue
            if a.drain_until is not None:
                if z["players"] > 0:
                    self.log.info("safe zone %s has players again, cancelling the stop", zid)
                    a.drain_until = None
                    a.empty_since = None
                elif now >= a.drain_until:
                    self.stop(a, "not needed")
                    alive -= 1
                continue
            if z["players"] > 0:
                a.empty_since = None
                continue
            if a.empty_since is None:
                a.empty_since = now
            if now - a.empty_since < c["idle_timeout"] or p["pending"] > 0:
                continue
            if alive <= c["min_zones"]:
                continue
            if p["projected"] - z["maxclients"] < c["min_free"] + c["hysteresis"]:
                continue
            self.log.info("safe zone %s is empty and not needed (projected free %d), draining it",
                          zid, p["projected"])
            a.drain_until = now + c["drain_time"]
            p["projected"] -= z["maxclients"]
            return      # one zone per tick

    # ---------------------------------------------------------------- start / stop

    def zone_cfg_path(self, port):
        mod_dir = os.path.dirname(os.path.abspath(self.sup.cfg["data_dir"]))
        return os.path.join(mod_dir, "btd_zone_%d.cfg" % port)

    def build_command(self, port):
        c = self.cfg
        home = os.path.abspath(self.sup.cfg["server_dir"])
        zone_cfg = os.path.basename(self.zone_cfg_path(port))
        args = [a.format(port=port, zone_id=zone_id(port), map=c["map"], cfg=c["cfg"], maxclients=c["slots"],
                         home=home, zone_cfg=zone_cfg) for a in c["server_args"]]
        return [self.sup.server_exe()] + args

    def zone_number(self, port):
        return port - self.cfg["port_first"] + 1

    def write_zone_cfg(self, port):
        """Settings that must win over server_lobby.cfg: it is exec'd right after it."""
        path = self.zone_cfg_path(port)
        try:
            with open(path, "w", newline="\n") as f:
                f.write("// written by btd_supervisor.py for the auto started safe zone %s, deleted when it stops\n"
                        % zone_id(port))
                f.write('set sv_maxclients "%d"\n' % self.cfg["slots"])
                f.write('set sv_hostname "%s%d"\n' % (self.cfg["hostname_prefix"], self.zone_number(port)))
                f.write('set btd_zone_name "%s%d"\n' % (self.cfg["name_prefix"], self.zone_number(port)))
                f.write('set btd_zone_auto "1"\n')
                f.write('set btd_zone_reserve "%d"\n' % self.cfg["reserve"])
                f.write('set btd_lobby_address "%s:%d"\n' % (self.sup.cfg["public_ip"], port))
        except OSError as e:
            self.log.error("could not write %s: %s", path, e)
            return False
        return True

    def start(self, port, p, now):
        if not self.write_zone_cfg(port):
            self.failed_until[port] = now + self.cfg["retry_delay"]
            return None
        # A zone file left by an earlier run must not look like a live zone.
        self.remove_zone_files(port)
        cmd = self.build_command(port)
        self.log.info("starting safe zone z%d (projected free %d: %d free in zones, %d starting, %d returning)",
                      port, p["projected"], p["free"], p["pending"], p["returning"])
        try:
            process = self.popen(cmd, cwd=self.sup.cfg["server_dir"], stdin=subprocess.DEVNULL,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except OSError as e:
            self.log.error("could not start safe zone z%d: %s", port, e)
            self.failed_until[port] = now + self.cfg["retry_delay"]
            return None
        a = AutoZone(port, process, now)
        a.core = self.sup.pin_zone(process, a.zone_id)
        self.zones[a.zone_id] = a
        self.last_start = now
        return a

    def remove_zone_files(self, port):
        from btd_supervisor import remove_file
        zid = zone_id(port)
        remove_file(os.path.join(self.sup.zones_dir, zid + ".txt"))
        remove_file(os.path.join(self.sup.zones_dir, "members", zid + ".txt"))

    def forget(self, a):
        from btd_supervisor import remove_file
        remove_file(self.zone_cfg_path(a.port))
        self.remove_zone_files(a.port)
        self.zones.pop(a.zone_id, None)

    def stop(self, a, why):
        self.log.info("stopping safe zone %s (%s)", a.zone_id, why)
        if a.process.poll() is None:
            a.process.terminate()
            try:
                a.process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                a.process.kill()
        self.forget(a)
        # The other zones read index.txt: drop the zone from it now, not at the next supervisor tick.
        self.sup.last_zones = None

    def shutdown(self):
        for a in list(self.zones.values()):
            self.stop(a, "supervisor shutting down")

    # ---------------------------------------------------------------- output

    def note(self, text):
        self.state["note"] = text

    def write_files(self, p):
        from btd_supervisor import write_kv
        live = p["live"]
        public_ip = self.sup.cfg["public_ip"]
        entries = []
        for zid in sorted(live):
            if zid in p["draining"]:
                continue
            z = live[zid]
            entries.append((zid, "%s:%d" % (public_ip, z["port"]), max(0, z["maxclients"] - z["players"])))
        data = {"updated": str(int(time.time())), "count": str(len(entries))}
        for i, (zid, address, free) in enumerate(entries):
            data["addr%d" % i] = address
            data["free%d" % i] = str(free)
        if self.cfg["gate_port"] > 0:
            data["entry"] = "%s:%d" % (public_ip, self.cfg["gate_port"])
        write_kv(os.path.join(self.sup.zones_dir, "return.txt"), data)

        status = {
            "updated": str(int(time.time())),
            "enabled": "1",
            "zones_live": str(len(live)),
            "zones_auto": str(len(self.zones)),
            "zones_starting": str(sum(1 for z in self.zones if z not in live)),
            "free": str(p["free"]),
            "pending": str(p["pending"]),
            "returning": str(p["returning"]),
            "waiting": str(p["waiting"]),
            "projected": str(p["projected"]),
            "min_free": str(self.cfg["min_free"]),
        }
        if self.state.get("note"):
            status["note"] = self.state.pop("note")
        write_kv(os.path.join(self.sup.zones_dir, "scale.txt"), status)
