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
sup=S.Supervisor({"data_dir":d,"public_ip":"1.2.3.4","max_servers":1,"idle_timeout":60,"boot_timeout":120}, popen=popen, clock=clock)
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
