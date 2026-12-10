"""Run: python3 test_playerlog.py  (writes only to a temp dir)"""
import os, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import btd_playerlog as P

d = tempfile.mkdtemp()
T0 = time.mktime((2026, 12, 1, 10, 0, 0, 0, 0, -1))
clock = [T0]
pl = P.PlayerLog(d, {"interval": 60, "keep_days": 3}, wall=lambda: clock[0])

# 2 s samples: only one line per minute, with the peak of that minute
for i in range(31):
    pl.observe(T0 + i * 2, 3 if i == 10 else 1, {"g1": 1, "Safe zone": 0})
pl.observe(T0 + 62, 2, {"g1": 1})   # inside the interval: no line
assert P.clean_id("z=1\tx") == "z_1_x"
lines = open(os.path.join(d, "players", "2026-12-01.tsv")).read().splitlines()
assert len(lines) == 2, lines
assert lines[0].split("\t")[:3] == [str(int(T0)), "1", "1"] and lines[0].endswith("g1=1"), lines[0]   # first sample of the interval
assert lines[1].split("\t")[1:3] == ["1", "3"], lines[1]            # peak 3 seen in between
assert "Safe zone" not in lines[0]                                  # zero servers are left out

assert P.parse_line("garbage") is None and P.parse_line("1\t2\tx") is None
assert P.parse_line("5\t2\t4\ta b=3\n") == (5, 2, 4, {"a b": 3})

# a cut last line is ignored; day() summary and hours
with open(os.path.join(d, "players", "2026-12-01.tsv"), "a") as f:
    f.write("17")
day = pl.day("2026-12-01")
assert len(day["series"]) == 2 and day["summary"]["peak"] == 3 and day["hours"][10]["peak"] == 3, day
assert day["hours"][11]["avg"] is None and day["servers"][0]["id"] == "g1"
assert pl.day("../etc/passwd") is None

# range overview + retention: days older than keep_days vanish when a new day starts
for k in range(1, 6):
    clock[0] = T0 + k * 86400
    pl.observe(clock[0], k, {"g1": k})
assert [x["day"] for x in pl.days(30)["days"]] == ["2026-12-03", "2026-12-04", "2026-12-05", "2026-12-06"], pl.available()
dd = pl.days(2)["days"]
assert [x["peak"] for x in dd] == [4, 5] or [x["peak"] for x in dd] == [5, 6], dd

off = P.PlayerLog(tempfile.mkdtemp(), {"enabled": False}); off.observe(T0, 5, {"a": 5})
assert not os.path.exists(off.dir)
print("test_playerlog OK")
