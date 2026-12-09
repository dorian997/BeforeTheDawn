# Universal abilities

Open to every class. Bought once at the upgrade bench (**Training and Skills**, page 2) with the persistent
currency (Engineer's Thrifty applies), saved in the player file as `upg_ua_<id>`. Code: `sourcecode/btd_lobby/_universal.gsc`.

| Ability | Key | Price | Level | Cooldown | Effect |
|---|---|---|---|---|---|
| Dash | H | 5,000 | 10 | 8 s | ~5 m burst in the movement direction (view direction if standing), no zombie contact damage for 0.85 s |
| Fortify | L | 7,000 | 20 | 45 s | 6 s: 50% damage taken, 65% move speed |
| Adrenaline | J | 9,000 | 30 | 60 s | 5 s: +30% speed and faster reloads, then 3 s at 80% speed |
| Shock Pulse | K | 12,000 | 40 | 40 s | pushes back and stuns common zombies (not bosses) within 8.75 m for 1.5 s, max 24 |
| Second Wind | auto | 16,000 | 50 | once per wave | a hit that would leave you at 30% health or less: +35% max health and a 40 point shield for 8 s |

Keys are bound by the `btd_ability` menu on the first spawn of a connection (same place as 5 to 9 and 0).
Icons sit in the bottom-right row of the class ability icons, to the left of them, only for owned abilities
(`btd_ab_ua_<id>`, built by `tools/ability_icons/build_universal_icons.py`).
All numbers are dvars in `btd_settings.cfg` (`btd_ua_*`); `btd_ua 0` turns the feature off.
FX: only silent one-shot `fx_pulse` effects (at most 8 per Shock Pulse), no sounds.
