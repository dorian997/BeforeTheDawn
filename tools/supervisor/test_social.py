"""Run: python3 test_social.py"""
import os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import btd_social as S

d = tempfile.mkdtemp()
t = [0.0]; w = [1000.0]
s = S.Social(d, {"interval": 3}, public_ip="1.2.3.4", clock=lambda: t[0], wall=lambda: w[0])
base = os.path.join(d, "social")

def put(path, **kv):
    with open(path, "w") as f:
        for k, v in kv.items():
            f.write("%s=%s\n" % (k, v))
    os.utime(path, (w[0], w[0]))

put(os.path.join(base, "presence", "z28960.txt"), name="Zone A", where="Zone A", count=2,
    key0="aaa1", name0="Alice", party0="", key1="bbb2", name1="Bob", party1="aaa1")
put(os.path.join(base, "presence", "g28961.txt"), where="Match wave 7", count=1, key0="ccc3", name0="Cy", party0="")
put(os.path.join(base, "presence", "x1.txt"), count=1, key0="ddd4", name0="Bad")          # bad server id
put(os.path.join(base, "presence", "z28950.txt"), count=1, key0="../evil", name0="Evil")  # bad key
s.tick()
on = S.read_kv(os.path.join(base, "online", "aaa1.txt"))
assert on["server"] == "z28960" and on["kind"] == "zone" and on["addr"] == "1.2.3.4:28960" and on["where"] == "Zone A", on
assert S.read_kv(os.path.join(base, "online", "bbb2.txt"))["party"] == "aaa1"
c = S.read_kv(os.path.join(base, "online", "ccc3.txt"))
assert c["kind"] == "game" and c["addr"] == "1.2.3.4:28961" and c["where"] == "Match wave 7", c
assert sorted(os.listdir(os.path.join(base, "online"))) == ["aaa1.txt", "bbb2.txt", "ccc3.txt"]

# a player who moved zone -> game: the newer presence file wins, the old one is gone after it goes stale
w[0] = 1004.0; t[0] = 4.0
put(os.path.join(base, "presence", "g28961.txt"), where="Match wave 8", count=2, key0="ccc3", name0="Cy", key1="aaa1", name1="Alice")
put(os.path.join(base, "presence", "z28960.txt"), name="Zone A", count=1, key0="bbb2", name0="Bob", party0="aaa1")
s.tick()
assert S.read_kv(os.path.join(base, "online", "aaa1.txt"))["server"] == "g28961"

# a server that stopped writing (older than presence_age) drops its players at once
w[0] = 1100.0; t[0] = 100.0
put(os.path.join(base, "presence", "g28961.txt"), where="Match", count=1, key0="ccc3", name0="Cy")
s.tick()
assert sorted(os.listdir(os.path.join(base, "online"))) == ["ccc3.txt"], os.listdir(os.path.join(base, "online"))

# messages: out/<sender> -> in/<recipient>; bad type, self, expired and future are dropped
put(os.path.join(base, "out", "aaa1.txt"), count=5,
    to0="bbb2", type0="freq", id0="m1", ts0=1095, name0="Alice", arg0="",
    to1="bbb2", type1="hack", id1="m2", ts1=1095, name1="x", arg1="",
    to2="aaa1", type2="freq", id2="m3", ts2=1095, name2="x", arg2="",
    to3="bbb2", type3="pinv", id3="m4", ts3=100, name3="old", arg3="aaa1",
    to4="ccc3", type4="pinv", id4="m5", ts4=1099, name4="Alice", arg4="aaa1")
put(os.path.join(base, "out", "ccc3.txt"), count=1, to0="bbb2", type0="fok", id0="n1", ts0=1098, name0="Cy", arg0="")
w[0] = 1101.0; t[0] = 103.5
s.tick()
b = S.read_kv(os.path.join(base, "in", "bbb2.txt"))
assert b["count"] == "2" and b["from0"] == "aaa1" and b["type0"] == "freq" and b["from1"] == "ccc3" and b["type1"] == "fok", b
cc = S.read_kv(os.path.join(base, "in", "ccc3.txt"))
assert cc["count"] == "1" and cc["type0"] == "pinv" and cc["arg0"] == "aaa1", cc
assert sorted(os.listdir(os.path.join(base, "in"))) == ["bbb2.txt", "ccc3.txt"]

# messages expire (ttl 300); the inbox file goes with them
w[0] = 1500.0; t[0] = 600.0
put(os.path.join(base, "presence", "g28961.txt"), where="Match", count=1, key0="ccc3", name0="Cy")
s.tick()
assert os.listdir(os.path.join(base, "in")) == []

# unchanged online file is only refreshed after online_refresh
w[0] = 1501.0; t[0] = 603.5
put(os.path.join(base, "presence", "g28961.txt"), where="Match", count=1, key0="ccc3", name0="Cy")
s.tick()
assert S.read_kv(os.path.join(base, "online", "ccc3.txt"))["updated"] == "1500"
w[0] = 1525.0; t[0] = 610
put(os.path.join(base, "presence", "g28961.txt"), where="Match", count=1, key0="ccc3", name0="Cy")
s.tick()
assert S.read_kv(os.path.join(base, "online", "ccc3.txt"))["updated"] == "1525"

# disabled: creates nothing
off = S.Social(tempfile.mkdtemp(), {"enabled": False}); off.tick()
print("social OK")
