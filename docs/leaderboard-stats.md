# Player statistics and leaderboard

Everything is inside the game, no web page. Open it at the upgrade bench in the safe zone: **Stats and Top**.

## What is counted
Saved in the player's file (`btd_data/players/<guid>.txt`) with the same saves as XP and currency:

| Key | Meaning |
|---|---|
| `name` | last player name, plain characters only (used by the leaderboard) |
| `st_kills` | zombie kills |
| `st_boss` | boss kills (the player who lands the kill) |
| `st_deaths` | times killed |
| `st_best_wave` | highest wave reached in one match (also counted when leaving early) |
| `st_matches` | matches played to the end |
| `st_earned` | currency earned in total (kills, bosses, wave bonus; not the admin menu) |

Level comes from the existing `xp` key. Existing players start counting from zero, nothing is lost.

## Menu
Top 10 for: kills, best wave, level, boss kills, currency earned, plus **My stats** (level, class, kills, boss kills,
deaths, kills per death, best wave, matches, currency earned and current). Your own name is highlighted in the lists.

## How the top lists are built
GSC can't list a folder, so the supervisor builds `btd_data/leaderboard.txt` (`tools/supervisor/btd_leaderboard.py`,
every `interval` seconds, default 120) and the safe zones only read it (at most every 30 s per zone).
The supervisor is the only writer and replaces the file atomically; it never changes a player file. Safe zones and
game servers never write the leaderboard, so servers can't overwrite each other.

`supervisor.json`, all optional:
```json
"leaderboard": {"enabled": true, "interval": 120, "top": 10}
```
Without the supervisor running the menu says "No leaderboard yet", and **My stats** still works.

## Multiple servers
Like all player data, only the server the player is currently on writes their file. Stats are counted in memory and
saved with the usual saves (every 10 s when something changed, at the end of the match, when leaving).
A player's name appears on the leaderboard after their first save following this update.

## Limits
- No HUD elements and no precached strings: the text uses client dvars (`ui_btd_stn0..9`, `ui_btd_stv0..9`,
  `ui_btd_st_title`, `ui_btd_st_foot`), so no config string slots are used. One more menu is precached
  (`btd_stats`) on safe zones only.
- Counters stop at 2,000,000,000 (GSC integers are 32 bit).

## Rebuild
New menu `btd_stats.menu` (in `mod.csv`) and new script `btd_lobby/_stats.gsc`: rebuild `mod.ff` and the `.iwd`,
copy both to the safe zone(s) and game servers (the game servers run the changed `_progress`, `_game`, `_boss`,
`_zombie` scripts), restart safe zones and game servers, and restart the supervisor (new `btd_leaderboard.py`).
