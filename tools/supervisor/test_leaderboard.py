"""Run: python3 test_leaderboard.py"""
import os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import btd_leaderboard as L

d = tempfile.mkdtemp()
pd = os.path.join(d, "players"); os.makedirs(pd)
def player(key, **kv):
    with open(os.path.join(pd, key + ".txt"), "w") as f:
        for k, v in kv.items():
            f.write("%s=%s\n" % (k, v))

player("a", name="Alice", st_kills=500, st_best_wave=12, xp=900, st_earned=5000)
player("b", name="^1Bob|x", st_kills=900, st_best_wave=7, xp=100, st_boss=3)
player("c", st_kills=9999)                       # no name yet: not listed
player("d", name="Dan", currency=50)             # nothing earned: not ranked
open(os.path.join(pd, "e.txt"), "w").write("garbage\n")

t = [0.0]
lb = L.Leaderboard(d, {"top": 2}, clock=lambda: t[0], wall=lambda: 1000)
lb.tick()
data = L.read_kv(os.path.join(d, "leaderboard.txt"))
assert data["updated"] == "1000" and data["players"] == "3", data   # a, b, d have names
assert data["kills0"] == "900|Bobx" and data["kills1"] == "500|Alice", data
assert data["wave0"] == "12|Alice" and data["wave1"] == "7|Bobx", data
assert data["xp0"] == "900|Alice" and data["boss0"] == "3|Bobx" and "boss1" not in data, data
assert data["earned0"] == "5000|Alice" and "earned1" not in data
assert not os.path.exists(os.path.join(d, "leaderboard.txt.tmp"))

# not again before the interval; changed files are read again after it
player("a", name="Alice", st_kills=2000)
lb.tick(); assert L.read_kv(os.path.join(d, "leaderboard.txt"))["kills0"] == "900|Bobx"
t[0] = 500; os.utime(os.path.join(pd, "a.txt"), (1, 1))   # make sure mtime differs
lb.tick(); assert L.read_kv(os.path.join(d, "leaderboard.txt"))["kills0"] == "2000|Alice"

# missing players folder, disabled
L.Leaderboard(tempfile.mkdtemp()).tick()
off = L.Leaderboard(d, {"enabled": False}); off.tick()
print("leaderboard OK")
