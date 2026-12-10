<div align="center">

```
 ██████╗ ███████╗███████╗ ██████╗ ██████╗ ███████╗
 ██╔══██╗██╔════╝██╔════╝██╔═══██╗██╔══██╗██╔════╝
 ██████╔╝█████╗  █████╗  ██║   ██║██████╔╝█████╗
 ██╔══██╗██╔══╝  ██╔══╝  ██║   ██║██╔══██╗██╔══╝
 ██████╔╝███████╗██║     ╚██████╔╝██║  ██║███████╗
 ╚═════╝ ╚══════╝╚═╝      ╚═════╝ ╚═╝  ╚═╝╚══════╝
        ████████╗██╗  ██╗███████╗
        ╚══██╔══╝██║  ██║██╔════╝
           ██║   ███████║█████╗
           ██║   ██╔══██║██╔══╝
           ██║   ██║  ██║███████╗
           ╚═╝   ╚═╝  ╚═╝╚══════╝
    ██████╗  █████╗ ██╗    ██╗███╗   ██╗
    ██╔══██╗██╔══██╗██║    ██║████╗  ██║
    ██║  ██║███████║██║ █╗ ██║██╔██╗ ██║
    ██║  ██║██╔══██║██║███╗██║██║╚██╗██║
    ██████╔╝██║  ██║╚███╔███╔╝██║ ╚████║
    ╚═════╝ ╚═╝  ╚═╝ ╚══╝╚══╝ ╚═╝  ╚═══╝
```

### *The night is long. The dead do not sleep. Survive until the dawn.*

**A co-op zombie survival mod for Call of Duty 4: Modern Warfare**
with persistent progression, ten classes, giant bosses, random events from the sky and a safe zone to come home to.

![Call of Duty 4](https://img.shields.io/badge/Call%20of%20Duty%204-Mod-8b0000?style=for-the-badge)
![Server](https://img.shields.io/badge/CoD4X-Dedicated%20server-222?style=for-the-badge)
![Co-op](https://img.shields.io/badge/Co--op-up%20to%2064%20players-2e7d32?style=for-the-badge)
![Zombies](https://img.shields.io/badge/Zombies-up%20to%20250%20alive-b71c1c?style=for-the-badge)
![Join the server](https://img.shields.io/badge/Server-193.7.203.237%3A28960-1565c0?style=for-the-badge)
[![Discord](https://img.shields.io/badge/Discord-Join%20us-5865F2?style=for-the-badge&logo=discord&logoColor=white)](https://discord.gg/zwhrZz2wU)

</div>

> [!WARNING]
> **🚧 Work in progress.** Before The Dawn is still under active development. Features may change or break, balance is not final, and some parts (such as the custom boss models) are not finished yet.

---

## 🌑 The premise

The sun is gone and the dead are walking. You and your squad hold out wave after wave in the dark,
fog closing in around you, while the horde grows with every round. Between waves there is a short
breather to trade, restock and prepare, because after a few waves something **much bigger** comes
looking for you.

Before The Dawn started as the classic horror co-op bot mod for CoD4 and has grown into a full
server setup: a **safe zone hub** where you build your character, and **on-demand match servers**
that spin up for your group. Everything you earn is saved to your player file and follows you from
match to match.

---

## ✨ Features at a glance

| | Feature | What it means |
|---|---|---|
| 🧟 | **Endless-feeling hordes** | Wave sizes scale with the number of players. No artificial cap by default: only the engine safety limit of **250 zombies alive at once** applies. |
| 🦇 | **Flying zombies** | From wave 4, some zombies take to the air, hover to the nearest player, bite up close and spit slow explosive bolts. |
| 🐗 | **Chargers and Spitters** | One in every 15 zombies is a **Charger**: it winds up and charges in a straight line, and is stunned and vulnerable if it misses. One in every 20 is a **Spitter**: fragile, keeps its distance and spits green poison blobs. Tunable with `btd_charger_*` and `btd_spitter_*`. |
| 👹 | **Seven bosses** | A boss wave every few waves, each with its own attacks and a health bar across the top of the screen. The Brood Mother sheds Eye Brains and Brain Servants as she is hurt. The seventh and final boss, the flying pyramid ship **Eye of the Void**, fires red rays and a rocket every 2 seconds at a random player and launches ships and zombies. |
| 🌠 | **Random events** | Nine things that can happen at the start of a wave: Alien Mothership, Blood Moon, Supply Drop, Zombie Horde Siren, Meteor Shower, EMP Storm, Blackout, Toxic Fog and Zombie Surge. The odds grow with the difficulty. |
| 🎭 | **10 classes, 66 abilities** | Passive and active abilities that unlock level by level, on keys **5** and **6**, plus medpacks on **7**. |
| 🔫 | **Class weapons** | 42 weapons that belong to one class each. 16 of them already have their own Meshy models (Engineer and Shock), the rest wear a placeholder until their model arrives. |
| 🏚️ | **Safe zone hub** | A zombie-free lobby with a trader, an upgrade bench, class selection and lobby gates. |
| 💰 | **One persistent currency** | Earned per kill and per wave, saved between matches, spent at the trader and the bench. |
| 🛍️ | **Cosmetics shop** | Name colors, titles and trails bought with currency. They never touch gameplay. See `docs/cosmetics.md`. |
| 🛡️ | **Anti cheat** | Server side checks (aim snap, headshot share, wall hits, kill rate, currency/XP spikes, menu flood) give suspicion points; moderators see them in the console tab "Sumnjivi". See `docs/anticheat.md`. |
| 🏆 | **Stats and leaderboard** | Kills, best wave, matches and more are saved per player; top 10 lists and personal stats at the upgrade bench. See `docs/leaderboard-stats.md`. |
| 📈 | **Levels 1 to 100** | Server-side XP, stored in the player file so it can not be edited on the client. |
| ⭐ | **Prestige** | At level 100, reset your level at the bench for a permanent XP, currency and health bonus and a scoreboard icon. Purchases stay. |
| 🎚️ | **Five difficulties** | Easy, Normal, Hard, Nightmare, Insane, with bigger rewards for harder runs. |
| 🗺️ | **Custom maps from GameBanana** | Pick a map in the lobby and the supervisor downloads, scans, test-loads and installs it. |
| 👥 | **Friends and party** | Send friend requests in the safe zone, see which friends are online and where, jump to them. A party joins the same lobby, plays the same match and returns together. See `docs/party-friends.md`. |
| 🔁 | **Auto-scaling safe zones** | The supervisor starts and stops extra safe zone servers by itself when the hub fills up. |
| 📊 | **Monitoring console** | A web page with live CPU, RAM and zombie cost per server, plus admin and moderation tools. |

---

## 🏚️ The Safe Zone

Players spawn in a calm hub where no zombies spawn and no damage is dealt. The hub is **Sub Base** (`mp_sbase`), a custom
map installed on the safe zone servers (see [Hosting](#️-hosting-and-tooling)). Here you:

- **Trade** weapons at the trader. One persistent currency pays for everything: weapons, upgrades and cosmetics.
- **Trade with other players** (trader menu, Trade): currency, weapons and cosmetics, both sides confirm, nothing is lost if someone leaves. See `docs/trading.md`.
- **Train** at the bench (**Training**): permanent stat upgrades for run speed, damage, reserve ammo, health regeneration, damage resistance, critical hits and faster reloads (see `docs/stat-upgrades.md`).
- **Upgrade** at the bench: **Armor** (+10 max health per level) and **Bounty** (+10% currency per kill per level), five levels each, and from level 70 the **Second Primary Slot** (15,000 currency) to carry two main weapons.
- **Prestige** at the bench once you reach level 100 (see below).
- **Dress up** in the **Cosmetics** shop and check **Stats and Top** for the leaderboard.
- **Pick your class.** Every class is available from level 1.
- **Equip from "My weapons".** Weapons you have bought stay owned; swap between them for free at the bench or the trader.
- **Walk to a gate** to open the lobby browser.

### Lobbies and matches

```
  Gate ──► Create lobby ──► Pick settings ──► Start match ──► Game server boots on demand
              │                                                       │
              └── friends join (also from other safe zone channels) ──┘
                                                                      ▼
                                          Fight ──► Wave bonus paid ──► Back to the safe zone
```

- The **lobby leader** picks match settings while the group fills up (up to 64 players; the default lobby size is 24, set with `btd_lobby_max_slots`).
- **Start match** locks the settings; the supervisor starts a game server with them and sends every member there together with a ticket.
- **Running matches** can be joined mid-game; you play from the next wave.
- Several safe zone **channels** share their lobbies, so friends on different channels can still queue together.
- A player who drops out keeps their slot for a while (60 s by default) so they can reconnect.

### Match settings the leader controls

| Setting | Range |
|---|---|
| Difficulty | Easy / Normal / Hard / Nightmare / Insane |
| Map | Stock CoD4 maps or GameBanana maps |
| Waves | 5 to 50 |
| Break between waves | 10 to 300 s |
| Night, ammo drops, trader in match | On / off |
| Hardcore HUD (stock CoD4), pistols only | On / off |
| **Hardcore mode** | On / off, see below |
| Boss wave interval | 0 (off) to 10 |

### Difficulty presets

| Difficulty | Zombie health | Damage | Speed | Boss health | Boss damage | Reward |
|---|---:|---:|---:|---:|---:|---:|
| Easy | 150 | 4 | 7 | 75% | 75% | 50% |
| Normal | 300 | 8 | 8 | 100% | 100% | 100% |
| Hard | 500 | 14 | 9 | 150% | 125% | 150% |
| Nightmare | 900 | 25 | 10 | 200% | 175% | 200% |
| Insane | 1500 | 40 | 10 | 300% | 250% | 300% |

The difficulty alone sets all of these; the leader no longer tunes zombie or boss values by hand. The table lives in
`init()` of `sourcecode/btd_lobby/_match_settings.gsc` (`add_difficulty` lines). The values go to the game server as
`btd_zombiehealth`, `btd_zomdmg`, `btd_zomspeed`, `btd_boss_health`, `btd_boss_dmg` and `btd_reward_pct`, so all of them must
stay inside `allowed_settings` of the supervisor config (`btd_reward_pct` now goes up to 300).

### Hardcore mode

A separate on/off modifier the leader can add to any difficulty (not the stock CoD4 hardcore HUD, which stays its own
setting). It turns on friendly fire, removes medpacks and all healing abilities, makes zombies tougher, cuts reserve
ammo, and pays more. Every part has its own dvar in `btd_settings.cfg`, so a server can drop or tune one:

| Dvar | Default | Effect |
|---|---:|---|
| `btd_hardcore` | 0 | Master switch (the lobby leader sets it per match) |
| `btd_hc_friendlyfire` | 1 | Players damage each other |
| `btd_hc_nohealing` | 1 | No medpacks, Medic regen, wards, Revive Pulse, Field Care, Rally heal |
| `btd_hc_zomhealth_pct` | 150 | Zombie health, % of `btd_zombiehealth` |
| `btd_hc_zomdmg_pct` | 150 | Zombie damage, % of `btd_zomdmg` |
| `btd_hc_ammo_pct` | 50 | Reserve ammo from drops, trader and spawn weapons |
| `btd_hc_reward_pct` | 150 | XP and currency, on top of the difficulty reward |

---

## 👹 Boss waves

After every few normal waves (default: 3) a boss wave arrives, with an escort of normal zombies.
Bosses come in order, then start over **one step stronger**, and scale with the wave and the number of players.

| # | Boss | Style |
|---|---|---|
| 1 | **Butcher** | A big melee brute that slams the ground when you get close. |
| 2 | **Reaper** | Machine gun on one arm, blade on the other. Shoots from range, slashes up close. |
| 3 | **Warlord** | Shoulder-mounted launcher that fires a rocket at every player at once. |
| 4 | **Brood Mother** | Floats, keeps her distance and calls in new zombies around her. Every 10% of health she loses releases an **Eye Brain**, and every 15 damage she takes releases a **Brain Servant**. |
| 5 | **Tesla Colossus** | Slow mechanical giant. Charges an electric field around itself (a ring shows the edge): leave the circle or get behind a wall. Every few seconds it also calls down a lightning bolt on the player farthest away, marked on the ground first, so keep moving. |
| 6 | **Behemoth** | The big boss. Huge and slow, punches the ground with a shockwave you can jump over, fires plasma bolts, summons zombies and goes into a rage under 30% health. |
| 7 | **Eye of the Void** | The final boss: a flying pyramid ship with a giant corrupted eye. Circles high above the players, fires red rays from its eye, a rocket at one random player every 2 seconds, and launches alien ships and zombies. Everything is tunable with `btd_pyramid_*` in `btd_settings.cfg`. |

**Eye Brain.** A floating eye with a fraction of her health (up to 6 alive). It keeps its distance, charges up with a red glow
and fires a red ray you can see coming and step out of. The ray tracks slower than a running player.

**Brain Servant.** A small flying brain that races at the nearest player and bursts on contact, infecting them: a little
damage per second (it never kills), slower movement and a blurred screen for 10 s. Kill them before they arrive.

Custom boss models (rigged in Blender, see [`custom_bosses/`](custom_bosses/README.md)) are switched on with
`btd_custom_bosses 1`; without them every boss uses the zombie model as a placeholder.

---

## 🎭 Classes

Ten classes, each with passives that are always on and actives you trigger with **5** and **6**
(bound automatically on first spawn, or through the in-game **Abilities menu**, which can bind any unlocked ability to a key).
Abilities unlock at levels 1, 5, 15, 20, 40 and 60 (turrets and wards at 10, 30 and 70). Every class can be picked from level 1.
In a match the two active abilities show as icons at the bottom right, in the row of the nightvision icon (dark with the seconds left while cooling down, green when ready). Icons are built from `tools/ability_icons/sheet.png` by `tools/ability_icons/build_ability_icons.py`. Dvars: `btd_ability_icons` (0 = text lines), `btd_ability_icon_x`, `btd_ability_icon_y`, `btd_ability_icon_size` (change in the console to move them).

| Class | Passives | Actives (unlock level) |
|---|---|---|
| **Soldier** | Marksman (+10% assault rifle damage), Conditioning (+20 max health) | Rally (5): heals nearby allies, +20% damage. Frag Barrage (20), Suppressing Fire (40), Adrenaline Rush (60) |
| **Medic** | Regeneration, Field Care (nearby allies heal) | **Medpack Crate** (5), **Healing Ward** (10 / 30 / 70), Revive Pulse (20), Antidote Aura (40), Overheal (60) |
| **Scout** | Light Feet (+12% speed), Scavenger (+20% currency) | Sprint (5), Smoke Bomb (20), Grappling Dash (40), Currency Surge (60) |
| **Assassin** | Cold Steel (+30% pistol and knife damage), Shadow | Vanish (5), Shadow Strike (20), Poison Blades (40), Death Mark (60) |
| **Sniper** | Deadeye (+50% headshot damage), Heavy Rounds (+25%) | Marked Target (5), Ghillie Cloak (20), Piercing Round (40), Spotter Drone (60) |
| **Engineer** | Thrifty (cheaper upgrades), Overclock (stronger turrets) | **Ammo Crate** (5), **Sentry Turret** (10 / 30 / 70), Barricade Wall (20), Tesla Coil (40), EMP Pulse (60) |
| **Demolisher** | Blast Expert (+40% explosive damage), Resupply | Airstrike (5), Cluster Mine (20), Carpet Bomb (40), Shockwave Slam (60) |
| **Tank** | Thick Skin (+50% max health), Plating (-20% damage) | Taunt (5), Ground Slam (20), Fortress Mode (40), Reflect Shield (60) |
| **Gunner** | Heavy Hands (+15% machine gun damage), Belt Feed | Overdrive (5), Ammo Belt (20), Suppression Zone (40), Minigun Burst (60) |
| **Shock** | Static (bullets slow zombies), Conductor (+15% damage to slowed zombies) | Shock Burst (5), Chain Lightning (20), Stun Grenade (40), Storm Field (60) |

Each class also has its own player model, and a class viewer in the safe zone lets you look before you choose.
The turret and ward lifetimes show as HUD timers.

### 📦 Crates and medpacks

- **Engineer Ammo Crate**: drops a Meshy crate that refills every player's ammo, once each, for 30 s (cooldown 45 s).
- **Medic Medpack Crate**: drops a Meshy crate holding **8 medpacks** for 45 s (cooldown 40 s). Nobody is healed on the spot:
  players walk up and take medpacks, **carry up to 2**, and press **7** to heal to full.
- You can also buy medpacks at the trader in a match (the safe zone refuses, they only matter in fights).
- In **hardcore** matches there are no medpacks (see below).

### 🔧 Turrets and wards

Engineer turrets and Medic healing wards come in three tiers, and each tier is its own spell with its own
level, cooldown and stats.

| Tier | Level | Engineer turret | Medic ward |
|---|---:|---|---|
| I | 10 | Sentry Turret: 10 damage, 30 s | Healing Ward: 4 hp/s, 6 m, 2 min |
| II | 30 | Sentry Turret Mk II: 18 damage, 40 s | Healing Ward Mk II: 8 hp/s, 9 m, 1.5 min |
| III | 70 | Heavy Sentry (miniguns): 28 damage, 50 s | Healing Beacon: 15 hp/s, 11 m, 1 min |

An engineer can have one turret of each type placed at the same time (up to three); placing a type that is already out replaces it.
The numbers above are the base values (Normal). Turret damage and ward healing scale with the match difficulty:

| Difficulty | Easy | Normal | Hard | Nightmare | Insane |
|---|---:|---:|---:|---:|---:|
| Turret damage | 75% | 100% | 150% | 200% | 300% |
| Ward healing | 75% | 100% | 125% | 175% | 250% |

Turrets and wards are Meshy models; turrets are split into a fixed tripod and a rotating gun. During an **EMP Storm** turrets and tesla coils go offline.

---

## 🌠 Random events

At the start of a wave (from wave 2) the game rolls once for an event, at most one per wave and never while another is still
running. The chance depends on the match difficulty, and the event is then picked by weight (all nine default to equal weight).

| Difficulty | Chance per wave |
|---|---:|
| Easy | 15% |
| Normal | 30% |
| Hard | 45% |
| Nightmare | 55% |
| Insane | 75% |

| Event | What happens |
|---|---|
| 🛸 **Alien Mothership** | A mothership arrives high above after 20 s and launches **2 small ships per player**. They hover around players and fire red rays like the Eye Brain. Shoot them down for the reward; any left after 75 s fly away. |
| 🌑 **Blood Moon** | Red fog and a dark red tint for the whole wave. Zombies are faster and tougher (150% health) but every kill pays **double** XP and currency. |
| 📦 **Supply Drop** | A crate floats down on a parachute at a marked spot. The first player to reach it gets max ammo, a medpack with full health, or a random weapon. It stays 60 s. |
| 🚨 **Zombie Horde Siren** | A siren sounds, and 30 s later an extra horde (30% of the wave, 5 to 60 zombies) charges from one spawn point. The 250 zombie limit still applies. |
| ☄️ **Meteor Shower** | For 30 s meteors with fire trails fall at players. The landing spot is ringed with lights, so run. They hurt players and zombies alike. |
| ⚡ **EMP Storm** | The sky turns blue for 30 s. Class abilities, sentry turrets and tesla coils stop working. Weapons and passives are not affected. |
| 🌑 **Blackout** | The lights go out for the whole wave: the screen is nearly black and only **night vision** shows the way. Zombies are **10% faster**. The black fog gets closer on harder difficulties (1400 / 1200 / 1000 / 850 / 700 units). |
| ☣️ **Toxic Fog** | Green poison patches (2 / 2 / 3 / 3 / 4 by difficulty) spread near the players for 35 to 60 s. Standing in one tints your screen green and drains 2 / 3 / 4 / 5 / 6 HP per second. Zombies are drawn to players who stand in the poison. |
| 🧟 **Zombie Surge** | For 25 / 30 / 35 / 40 / 45 s the zombies spawn **twice as fast**, but every zombie that spawns in that time has **half health**. |

`btd_events 0` turns events off. Chances (`btd_event_chance_*`), the first possible wave (`btd_event_minwave`) and each event's
weight (`btd_event_<name>_weight`, 0 = never) are in `btd_settings.cfg`.
Supply Drop and Meteor Shower use Meshy models, the rest use stock effects as placeholders.

---

## 🔫 Weapons

The trader sells the stock CoD4 arsenal plus **42 class weapons**. Each belongs to one class and only that class can buy and use it.
Prices and unlock levels are in `sourcecode/btd_menus/buy_menu/_weapon_table.gsc`.

| Class | Class weapons |
|---|---:|
| Engineer | 10 |
| Shock | 8 |
| Soldier, Medic, Scout, Assassin, Sniper, Demolisher, Tank, Gunner | 3 each |

**Real Meshy models (16):**

- **Engineer:** Tesla Pistol, Drill Launcher, Bolt Thrower, Gear Rifle, Pneumatic Carbine, Wrench Pistol, Scrap Cannon, Nail Gun Pro
- **Shock:** Capacitor Rifle, Arc Caster, Overload Revolver, Chain Lightning Gun, Ion SMG, Thunder Cannon, Storm Pistol, Voltaic Shotgun

**Placeholders (26):** the rest, for example the Vanguard Rifle or the Gatling Minigun, use the model and animations of a stock donor
weapon with their own stats, so they are playable today and get a real model later. Special effects in the weapon notes
(burning, chaining, piercing and so on) are not implemented yet, they fire plain bullets.

The old custom weapons (Tommy Gun, Plasma Rifle, Flamethrower, Laser Rifle, Nuke Launcher) were retired to free weapon slots under
CoD4's limit of 128 weapon files. Their files stay in the repository.

Set `btd_class_weapons 0` on a server whose `mod.ff` was built without these weapon files, or the server crashes on precache.
Build steps and the model converter are in [`custom_weapons/README.md`](custom_weapons/README.md) and
[`custom_weapons/CLASS_WEAPONS.md`](custom_weapons/CLASS_WEAPONS.md).

---

## ⭐ Progression

- **Levels 1 to 100.** XP is stored server-side. Level 100 takes about 6,500 zombie kills with the default settings.
- **Prestige.** At level 100, reset to level 1 at the bench. Everything you bought stays (currency, weapons, upgrades, class) and so do the unlocks you earned.
  Each prestige rank (up to 10) gives **+5% XP, +5% currency per kill and +5 max health in matches**, plus a scoreboard icon.
- **Hoverboard** (prestige 1+, 20,000 currency, bought once at the bench). In a match, start it from the Abilities menu or key 8: fly for 20 s, hold USE to fly where you look, and keep shooting. Dvars: `btd_hoverboard*` in `btd_lobby.cfg`.
- **Stats and leaderboard.** Kills, boss kills, deaths, best wave, matches and currency earned are saved per player.
  Open **Stats and Top** at the bench for the top 10 lists and your own numbers. The supervisor builds the leaderboard file, so it needs to be running.
- **Challenges and daily reward.** Three daily and three weekly challenges (kills with a weapon type or class, waves, bosses, currency earned, matches) and a daily login reward with a 7 day chain, claimed at the bench under **Challenges**. See `docs/challenges.md`.
- **Cosmetics.** Name colors (also rainbow), titles, trails and player skins, bought at the bench. Colors and titles show in the mod's own
  messages (kill sprees, multikills, join messages). The skin list is empty until models are added.

---

## 🌫️ Atmosphere

- **Night and fog**: configurable day and night fog, with the night swapping in thick, short-range fog. The fog has an ambient blue-grey tint (`btd_fog_ambient*` in `btd_settings.cfg`).
- **Music and sound**: custom soundtrack and zombie sound aliases.
- **Ammo drops and the trader** appear in matches with on-screen location markers.
- **Pickups**, **kill spree and multikill messages**, laser sights, sniper zoom and a configurable field of view.
- **Anti-camp system**: teleport and/or timer with a warning, then punishment, so nobody sits in a corner all game.
- **Admin menu**: god mode, heal, max ammo, kill all zombies, fog and more, locked to admin GUIDs.

---

## 🖥️ Hosting and tooling

The server side is a small ecosystem written in Python and GSC:

| Piece | What it does |
|---|---|
| **Safe zone server** | Always-on lobby server (one or more channels) on the custom map `mp_sbase`. `tools/deploy/windows/install_lobby_map.ps1` installs the map files from the downloaded zip. |
| **Safe zone auto-scaling** | Off by default (`"safezone": {"enabled": true}` in `supervisor.json`). The supervisor projects free slots, counting everyone who will come back from running matches, and starts or stops extra safe zones before the hub fills. Returning players go to the zone with the most room, and the last slots of a zone are kept for them while newcomers are redirected. See [`docs/safezone-autoscale.md`](docs/safezone-autoscale.md). |
| **Supervisor** (`tools/supervisor/btd_supervisor.py`) | Starts and stops game servers on demand, checks free RAM and CPU first, optionally pins servers to CPU cores. |
| **Map installer** | Downloads GameBanana maps, checks archives (paths, sizes, file types), scans with ClamAV, test-loads, then installs. |
| **Monitoring console** | Web page on port 8090 with per-server CPU, RAM, players, wave and zombie count, and a fitted cost model for how many zombies a server can carry. Optional **admin tools** over rcon: player lists, kick, say, temporary and permanent bans shared across servers, match restart and server shutdown, an audit log, alerts for overload or crashed servers, and Discord webhooks. Admin and moderator roles. See [`docs/monitoring-console.md`](docs/monitoring-console.md). |
| **Leaderboard builder** | The supervisor writes the top lists the safe zone shows (`tools/supervisor/btd_leaderboard.py`). |
| **Deploy scripts** | Windows batch files and Linux systemd units, plus an nginx config for fast map downloads (`tools/deploy/`). |

---

## 🚀 Installation

**You need**

- Call of Duty 4: Modern Warfare (game files)
- A **[CoD4X](https://cod4x.me)** dedicated server
- Python 3 for the supervisor (standard library only; `psutil` is optional)

**Quick start (Windows)**

1. Put this repository in your CoD4 folder as `mods/btd_revamped`.
2. Edit `server_lobby.cfg` (server name, `rcon_password`, `btd_lobby_address`).
3. Copy `tools/deploy/windows/start_lobby.bat` and `start_supervisor.bat` next to `cod4x18_dedrun.exe`.
4. Copy `tools/supervisor/supervisor.example.json` to your supervisor config and fill in your public IP and paths.
5. Run `start_lobby.bat`, then `start_supervisor.bat`.

**Ubuntu** is documented step by step in [`docs/ubuntu-hosting.md`](docs/ubuntu-hosting.md), including
systemd services and nginx for map downloads. A Linux server can update itself from builds you publish
from the PC: [`docs/auto-update.md`](docs/auto-update.md).

**Building the mod files** (`mod.ff`, `.iwd`) uses the CoD4 Mod Builder with the included `mod.csv`.
Custom weapons and bosses have their own steps in their folders.

### Ports

| Range | Used for |
|---|---|
| `28950`-`28960` | Manually started safe zones (the first one is `28960`) |
| `28900`-`28949` | **50 ports** for auto-scaled safe zones |
| `28961`-`29010` | **50 ports** for game servers started by the supervisor |
| `29050` | Test-load of downloaded maps |

Open them in the firewall as UDP (`28900:28960` and `28961:29010`). The ranges must not overlap, or auto-scaling switches itself off with an error in the log.

### Main configuration files

| File | Purpose |
|---|---|
| `btd_settings.cfg` | Waves, zombies, bosses, flyers, night, fog, anti-camp, pickups |
| `btd_lobby.cfg` | Safe zone and lobby options |
| `btd_trade.cfg` | Trader prices |
| `btd_weaponcontrol.cfg` | Weapon control |
| `btd_admin.cfg` | Admin names and GUIDs |
| `btd_maprotation.cfg`, `btd_music.cfg`, `btd_messages.cfg`, `btd_zoom.cfg` | Map rotation, music, messages, zoom |

Notable dvars: `btd_maxzombies` (0 = no cap, up to 250), `btd_boss_interval`, `btd_flyer_wave`,
`btd_flyer_pct`, `btd_custom_bosses`, `btd_class_weapons`, `btd_events`, `btd_hardcore`.

---

## 🗂️ Repository layout

```
sourcecode/    GSC scripts, menus, models, sounds (zombies, bosses, lobby, classes, abilities)
tools/         supervisor, monitoring console, deploy scripts, Blender and Meshy converters
custom_weapons/  Meshy weapon pipeline and build notes
custom_bosses/   Blender boss rigs
docs/          hosting guide, monitoring console, safe zone auto-scaling, leaderboard, cosmetics, player trading, safe zone roadmap
```

---

## 🙏 Credits

Based on the original **Before The Dawn** horror co-op bot mod for CoD4 by the Before The Dawn Development Crew
(Abney Park, KiLL3R and others), with PeZBOT for zombie pathing. Extended with the safe zone, classes,
bosses, class weapons, random events and server tooling in this repository.

<div align="center">

*Hold the line. Dawn is coming.* 🌅

</div>
