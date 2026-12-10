"""Run: python3 test_console.py  (fake supervisor + fake CoD4 UDP server, nothing real is started)"""
import base64, json, os, socket, sys, tempfile, threading, time, urllib.request, urllib.error
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import btd_supervisor as S
import btd_console as C
import logging; logging.basicConfig(level=logging.INFO)

# --- parsing a real-looking getstatus reply
reply = (b'\xff\xff\xff\xffstatusResponse\n\\sv_hostname\\^1BTD ^7Safe zone\\mapname\\mp_btd_safezone\\sv_maxclients\\24\n'
         b'10 48 "^2Dari^7jari"\n0 999 "Bot 1"\n')
r = C.parse_status_response(reply)
assert r["info"]["mapname"] == "mp_btd_safezone" and r["players"][0] == {"score": 10, "ping": 48, "name": "Darijari"}, r
assert C.parse_status_response(b"garbage") is None

# --- fake CoD4 server answering getstatus on a free UDP port
udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); udp.bind(("127.0.0.1", 0)); zport = udp.getsockname()[1]
def serve():
    while True:
        data, addr = udp.recvfrom(1024)
        if data.startswith(b"\xff\xff\xff\xffgetstatus"):
            udp.sendto(reply, addr)
threading.Thread(target=serve, daemon=True).start()
res = C.query_servers([("127.0.0.1", zport), ("127.0.0.1", 9)], timeout=0.5)
assert ("127.0.0.1", zport) in res and ("127.0.0.1", 9) not in res, res

# --- supervisor with one fake game server (the process is this test itself, so CPU/RAM are real)
class FakeProc:
    pid = os.getpid(); returncode = None
    def poll(self): return None
d = tempfile.mkdtemp()
sup = S.Supervisor({"data_dir": d, "public_ip": "1.2.3.4"}, popen=lambda cmd, **kw: FakeProc())
S.write_kv(os.path.join(d, "requests", "lobby1.txt"), {"active": "1", "map": "mp_btd_test"})
S.write_kv(os.path.join(d, "requests", "old.txt"), {"active": "0"})
sup.tick()
S.write_kv(sup.status_path("g28961"), {"state": "in_match", "players": "3", "slots": "4", "reserved": "1", "wave": "7", "zombies": "0", "updated": "5"})
sup.tick()

# refuses a public address without a password
assert C.Console(sup, {"bind": "0.0.0.0", "port": 0}).start() is False

con = C.Console(sup, {"port": 0, "zones": [{"name": "SZ", "host": "127.0.0.1", "port": zport}], "password": "tajna", "interval": 0.2})
assert con.start()
time.sleep(2.5)  # each sample waits up to 0.6 s for UDP replies
base = "http://127.0.0.1:%d" % con.httpd.server_address[1]
try:
    urllib.request.urlopen(base + "/api/status"); assert False, "no auth must fail"
except urllib.error.HTTPError as e:
    assert e.code == 401
    assert e.headers.get("WWW-Authenticate") is None, "API calls must not trigger the browser's Basic-auth popup"
for p in ("/api/admin/state", "/api/admin/logstream?name=x"):
    try:
        urllib.request.urlopen(base + p); assert False
    except urllib.error.HTTPError as e:
        assert e.code == 401 and e.headers.get("WWW-Authenticate") is None, p
try:
    urllib.request.urlopen(base + "/"); assert False
except urllib.error.HTTPError as e:
    assert e.code == 401 and "Basic" in e.headers.get("WWW-Authenticate", ""), "the page itself still asks for the password"
req = urllib.request.Request(base + "/api/status", headers={"Authorization": "Basic " + base64.b64encode(b"admin:tajna").decode()})
ro = urllib.request.urlopen(req)
snap = json.load(ro)
ck = ro.headers.get("Set-Cookie", "").split(";")[0]
assert ck.startswith("btd_console="), "Basic login hands out the console cookie"
r2 = urllib.request.urlopen(urllib.request.Request(base + "/api/status", headers={"Cookie": ck}))   # no Authorization header
assert r2.status == 200 and r2.headers.get("Set-Cookie") is None
for bad in ("btd_console=1.abc", "btd_console=" + ck[len("btd_console="):].replace(".", ".0", 1), "btd_console=1.0"):
    try:
        urllib.request.urlopen(urllib.request.Request(base + "/api/status", headers={"Cookie": bad})); assert False, bad
    except urllib.error.HTTPError as e:
        assert e.code == 401
g = snap["games"][0]
print("game", {k: g[k] for k in ("id", "state", "players", "wave", "reserved", "uptime")}, g["process"])
assert g["id"] == "g28961" and g["state"] == "in_match" and g["players"] == 3 and g["wave"] == 7
assert g["process"]["rss"] and g["process"]["rss"] > 0
z = snap["zones"][0]
print("zone", z["online"], z["map"], z["players"], z["ping_ms"])
assert z["online"] and z["map"] == "mp_btd_safezone" and z["players"] == 2 and z["max_players"] == 24
assert [l["name"] for l in snap["lobbies"]] == ["lobby1"] and snap["lobbies"][0]["server_id"] == "g28961"
assert snap["summary"] == {"players": 5, "games": 1, "matches": 1, "lobbies": 1, "zones_online": 1, "zones": 1}, snap["summary"]
h = snap["host"]; print("host", h["cpu"], h["mem_used"], h["mem_total"], h["net_in"], h["disk_free"])
assert h["mem_total"] and h["cpu"] is not None and len(snap["history"]) >= 2
page = urllib.request.urlopen(urllib.request.Request(base + "/", headers=req.headers)).read().decode()
assert "<title>BTD konzola</title>" in page
# --- player history: always on, written by the first sample, served by /api/players
ph = json.load(urllib.request.urlopen(urllib.request.Request(base + "/api/players", headers=req.headers)))
assert len(ph["days"]) == 1 and ph["days"][0]["peak"] == 5, ph
pd = json.load(urllib.request.urlopen(urllib.request.Request(base + "/api/players?day=" + ph["days"][0]["day"], headers=req.headers)))
assert pd["series"] and {x["id"] for x in pd["servers"]} == {"g28961", "SZ"} and len(pd["hours"]) == 24, pd
try:
    urllib.request.urlopen(urllib.request.Request(base + "/api/players?day=../x", headers=req.headers)); assert False
except urllib.error.HTTPError as e:
    assert e.code == 400
# --- maps tab: stock + installed maps matched against the GameBanana cache, previews served only as <digits>.jpg
mp = json.load(urllib.request.urlopen(urllib.request.Request(base + "/api/maps", headers=req.headers)))
assert any(m["map"] == "mp_crash" and m["kind"] == "stock" for m in mp["servers"]), mp["servers"][:3]
assert mp["cache"] and len(mp["catalog"]) > 100 and all("preview" in c for c in mp["catalog"])
first = next((c for c in mp["catalog"] if c["preview"].startswith("maps/preview/")), None)
if first:  # previews are only there when the cache folder has them
    img = urllib.request.urlopen(urllib.request.Request(base + "/" + first["preview"], headers=req.headers))
    assert img.headers["Content-Type"] == "image/jpeg"
for bad in ("/maps/preview/..%2Fmaps.json", "/maps/preview/x.jpg"):
    try:
        urllib.request.urlopen(urllib.request.Request(base + bad, headers=req.headers)); assert False, bad
    except urllib.error.HTTPError as e:
        assert e.code == 404
# --- per-map stats: a match is counted when in_match ends
import btd_mapstats
clk = [1000.0]
ms = btd_mapstats.MapStats(tempfile.mkdtemp(), wall=lambda: clk[0])
ms.observe("g1", "mp_crash", True, 3, 2); clk[0] += 600; ms.observe("g1", "mp_crash", True, 9, 3)
clk[0] += 60; ms.observe("g1", "mp_crash", False, 0, 0)
ms.observe("g2", "mp_bog", True, 1, 1); clk[0] += 5; ms.finish("g2")   # too short, ignored
msnap = ms.snapshot()
assert msnap["mp_crash"]["played"] == 1 and msnap["mp_crash"]["best_wave"] == 9 and msnap["mp_crash"]["total_seconds"] == 660 and "mp_bog" not in msnap, msnap
assert btd_mapstats.MapStats(ms.dir.rsplit("/maps", 1)[0]).snapshot() == msnap  # persisted
sup.mapstats.stats["mp_crash"] = {"played": 2, "last_played": 5, "total_seconds": 1200, "total_wave": 20, "best_wave": 12, "players": 4}
mp = json.load(urllib.request.urlopen(urllib.request.Request(base + "/api/maps", headers=req.headers)))
c = next(m for m in mp["servers"] if m["map"] == "mp_crash")
assert c["played"] == 2 and c["avg_wave"] == 10 and c["avg_minutes"] == 10 and mp["summary"]["total_played"] == 2 and mp["summary"]["top"][0]["map"] == "mp_crash", mp["summary"]
# --- hitch indicator
hc = C.Console(sup, {"port": 0})
assert hc.hitch("t", 2, 0)["level"] == "ok"
assert hc.hitch("t", 45, 1)["level"] == "warn"
assert hc.hitch("t", 150, 2)["level"] == "crit"
assert hc.hitch("t", 2, 100)["level"] == "ok" and hc.hitch("t", None, 101)["level"] == "crit"
assert snap["zones"][0]["hitch"]["level"] in ("ok", "warn") and snap["games"][0]["hitch"] is not None
hc.record_hitch("g:x", "g1", 250, 10.0, {"map": "mp_crash", "wave": 7, "zombies": 80})
hc.record_hitch("g:x", "g1", 300, 11.0, {})       # inside the cooldown: not logged again
hc.record_hitch("g:x", "g1", 5, 20.0, {})         # fast reply: not a hitch
hc.record_hitch("g:x", "g1", None, 30.0, {"wave": 8})
assert [(e["kind"], e["level"]) for e in hc.hitch_events] == [("slow_reply", "crit"), ("no_reply", "crit")], list(hc.hitch_events)
assert hc.hitch_events[0]["zombies"] == 80 and os.path.getsize(os.path.join(d, "hitches.jsonl")) > 0
# the console must not delete request files (the supervisor does that)
assert os.path.exists(os.path.join(d, "requests", "old.txt")) is False  # removed by sup.tick, not by the console

# --- cost per zombie: synthetic data cpu = 3 + 0.05*z + 1.5*p, rss = 200MB + 30KB*z
import random
random.seed(1)
rows = []
for i in range(200):
    z = random.randint(0, 120); p = random.randint(1, 4)
    rows.append((3 + 0.05 * z + 1.5 * p + random.gauss(0, 0.3), 200e6 + 30 * 1024 * z, z, p))
est = C.estimate_cost(rows, {"cost_min_samples": 60, "cost_cpu_target": 70, "cost_players": 4})
print("cost", {k: est[k] for k in ("cpu_base", "cpu_per_zombie", "cpu_per_player", "mem_per_zombie_kb", "max_zombies", "r2", "ready")})
assert abs(est["cpu_per_zombie"] - 0.05) < 0.005 and abs(est["cpu_per_player"] - 1.5) < 0.2 and est["ready"]
assert abs(est["mem_per_zombie_kb"] - 30) < 1 and 1150 < est["max_zombies"] < 1250
# players never change -> falls back to zombies only
est2 = C.estimate_cost([(r[0], r[1], r[2], 2) for r in rows], {})
assert est2["cpu_per_zombie"] is not None and est2["cpu_per_player"] is None
# like the screenshot: 1 player, zombies 0-12, noisy CPU -> low R², not ready, no max_zombies
noisy = [(random.uniform(2, 8), 150e6, random.randint(0, 12), 1) for _ in range(115)]
est3 = C.estimate_cost(noisy, {})
print("noisy", est3["r2"], est3["ready"], est3["note"])
assert not est3["ready"] and est3["max_zombies"] is None and est3["cpu_per_player"] is None
# zombies never change -> no estimate
assert C.estimate_cost([(5, 1, 10, 1)] * 100, {})["cpu_per_zombie"] is None
# the live console reports zombies from the heartbeat and writes cost.txt once it has an estimate
assert snap["games"][0]["zombies"] == 0 and "cost" in snap
con.cost_samples.extend(rows); con.last_cost_write = 0; con.collect()
cost_file = S.read_kv(os.path.join(d, "cost.txt"))
print("cost.txt", cost_file)
assert cost_file["ready"] == "1" and float(cost_file["cpu_per_zombie"]) > 0
print("OK")

# ---- Windows UDP owner table (safe zone pid without psutil)
import struct
rows = [(0, socket.htons(28960), 4242), (0x0100007F, socket.htons(28950), 5151), (0, socket.htons(28960), 9999)]
buf = struct.pack("<I", len(rows)) + b"".join(struct.pack("<III", *r) for r in rows)
assert C.parse_udp_table(buf) == {28960: 4242, 28950: 5151}, C.parse_udp_table(buf)
assert C.parse_udp_table(buf[:10]) == {}
assert C.parse_udp_table(b"") == {}
_old = (C.psutil, C.IS_LINUX, C.IS_WINDOWS, C.win_udp_ports)
C.psutil, C.IS_LINUX, C.IS_WINDOWS = None, False, True
C.win_udp_ports = lambda: {28960: 4242}
assert C.find_pid_by_port(28960) == 4242 and C.find_pid_by_port(28950) is None
C.psutil, C.IS_LINUX, C.IS_WINDOWS, C.win_udp_ports = _old
print("udp table OK")
