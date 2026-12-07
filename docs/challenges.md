# Daily and weekly challenges, daily login reward

Open it at the upgrade bench in the safe zone: **Challenges**. One menu (`btd_challenges`), two buttons:
**Claim rewards** (every finished challenge at once) and **Daily login**.

## How it works
- Every UTC day there are `btd_ch_daily_count` (default 3) daily challenges, every week (Monday 00:00 UTC to the next
  Monday) `btd_ch_weekly_count` (default 3) bigger ones. Up to 4 of each.
- Which ones are active is calculated from the day / week number only (each slot has its own pool in
  `btd_lobby/_challenges.gsc`), so every server shows the same ones, with no shared file and no random.
- Progress is counted on the game servers while you play (in a match, same rule as the statistics) and saved in your
  player file. Claiming happens in the safe zone. Unclaimed rewards are lost at the reset.
- Reward: currency and XP per challenge (the XP gets your prestige bonus). Harder ones pay a bit more.

| Kind | Examples |
|---|---|
| Kills | kill N zombies, N with pistols / SMGs / shotguns / assault rifles / LMGs / snipers, N as a class, N headshots |
| Waves | survive N waves (waves you were alive at the end of), reach wave N in one match |
| Bosses | kill N bosses (the player who lands the kill) |
| Economy | earn N currency, finish N matches |

Class challenges only count while that class is picked (changing class is free by default).
Weapon kinds count with the weapon in hand at the kill, by its category in `_weapon_table.gsc`.

## Daily login reward
Claim once per UTC day. Claim on consecutive days to build a chain: day 1 to 7 pay x1, x1.5, x2, x2.5, x3, x4 and x10 of
`btd_dl_currency` (200) and `btd_dl_xp` (100). Skip a UTC day and the chain starts again at day 1; after day 7 it restarts at day 1.

## Dvars (`btd_lobby.cfg`)
`btd_ch`, `btd_ch_daily_count`, `btd_ch_weekly_count`, `btd_ch_daily_currency` (500), `btd_ch_daily_xp` (200),
`btd_ch_weekly_currency` (3000), `btd_ch_weekly_xp` (1200), `btd_ch_target_pct` (100, scales every target),
`btd_dl`, `btd_dl_currency`, `btd_dl_xp`.

## Player file keys
`ch_d0..ch_d3`, `ch_w0..ch_w3` (`id|progress|claimed|period number`), `dl_day`, `dl_streak`.
A slot with another id or period number counts as 0, so the reset needs no extra write.

## Limits
- One more menu is precached (`btd_challenges`) on safe zones only (26 of 32 before, 27 now). No HUD elements, no precached
  strings: the text uses client dvars `ui_btd_chn0..10`, `ui_btd_chv0..10`, `ui_btd_ch_foot`.
- Only the server the player is on writes their file, like all player data, so servers never overwrite each other.
- A server with an unset clock (before 2001) shows a message and hands out nothing.

## Rebuild
New menu `btd_challenges.menu` (in `mod.csv`, changed `btd_upgrade.menu`) and new script `btd_lobby/_challenges.gsc`
(changed `_common`, `_lobby`, `_game`, `_progress`, `_stats`, `k3/_zombie`): rebuild `mod.ff` and the `.iwd`, copy both to the
safe zone(s) and game servers, restart safe zones and game servers. The supervisor does not need to change.
