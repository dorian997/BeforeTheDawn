"""Run: python3 test_modtools.py  (fake supervisor + fake CoD4 server answering rcon; nothing real is touched)"""
import json, os, socket, sys, tempfile, threading, time, urllib.request, urllib.error
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import btd_supervisor as S
import btd_console as C
import btd_modtools as M

# --- passwords
h = M.hash_password("tajna", 1000)
assert M.verify_password(h, "tajna") and not M.verify_password(h, "x") and not M.verify_password("", "")
assert M.verify_password("plain", "plain") and not M.verify_password("plain", "plainx")
assert M.clean_text('a;b"c\\d\ne') == "a b c d e" and len(M.clean_text("x" * 500, 80)) == 80

# --- status parsing
STATUS = ("map: mp_crash\nnum score ping guid                             name            lastmsg address               qport rate\n"
          "--- ----- ---- -------------------------------- --------------- ------- --------------------- ----- -----\n"
          "  0    10   45 2310346616351425525  ^2Dari^7jari            0 127.0.0.1:1234         1234 25000\n"
          "  1     0   60 99999                Bad Guy              50 10.1.2.3:5555        5555 25000\n"
          "  2     0    0 0                    Bot 1                 0 bot                      0 0\n")
pl = M.parse_rcon_status(STATUS)
assert [p["name"] for p in pl] == ["Darijari", "Bad Guy", "Bot 1"], pl
assert pl[1]["guid"] == "99999" and pl[1]["ip"] == "10.1.2.3" and pl[2]["bot"] and not pl[0]["bot"]

# --- fake CoD4 server with rcon
RCON = "geslo123"
got = []
online = {"players": STATUS}
udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); udp.bind(("127.0.0.1", 0)); port = udp.getsockname()[1]
def serve():
    while True:
        data, addr = udp.recvfrom(4096)
        if not data.startswith(b"\xff\xff\xff\xffrcon "):
            continue
        pw, _, cmd = data[9:].decode().partition(" ")
        if pw != RCON:
            udp.sendto(b"\xff\xff\xff\xffprint\nInvalid password.\n", addr); continue
        if cmd != "status": got.append(cmd)
        if cmd == "status":
            half = online["players"].split("\n")
            udp.sendto(b"\xff\xff\xff\xffprint\n" + "\n".join(half[:3]).encode() + b"\n", addr)   # two packets
            udp.sendto(b"\xff\xff\xff\xffprint\n" + "\n".join(half[3:]).encode(), addr)
        else:
            udp.sendto(b"\xff\xff\xff\xffprint\nok\n", addr)
threading.Thread(target=serve, daemon=True).start()
assert len(M.parse_rcon_status(M.rcon("127.0.0.1", port, RCON, "status"))) == 3
try:
    M.rcon("127.0.0.1", port, "wrong", "status"); assert False
except M.RconError:
    pass

# --- console with admin on
class FakeProc:
    pid = os.getpid(); returncode = None
    def poll(self): return None
d = tempfile.mkdtemp()
sup = S.Supervisor({"data_dir": d, "public_ip": "1.2.3.4"}, popen=lambda cmd, **kw: FakeProc())
sup.tick()
cfg = {"port": 0, "interval": 0.3, "zones": [{"name": "SZ", "host": "127.0.0.1", "port": port}],
       "admin": {"enabled": True, "rcon_password": RCON, "poll_interval": 0.3, "max_login_failures": 3,
                 "users": [{"user": "adm", "password": M.hash_password("a-pass", 1000), "role": "admin"},
                           {"user": "mod", "password": "m-pass", "role": "moderator"}],
                 "log_files": {"t": os.path.join(d, "t.log")}, "discord": {"webhook": "http://x/"}}}
open(os.path.join(d, "t.log"), "w").write("\n".join("line %d" % i for i in range(500)))
assert C.Console(sup, dict(cfg, bind="0.0.0.0", password="x", port=0)).start() and True   # starts, but admin stays off:
c0 = C.Console(sup, dict(cfg, bind="0.0.0.0", password="x")); c0.start(); assert c0.admin is None
con = C.Console(sup, cfg)
sent = []
assert con.start() and con.admin is not None
con.admin.discord.post = sent.append
con.admin.discord.cfg["webhook"] = "http://x/"
time.sleep(1.2)
base = "http://127.0.0.1:%d" % con.httpd.server_address[1]

def call(path, body=None, cookie=None, headers=None):
    h = {"Content-Type": "application/json", "X-BTD-Admin": "1"}
    if cookie: h["Cookie"] = cookie
    h.update(headers or {})
    req = urllib.request.Request(base + path, data=None if body is None else json.dumps(body).encode(), headers=h,
                                 method="GET" if body is None else "POST")
    try:
        r = urllib.request.urlopen(req)
        return r.status, json.load(r), r.headers
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}"), e.headers

assert call("/api/admin/state")[0] == 401                          # no session
assert call("/api/admin/login", {"user": "adm", "password": "no"})[0] == 401
assert call("/api/admin/login", {"user": "adm", "password": "a-pass"}, headers={"X-BTD-Admin": "0"})[0] == 403   # CSRF header
assert call("/api/admin/login", {"user": "adm", "password": "a-pass"}, headers={"Origin": "http://evil.example"})[0] == 403
code, who, hdr = call("/api/admin/login", {"user": "adm", "password": "a-pass"})
assert code == 200 and who["role"] == "admin" and "HttpOnly" in hdr["Set-Cookie"] and "SameSite=Strict" in hdr["Set-Cookie"]
adm = hdr["Set-Cookie"].split(";")[0]
code, who, hdr = call("/api/admin/login", {"user": "mod", "password": "m-pass"}); mod = hdr["Set-Cookie"].split(";")[0]
code, st, _ = call("/api/admin/state", cookie=adm)
srv = st["servers"][0]; assert srv["id"] == "z%d" % port and len(srv["players"]) == 2, st
dari, bad = srv["players"]
assert snap_ok if (snap_ok := "alerts" in con.get_snapshot()) else False

# moderator limits
act = lambda who, **kw: call("/api/admin/action", kw, cookie=who)
assert act(mod, action="unban", guid="1")[0] == 403
assert act(mod, action="restart_match", server=srv["id"])[0] == 403
assert act(mod, action="ban", server=srv["id"], slot=1, guid="99999", minutes=0)[0] == 403       # permanent
assert act(mod, action="ban", server=srv["id"], slot=1, guid="99999", minutes=99999)[0] == 403
assert act(mod, action="kick", server=srv["id"], slot=1, guid="wrong")[0] == 404                 # slot changed hands
got.clear()
code, r, _ = act(mod, action="kick", server=srv["id"], slot=1, guid="99999", reason='griefing; quit"')
assert code == 200 and 'clientkick 1 "griefing  quit"' in got, (code, r, got)                   # injection stripped
got.clear()
assert act(mod, action="say", server=srv["id"], message="restart za 5 min; killserver")[0] == 200
assert got == ['say "restart za 5 min  killserver"'], got
assert act(adm, action="tell", server=srv["id"], slot=0, guid=dari["guid"], message="hej")[0] == 200
assert act(adm, action="restart_match", server=srv["id"])[0] == 200 and "map_restart" in got

# ban: kicks now, is stored, and re-kicks when the player comes back
got.clear()
assert act(mod, action="ban", server=srv["id"], slot=1, guid="99999", minutes=30, reason="cheat")[0] == 200
assert any(c.startswith("clientkick 1") for c in got)
assert call("/api/admin/state", cookie=mod)[1]["bans"][0]["guid"] == "99999"
con.admin.last_kick.clear(); got.clear(); time.sleep(1.0)
assert any(c.startswith("clientkick 1") and "Ban" in c for c in got), got                          # enforcement loop
assert act(mod, action="unban", guid="99999")[0] == 403 and act(adm, action="unban", guid="99999")[0] == 200
assert call("/api/admin/state", cookie=adm)[1]["bans"] == []
# permanent ban by admin, survives a reload from disk
assert act(adm, action="ban", server=srv["id"], slot=1, guid="99999", minutes=0, reason="x")[0] == 200
assert M.BanList(os.path.join(d, "bans.json")).bans[0]["until"] == 0
act(adm, action="unban", guid="99999")

# stop a game server goes through the supervisor
sup.servers["g1"] = S.GameServer("g1", 28999, None, FakeProc()); stopped = []
sup.stop_server = lambda s, why: stopped.append(s.server_id)
assert act(adm, action="stop_server", server="g1")[0] == 200
sup.admin_stop.add("g1"); sup.tick(); assert stopped == ["g1"], stopped
del sup.servers["g1"]

# audit log: everything above is on record, with who
audit = [json.loads(l) for l in open(os.path.join(d, "audit.log"))]
assert any(a["user"] == "mod" and a["action"] == "kick" and a["ok"] for a in audit)
assert any(a["user"] == "mod" and a["action"] == "unban" and not a["ok"] for a in audit)
assert any(a["action"] == "login" and not a["ok"] for a in audit)
assert call("/api/admin/state", cookie=adm)[1]["audit"][-1]["action"]

# logs: only configured names, last lines only
assert call("/api/admin/log?name=t", cookie=adm)[1]["text"].splitlines()[-1] == "line 499"
assert call("/api/admin/log?name=../etc/passwd", cookie=adm)[0] == 404

# live log stream (SSE): backlog, then appended lines, then rotation; unknown names refused
import http.client
def sse(name, cookie, want):
    c = http.client.HTTPConnection("127.0.0.1", con.httpd.server_address[1], timeout=5)
    c.request("GET", "/api/admin/logstream?name=" + name, headers={"Cookie": cookie})
    r = c.getresponse()
    if r.status != 200: return r.status, []
    out = []
    while len(out) < want:
        line = r.fp.readline().decode()
        if line.startswith("data: "): out.append(json.loads(line[6:]))
    c.close(); return 200, out
assert sse("nope", adm, 1)[0] == 404 and sse("..%2Fetc%2Fpasswd", adm, 1)[0] == 404
assert sse("t", "", 1)[0] == 401
code, lines = sse("t", adm, 200); assert code == 200 and lines[-1] == "line 499", lines[-1:]
def append():
    time.sleep(0.8); open(os.path.join(d, "t.log"), "a").write("fresh one\nfresh two\n")
threading.Thread(target=append, daemon=True).start()
code, lines = sse("t", adm, 202); assert lines[-2:] == ["fresh one", "fresh two"], lines[-2:]
import logging; logging.getLogger("x").error("boom")
assert sse("supervisor", mod, 1)[1][-1].endswith("boom")
assert call("/api/admin/state", cookie=adm)[1]["log_files"][0] == "supervisor"

# pause / resume spawning: admin only, remembered on disk, new servers wait, running ones stay
assert act(mod, action="spawn_pause", kind="game")[0] == 403
assert act(adm, action="spawn_pause", kind="bogus")[0] == 400
assert act(adm, action="spawn_pause", kind="all")[0] == 200
assert sup.spawn_paused == {"game": True, "zone": True} and call("/api/admin/state", cookie=adm)[1]["spawn_paused"]["game"]
assert json.load(open(os.path.join(d, "spawn_pause.json"))) == {"game": True, "zone": True}
assert S.Supervisor({"data_dir": d}, popen=lambda cmd, **kw: FakeProc()).spawn_paused == {"game": True, "zone": True}
os.makedirs(os.path.join(d, "requests"), exist_ok=True)
S.write_kv(sup.request_path("r1"), {"map": "mp_crash", "slots": "4"})
sup.tick(); assign = S.read_kv(sup.assign_path("r1")); assert assign["state"] == "waiting" and "paused" in assign["reason"], assign
assert not sup.servers
assert act(adm, action="spawn_resume", kind="all")[0] == 200 and not any(sup.spawn_paused.values())
S.remove_file(sup.request_path("r1")); sup.tick()

# phase 2: cvars (allowed_settings only), boss, raw rcon allowlist, safe zone start/stop
sup.servers["g2"] = S.GameServer("g2", port, None, FakeProc())          # reachable through the fake rcon server
got.clear()
assert act(mod, action="set_cvar", server="g2", name="btd_zomspeed", value=3)[0] == 403
assert act(adm, action="set_cvar", server="g2", name="rcon_password", value=3)[0] == 400        # not allowed
assert act(adm, action="set_cvar", server="g2", name="btd_zomspeed", value=99)[0] == 400        # out of range
assert act(adm, action="set_cvar", server="g2", name="btd_zomspeed", value="3; quit")[0] == 400
code, r, _ = act(adm, action="set_cvar", server="all", name="btd_zomspeed", value=3)
assert code == 200 and "set btd_zomspeed 3" in got, (code, r, got)
got.clear()
assert act(adm, action="spawn_boss", server="g2", boss="reaper")[0] == 200 and got == ["set btd_spawnboss reaper"], got
assert act(adm, action="spawn_boss", server="g2", boss="x; quit")[0] == 400
got.clear()
assert act(adm, action="rcon", server="g2", command="map_restart")[0] == 200 and got == ["map_restart"]
assert act(adm, action="rcon", server="g2", command="quit")[0] == 400
assert act(adm, action="rcon", server="g2", command="rcon_password x")[0] == 400
assert act(adm, action="rcon", server="g2", command="map mp_crash; quit")[0] == 400
assert act(adm, action="rcon", server="g2", command="say hej; quit")[0] == 200 and got[-1] == "say hej  quit", got
assert act(adm, action="zone_start")[0] == 400                      # autoscale is off in this test
del sup.servers["g2"]

# lockout after repeated failures
for _ in range(3): call("/api/admin/login", {"user": "mod", "password": "bad"})
assert call("/api/admin/login", {"user": "mod", "password": "m-pass"})[0] == 429
call("/api/admin/logout", {}, cookie=adm); assert call("/api/admin/state", cookie=adm)[0] == 401

# --- alerts and Discord
dis = M.Discord({"webhook": "http://x/", "alerts": True, "actions": True, "mention": ""}); posted = []
dis.post = posted.append
al = M.Alerts({"cpu": 90, "mem": 90, "disk_free_gb": 5, "hold": 10, "cooldown": 300}, dis)
snap = {"host": {"cpu": 95, "mem_total": 100, "mem_used": 10, "disk_free": 1 << 40}, "zones": [{"online": False, "name": "SZ", "address": "a:1"}],
        "games": [{"id": "g1", "state": "in_match", "heartbeat_ago": 5}], "log": [], "summary": {"players": 3, "matches": 1, "games": 1, "zones_online": 0, "zones": 1}}
assert al.update(snap, 100) == []                          # must hold for 10 s first
assert {a["key"] for a in al.update(snap, 111)} == {"cpu", "zone:a:1"}
assert al.update(snap, 120) and len(al.history) == 2       # not raised twice
snap["host"]["cpu"] = 10; snap["zones"][0]["online"] = True
assert al.update(snap, 130) == [] and [e["kind"] for e in al.history] == ["raised", "raised", "resolved", "resolved"]
snap["log"] = ["2026-01-01 00:00:00 ERROR boom"]; al.update(snap, 1000); al.update(snap, 1001)
assert [e["kind"] for e in al.history].count("log") == 1
assert al.summary(snap, 1, now=time.time() + 120)
for _ in range(100):
    if len(posted) >= 6: break
    time.sleep(0.1)
assert len(posted) == 6 and "BTD" in posted[0] and "igrači: 3" in posted[-1], posted
print("OK")

# --- anti cheat: log -> suspects, alert once, clear, console state
import btd_anticheat as AC
acp = os.path.join(d, "anticheat.log")
now = int(time.time())
ln = lambda t, g, kind, pts, name="Cheater", det="x": "%d|%s|g1|%s|%d|%d|%s|%s\n" % (t, g, kind, pts, pts, name, det)
assert AC.parse_line("garbage") is None and AC.parse_line("1|g|s|nokind|1|1|n|d") is None and AC.parse_line("a|g|s|snap|1|1|n|d") is None
assert AC.parse_line(ln(now, "77", "snap", 2))["points"] == 2
with open(acp, "w") as f:
    f.write("broken line\n")
    f.write(ln(now - 100000, "77", "head", 3))            # older than 24 h: ignored
    f.write(ln(now - 50, "77", "snap", 2, det="turn 120 deg | then head hit"))
    f.write(ln(now - 40, "77", "head", 3))
    f.write(ln(now - 30, "88", "wall", 1, "Other"))
ac_sent = []
class FakeDiscord:
    enabled = True
    def send(self, text, kind="alerts"): ac_sent.append(text); return True
ac = AC.AntiCheat(acp, {"alert_points": 5}, FakeDiscord())
ac.update()
sus = ac.suspects()
assert [s["guid"] for s in sus] == ["77", "88"] and sus[0]["points"] == 5 and sus[0]["kinds"] == {"snap": 2, "head": 3}, sus
assert len(ac_sent) == 1 and "77" in ac_sent[0]
with open(acp, "a") as f:
    f.write(ln(now - 5, "77", "rate", 3)); f.write("12345|99|g1|sn")      # second line is half written
ac.update(); ac.update()
assert ac.suspects()[0]["points"] == 8 and len(ac_sent) == 1 and len(ac.suspects()) == 2    # no second alert, half line waits
ac.clear("77"); assert [s["guid"] for s in ac.suspects()] == ["88"]
with open(acp, "w") as f: f.write(ln(now, "55", "cur", 5))   # rotated / truncated file is read again from the start
ac.update(); assert [s["guid"] for s in ac.suspects()] == ["55"]

# through the console: the admin sees the list, a moderator can clear a player, the audit log records it
open(os.path.join(d, "anticheat.log"), "w").write(ln(int(time.time()), "99999", "snap", 4, "Bad Guy"))
time.sleep(1.0)
code, st, _ = call("/api/admin/state", cookie=mod)
assert code == 200 and st["suspects"] and st["suspects"][0]["guid"] == "99999" and st["suspects"][0]["points"] == 4, st.get("suspects")
assert act(mod, action="ac_clear", guid="99999")[0] == 200
assert call("/api/admin/state", cookie=mod)[1]["suspects"] == []

# --- profanity filter
ex, pre = AC.load_words("# komentar\njeb*\nkurac\nfuck\n")
bad = lambda t: AC.find_bad_word(t, ex, pre)
assert bad("jebem ti") == "jebem" and bad("Ti si KURAC") == "kurac" and bad("k u r a c") == "kurac"
assert bad("f^1u^7ck") == "fuck" and bad("fu(k") is None and bad("f0ck") is None and bad("fuck!") == "fuck"
assert bad("pozdrav svima, dobar meč") is None and bad("kuracek") is None and bad("class of 2020") is None
assert bad("JEBO") == "jebo" and bad("jeb") == "jeb"
cdir = tempfile.mkdtemp(); glog = os.path.join(cdir, "games_mp.log"); open(glog, "w").write("  1:00 say;77;3;Old;kurac iz proslosti\n")
alog = os.path.join(cdir, "anticheat.log")
cw = AC.ChatWatch(lambda: [glog], cdir, alog, {"points": 2})
assert cw.poll() == [] and os.path.exists(os.path.join(cdir, "profanity.txt"))      # history skipped, word list created
with open(glog, "a") as f:
    f.write("  2:00 say;77;3;^1Bad^7Guy;Ti si KURAC\n  2:01 sayteam;88;4;Fine;dobar meč\n  2:02 say;0;5;Bot;kurac\n  2:03 say;99;6;Half;jeb")
hits = cw.poll()
assert [(h["guid"], h["slot"], h["name"], h["word"]) for h in hits] == [("77", 3, "BadGuy", "kurac")], hits
ev = [AC.parse_line(l) for l in open(alog)]
assert len(ev) == 1 and ev[0]["kind"] == "chat" and ev[0]["points"] == 2 and "kurac" in ev[0]["detail"], ev
assert cw.poll() == []                                                                 # nothing twice, half line waits
with open(os.path.join(cdir, "profanity.txt"), "a") as f: f.write("\nzlocesto\n")
os.utime(os.path.join(cdir, "profanity.txt"), (time.time() + 5, time.time() + 5))
with open(glog, "a") as f: f.write("\n  2:04 say;99;6;Half;zlocesto\n")
assert [h["word"] for h in cw.poll()] == ["jeb", "zlocesto"]                                  # word list reloaded when edited

# --- strikes and mutes: 3 hits = 24 h, then 48 h, 96 h; kept on disk
mp = os.path.join(cdir, "chatmutes.json")
cm = AC.ChatMutes(mp, dict(AC.CHAT_DEFAULTS))
T = 1000000
assert cm.strike("77", "A", T) == ("warn", 1, 2) and cm.strike("77", "A", T + 1) == ("warn", 2, 1)
assert cm.strike("77", "A", T + 2) == ("mute", 24.0, T + 2 + 86400) and cm.active("77", T + 3) and not cm.active("77", T + 2 + 86400)
for i in range(2): cm.strike("77", "A", T + 90000 + i)
assert cm.strike("77", "A", T + 90005) == ("mute", 48.0, T + 90005 + 172800)
for i in range(2): cm.strike("77", "A", T + 300000 + i)
assert cm.strike("77", "A", T + 300005)[:2] == ("mute", 96.0)
assert AC.ChatMutes(mp, dict(AC.CHAT_DEFAULTS)).active("77", T + 300006)                 # survives a restart
assert cm.unmute("77") and not cm.active("77", T + 300006) and not cm.unmute("77")

# --- automatic ban: needs a confidence of 90 % from at least two different signals
cf = AC.confidence
assert cf({"snap": 4}) == (15, 0) and cf({"chat": 99, "flood": 99}) == (0, 0)
assert cf({"head": 300}) == (80, 1)                                  # one kind alone is capped below 90
assert cf({"snap": 25, "head": 9})[0] >= 90 and cf({"snap": 25, "head": 9})[1] == 2
assert cf({"snap": 25, "wall": 3})[0] < 90
con.admin.cfg["anticheat"]["autoban"]["discord_invite"] = "discord.gg/test"
time.sleep(1.1); tt = int(time.time())
with open(os.path.join(d, "anticheat.log"), "a") as f:
    f.write("%d|99999|g1|head|30|30|BadGuy|one signal only\n" % tt)
time.sleep(1.2)
_r = call("/api/admin/state", cookie=mod); assert _r[1].get("bans") == [], _r
got.clear()
with open(os.path.join(d, "anticheat.log"), "a") as f:
    f.write("%d|99999|g1|snap|40|70|BadGuy|turn 120 deg\n" % tt)
time.sleep(1.5)
bans = call("/api/admin/state", cookie=mod)[1]["bans"]
assert len(bans) == 1 and bans[0]["guid"] == "99999" and bans[0]["by"] == "anticheat" and "discord.gg/test" in bans[0]["reason"], bans
assert bans[0]["until"] == 0 and any(c.startswith("clientkick 1") and "Discord" in c for c in got), got
assert any(a["action"] == "autoban" for a in [json.loads(l) for l in open(os.path.join(d, "audit.log"))])
assert call("/api/admin/state", cookie=mod)[1]["suspects"] == []   # points cleared with the ban
assert con.admin.bans.remove("99999")

# --- through the console: 3 profanity hits mute the player with the rcon command, the audit log records it
con.admin.cfg["anticheat"]["chat"]["files"] = [os.path.join(d, "g.log")]
open(os.path.join(d, "g.log"), "w").write("")
con.admin.chatwatch.poll()                                    # remember the end of the file
time.sleep(0.8); got.clear()
with open(os.path.join(d, "g.log"), "a") as f:
    for i in range(3): f.write("  3:0%d say;99999;1;Bad^7Guy;ti si kurac\n" % i)
time.sleep(1.5)
assert any(c.startswith('tell 1 "Ne psuj') for c in got), got
assert "mute 1" in got and any("Isključen" in c for c in got), got
assert con.admin.mutes.active("99999")
assert [m["guid"] for m in call("/api/admin/state", cookie=mod)[1]["chat_mutes"]] == ["99999"]
assert act(mod, action="chat_unmute", guid="99999")[0] == 200 and not con.admin.mutes.active("99999")
got.clear(); time.sleep(1.0); assert "unmute 1" in got, got
print("anticheat tests ok")
