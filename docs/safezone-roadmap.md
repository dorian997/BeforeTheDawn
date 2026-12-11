# Safe zone roadmap

Plan only. Nothing here is built yet. Effort: S = hours, M = a day or two, L = several days.

| # | Idea | Effort | Priority | Notes |
|---|------|--------|----------|-------|
| 1 | Lobby music and ambience | S | High | `btd_general/_music.gsc` already exists; lobby only needs its own playlist dvar. |
| 2 | Second trader (grenades, perks) | S | High | Same pattern as `setup_trader` / `trader_loop` in `btd_lobby/_lobby.gsc`, plus a menu with items. |
| 3 | Leaderboard (top levels, kills) | M | Done | See [leaderboard-stats.md](leaderboard-stats.md): menu at the upgrade bench, built by the supervisor. A board model in the map could show the same file later. |
| 4 | Active matches screen | S | Medium | Data already exists in `btd_data/servers/*.txt` and the lobby list menu. |
| 5 | Daily reward on first join of the day | S | Medium | New key `last_daily` in the player file; pays currency or XP. |
| 6 | Shooting range with targets that show damage | M | Medium | Lets players try newly bought weapons. Needs target models and a reset loop. |
| 7 | Decorations (fires, lights, crates, vehicles) | S-M | Low | Spawn script_models from script, or place in Radiant. |
| 8 | Walking NPCs | M | Low | See below. |
| 9 | Real custom safe zone map (Radiant / Blender) | L | Later | Makes the rest look better; plan doc exists. |
| 10 | Server monitoring console | M | High | See below. |

## Walking NPCs
- script_model NPCs moving between points with `moveTo` cost almost nothing on the server, but without a walk animation they slide in a fixed pose. Playing animations on script_models needs the animation set up in the model's animtree, which is extra work.
- Real bots (`addtestclient`) animate properly but use player slots (the lobby has 64, 2 of them private) and PeZBOT has no waypoints on most maps. Not recommended.
- Recommendation: start with standing or turning NPCs (guards, a vendor), add walking only if we find a model with a usable animation.

## Monitoring console
Goal: one page showing every active server and what it uses.
- Source of truth: `btd_supervisor.py` already starts and stops game servers, and game servers write `btd_data/servers/<id>.txt` (state, players, updated) every 5 s.
- Add per server: process CPU and RAM (`psutil` by PID), uptime, map, wave, players, lobby it belongs to, last heartbeat age.
- Host totals: CPU, RAM, disk, network.
- Delivery: small read-only web page served by the supervisor (auto-refresh), bound to localhost or behind a password, plus a JSON endpoint.
- Alerts later: heartbeat older than 30 s, server stuck in "starting", RAM above a limit.

## Suggested order
1. Music, second trader, active matches screen (all small).
2. Monitoring console and leaderboard.
3. Daily reward, shooting range, decorations.
4. NPCs, then the real map.
