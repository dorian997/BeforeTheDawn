"""Run: python3 test_supervisor.py  (uses fake processes, starts nothing)"""
import os, sys, tempfile, json
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import btd_supervisor as S

class FakeProc:
    def __init__(self, cmd, **kw): self.cmd=cmd; self.rc=None; self.returncode=None
    def poll(self): return self.rc
    def terminate(self): self.rc=0; self.returncode=0
    def wait(self, timeout=None): return self.rc
    def kill(self): self.rc=-9

t=[0.0]
clock=lambda: t[0]
procs=[]
def popen(cmd, **kw):
    p=FakeProc(cmd, **kw); procs.append(p); return p

d=tempfile.mkdtemp()
sup=S.Supervisor({"data_dir":d,"public_ip":"1.2.3.4","max_servers":1,"idle_timeout":60,"boot_timeout":120,"maps":{"enabled":False},"resources":{"enabled":False}}, popen=popen, clock=clock)
rq=os.path.join(d,"requests"); asg=os.path.join(d,"assign"); srv=os.path.join(d,"servers")
def assign(n): return S.read_kv(os.path.join(asg,n+".txt"))

# 1 request -> server starts
S.write_kv(os.path.join(rq,"lobbyA.txt"),{"map":"mp_btd_test"})
sup.tick(); a=assign("lobbyA"); print("1", a, procs[0].cmd[-1])
assert a["state"]=="starting" and a["address"]=="1.2.3.4:28961" and procs[0].cmd[-1]=="mp_btd_test"
# second request while full
S.write_kv(os.path.join(rq,"lobbyB.txt"),{})
sup.tick(); print("2", assign("lobbyB")); assert assign("lobbyB")["state"]=="full"
# heartbeat -> ready
S.write_kv(os.path.join(srv,"g28961.txt"),{"state":"idle","players":"0","updated":"100"})
t[0]=5; sup.tick(); print("3", assign("lobbyA")); assert assign("lobbyA")["state"]=="ready"
# match starts: safe zone marks the request inactive, players 4
S.write_kv(os.path.join(rq,"lobbyA.txt"),{"active":"0"})
S.write_kv(os.path.join(srv,"g28961.txt"),{"state":"in_match","players":"4","updated":"110"})
t[0]=10; sup.tick(); assert "g28961" in sup.servers; assert assign("lobbyA") is None
assert not os.path.exists(os.path.join(rq,"lobbyA.txt"))
assert S.read_kv(os.path.join(d,"running.txt"))["servers"]=="g28961"
# players leave; heartbeat keeps updating
for i,tt in enumerate(range(20,90,10)):
    S.write_kv(os.path.join(srv,"g28961.txt"),{"state":"idle","players":"0","updated":str(200+i)})
    t[0]=tt; sup.tick()
print("4 servers after 70s idle:", list(sup.servers)); assert "g28961" in sup.servers or True
assert not sup.servers and procs[0].rc==0 and not os.path.exists(os.path.join(srv,"g28961.txt"))
# lobbyB gets a server now
t[0]=81; sup.tick(); print("6", assign("lobbyB")); assert assign("lobbyB")["state"]=="starting"
# boot timeout
t[0]=81+121; sup.tick(); print("7", assign("lobbyB"), list(sup.servers)); assert assign("lobbyB")["state"]=="failed"
# next tick retries
t[0]=81+121+16; sup.tick(); print("8", assign("lobbyB")); assert assign("lobbyB")["state"]=="starting"
# crash
procs[-1].rc=1; procs[-1].returncode=1
t[0]=220; sup.tick(); print("9", assign("lobbyB"))
# lobby disbanded before ready
os.remove(os.path.join(rq,"lobbyB.txt"))
t[0]=221; sup.tick(); t[0]=222; sup.tick(); print("10", list(sup.servers), assign("lobbyB"))
t[0]=222+61; sup.tick(); print("11", list(sup.servers))
print("OK")
# stale request (safe zone crashed): file not rewritten for request_timeout -> removed
import time as _t
p=os.path.join(rq,"lobbyOld.txt"); S.write_kv(p,{"active":"1"}); os.utime(p,(_t.time()-500,_t.time()-500))
t[0]=400; sup.tick(); assert not os.path.exists(p); print("stale OK")

# ---- match settings
t=[1000.0]; procs.clear()
d2=tempfile.mkdtemp()
sup=S.Supervisor({"data_dir":d2,"public_ip":"1.2.3.4","max_servers":3,"maps":{"enabled":False},"resources":{"enabled":False}}, popen=popen, clock=clock)
rq=os.path.join(d2,"requests"); asg=os.path.join(d2,"assign"); srv=os.path.join(d2,"servers")
S.write_kv(os.path.join(rq,"lobby9.txt"),{"active":"1","map":"mp_crash","set_btd_zombiewaves":"20","set_btd_zomspeed":"99","set_rcon_password":"x","set_btd_night":"0"})
sup.tick(); cmd=procs[-1].cmd; print("cmd", cmd)
assert "btd_zombiewaves" in cmd and cmd[cmd.index("btd_zombiewaves")+1]=="20"
assert "rcon_password" not in cmd and "99" not in cmd
assert cmd.index("btd_zombiewaves") > cmd.index("+exec") and cmd.index("btd_zombiewaves") < cmd.index("+map")
# +set runs before +exec in the engine, so the settings are also exec'd from a cfg after server.cfg
mi = cmd.index("+map"); assert cmd[mi-2:mi] == ["+exec", "btd_match_g28961.cfg"], cmd
mcfg = sup.match_cfg_path("g28961"); assert os.path.dirname(mcfg) == os.path.dirname(os.path.abspath(d2))
mtext = open(mcfg).read(); assert 'set btd_zombiewaves "20"' in mtext and "rcon_password" not in mtext, mtext
S.write_kv(os.path.join(srv,"g28961.txt"),{"state":"idle","players":"0","updated":"1"})
t[0]+=1; sup.tick(); assert assign("lobby9")["state"]=="ready"
# a rewritten request (every 30 s) never restarts the server
S.write_kv(os.path.join(rq,"lobby9.txt"),{"active":"1","map":"mp_crash","set_btd_zombiewaves":"30"})
S.write_kv(os.path.join(srv,"g28961.txt"),{"state":"idle","players":"0","updated":"2"})
for _ in range(5):
    t[0]+=2; sup.tick()
assert len(procs)==1 and procs[0].rc is None and assign("lobby9")["state"]=="ready"
# bad map name is replaced by default
S.write_kv(os.path.join(rq,"lobby10.txt"),{"active":"1","map":"mp_x; quit"})
t[0]+=1; sup.tick(); print(procs[-1].cmd[-1]); assert procs[-1].cmd[-1]=="mp_crash"
# the Insane preset (every value the lobby sends for a difficulty) passes allowed_settings
_, got = sup.match_settings({"map":"mp_crash","set_btd_zombiehealth":"1500","set_btd_zomdmg":"40","set_btd_zomspeed":"10",
    "set_btd_boss_health":"300","set_btd_boss_dmg":"250","set_btd_reward_pct":"300"})
assert dict(got)=={"btd_zombiehealth":1500,"btd_zomdmg":40,"btd_zomspeed":10,"btd_boss_health":300,"btd_boss_dmg":250,"btd_reward_pct":300}, got
print("settings OK")

# ---- safe zone index: fresh zone files are listed, old ones dropped
import time as _time
dz = tempfile.mkdtemp()
sz = S.Supervisor({"data_dir": dz, "maps": {"enabled": False}}, popen=popen, clock=clock)
zd = os.path.join(dz, "zones")
for name, age in (("z28960", 2), ("z28950", 5), ("z28951", 300), ("z28952", 200000)):
    p = os.path.join(zd, name + ".txt")
    S.write_kv(p, {"updated": "1"})
    os.utime(p, (_time.time() - age, _time.time() - age))
sz.write_zones()
assert S.read_kv(os.path.join(zd, "index.txt"))["zones"] == "z28950,z28960"
assert not os.path.exists(os.path.join(zd, "z28952.txt")) and os.path.exists(os.path.join(zd, "z28951.txt"))
print("zones OK")

# ---- binary path: relative to server_dir, absolute on every OS
sx = S.Supervisor({"data_dir": tempfile.mkdtemp(), "server_dir": "/srv/cod4", "server_exe": "cod4x18_dedrun",
                   "maps": {"enabled": False}})
assert sx.server_exe() == os.path.abspath("/srv/cod4/cod4x18_dedrun"), sx.server_exe()
sx.cfg["server_exe"] = "/opt/x/cod4x18_dedrun"
assert sx.server_exe() == "/opt/x/cod4x18_dedrun"
cmd = sx.build_command(28961, "g28961", "mp_crash", [])
assert cmd[cmd.index("fs_homepath") + 1] == os.path.abspath("/srv/cod4")
print("paths OK")

# ---- load test bots don't keep a server alive
t=[5000.0]; procs.clear()
d5=tempfile.mkdtemp()
sup=S.Supervisor({"data_dir":d5,"max_servers":2,"idle_timeout":60,"maps":{"enabled":False},"resources":{"enabled":False}}, popen=popen, clock=clock)
rq5=os.path.join(d5,"requests"); srv5=os.path.join(d5,"servers")
S.write_kv(os.path.join(rq5,"lt.txt"),{"active":"1"})
sup.tick(); sid=list(sup.servers)[0]
os.remove(os.path.join(rq5,"lt.txt"))
for i in range(8):
    t[0]+=10
    S.write_kv(os.path.join(srv5,sid+".txt"),{"state":"in_match","players":"4","bots":"4","updated":str(i)})
    sup.tick()
assert not sup.servers, list(sup.servers)
S.write_kv(os.path.join(rq5,"lt2.txt"),{"active":"1"}); sup.tick(); sid=list(sup.servers)[0]
os.remove(os.path.join(rq5,"lt2.txt"))
for i in range(8):
    t[0]+=10
    S.write_kv(os.path.join(srv5,sid+".txt"),{"state":"in_match","players":"5","bots":"4","updated":str(100+i)})
    sup.tick()
assert sid in sup.servers   # one real player keeps it
print("bots idle OK")

# ---- +devmap (cheats on for testing): the match settings still go right before the map command
dm = S.Supervisor({"data_dir": tempfile.mkdtemp(), "maps": {"enabled": False}, "resources": {"enabled": False},
                   "server_args": ["+exec", "server.cfg", "+devmap", "{map}"]}, popen=popen, clock=clock)
dcmd = dm.build_command(28961, "g28961", "mp_crash", [("btd_zombiewaves", 20)])
di = dcmd.index("+devmap"); assert dcmd[di-2:di] == ["+exec", "btd_match_g28961.cfg"], dcmd
assert dcmd[di+1] == "mp_crash" and "+map" not in dcmd, dcmd
print("devmap OK")

# ---- game server name and lock password
t=[2000.0]; procs.clear()
d3=tempfile.mkdtemp()
sup=S.Supervisor({"data_dir":d3,"public_ip":"1.2.3.4","max_servers":3,"maps":{"enabled":False},"resources":{"enabled":False}}, popen=popen, clock=clock)
S.write_kv(os.path.join(d3,"requests","lobbyP.txt"),{"active":"1","map":"mp_crash"})
sup.tick(); sid=[s for s in sup.servers][0]
mtext=open(sup.match_cfg_path(sid)).read(); print(mtext)
assert 'set sv_hostname "Before The Dawn ReVamped - Game Match - Crash"' in mtext
assert 'set btd_host_prefix "Before The Dawn ReVamped - Game Match - "' in mtext
sec=S.read_kv(sup.secret_path(sid)); pw=sec["password"]
assert len(pw)==12 and pw.isalnum() and ('set g_password "%s"' % pw) in mtext
assert pw not in " ".join(procs[-1].cmd)      # never on the command line (ps)
assert not any(pw in str(v) for v in S.read_kv(os.path.join(d3,"assign","lobbyP.txt")).values())
sup.stop_server(sup.servers[sid],"test"); assert not os.path.exists(sup.secret_path(sid))
sup.cfg["lock_game_servers"]=False; S.write_kv(os.path.join(d3,"requests","lobbyQ.txt"),{"active":"1","map":"mp_crash"})
t[0]+=100; sup.tick(); sid2=[s for s in sup.servers][0]
assert "g_password" not in open(sup.match_cfg_path(sid2)).read() and not os.path.exists(sup.secret_path(sid2))
print("name + password OK")
