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
with persistent progression, ten classes, giant bosses and a safe zone to come home to.

![Call of Duty 4](https://img.shields.io/badge/Call%20of%20Duty%204-Mod-8b0000?style=for-the-badge)
![Server](https://img.shields.io/badge/CoD4X-Dedicated%20server-222?style=for-the-badge)
![Co-op](https://img.shields.io/badge/Co--op-up%20to%2024%20players-2e7d32?style=for-the-badge)
![Zombies](https://img.shields.io/badge/Zombies-up%20to%20250%20alive-b71c1c?style=for-the-badge)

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
| 👹 | **Five bosses** | A boss wave every few waves, each with its own attacks and a health bar across the top of the screen. |
| 🎭 | **10 classes** | Passive and active abilities that unlock level by level, on keys **5** and **6**. |
| 🔫 | **Custom weapons** | Five Meshy-built weapons: Tommy Gun, Plasma Rifle, Flamethrower, Laser Rifle and a Nuke Launcher. |
| 🏚️ | **Safe zone hub** | A zombie-free lobby with a trader, an upgrade bench, class selection and lobby gates. |
| 💰 | **One persistent currency** | Earned per kill and per wave, saved between matches, spent at the trader and the bench. |
| 🏆 | **Stats and leaderboard** | Kills, best wave, matches and more are saved per player; top 10 lists and personal stats at the upgrade bench. See `docs/leaderboard-stats.md`. |
| 📈 | **Levels 1 to 100** | Server-side XP, stored in the player file so it can not be edited on the client. |
| ⭐ | **Prestige** | At level 100, reset your level at the bench for a permanent XP, currency and health bonus and a scoreboard icon. Purchases stay. |
| 🎚️ | **Four difficulties** | Easy, Normal, Hard, Nightmare, with bigger rewards for harder runs. |
| 🗺️ | **Custom maps from GameBanana** | Pick a map in the lobby and the supervisor downloads, scans, test-loads and installs it. |
| 📊 | **Monitoring console** | A web page with live CPU, RAM and zombie cost per server. |

---

## 🏚️ The Safe Zone

Players spawn in a calm hub where no zombies spawn and no damage is dealt. Here you:

- **Trade** weapons at the trader. One currency for everything.
- **Upgrade** at the bench: **Armor** (+10 max health per level) and **Bounty** (+10% currency per kill per level), five levels each.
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

- The **lobby leader** picks match settings while the group fills up (up to 24 players by default).
- **Start match** locks the settings; the supervisor starts a game server with them and sends every member there together with a ticket.
- **Running matches** can be joined mid-game; you play from the next wave.
- Several safe zone **channels** share their lobbies, so friends on different channels can still queue together.
- A player who drops out keeps their slot for a while (60 s by default) so they can reconnect.

### Match settings the leader controls

| Setting | Range |
|---|---|
| Difficulty | Easy / Normal / Hard / Nightmare |
| Map | Stock CoD4 maps or GameBanana maps |
| Waves | 5 to 50 |
| Zombie health, damage, speed | Tunable per match |
| Break between waves | 10 to 300 s |
| Night, ammo drops, trader in match | On / off |
| Hardcore HUD (stock CoD4), pistols only | On / off |
| **Hardcore mode** | On / off, see below |
| Boss wave interval, boss health %, boss damage % | Tunable |

### Difficulty presets

| Difficulty | Zombie health | Damage | Speed | Reward |
|---|---:|---:|---:|---:|
| Easy | 100 | 3 | 6 | 50% |
| Normal | 150 | 5 | 8 | 100% |
| Hard | 300 | 10 | 9 | 150% |
| Nightmare | 600 | 20 | 10 | 200% |

The reward follows the highest preset your actual settings reach, so lowering zombie health after picking
"Hard" lowers your payout too.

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
| 4 | **Brood Mother** | Floats, keeps her distance and calls in new zombies around her. |
| 5 | **Behemoth** | The final boss. Huge and slow, punches the ground with a shockwave you can jump over, fires plasma bolts, summons zombies and goes into a rage under 30% health. |

Custom boss models (rigged in Blender, see [`custom_bosses/`](custom_bosses/README.md)) are switched on with
`btd_custom_bosses 1`; without them every boss uses the zombie model as a placeholder.

---

## 🎭 Classes

Ten classes, each with passives that are always on and actives you trigger with **5** and **6**
(bound automatically on first spawn, or through the in-game **Abilities menu**). Abilities unlock by level.

| Class | Passives | Actives |
|---|---|---|
| **Soldier** | Marksman (+10% assault rifle damage), Conditioning (+20 max health) | Rally: heals nearby allies, +20% damage |
| **Medic** | Regeneration, Field Care (nearby allies heal) | Medkit, **Healing Ward** (levels 10 / 30 / 70) |
| **Scout** | Light Feet (+12% speed), Scavenger (+20% currency) | Sprint |
| **Assassin** | Cold Steel (+30% pistol and knife damage), Shadow | Vanish: zombies lose you for 5 s |
| **Sniper** | Deadeye (+50% headshot damage), Heavy Rounds | Marked Target: double damage on one zombie |
| **Engineer** | Thrifty (cheaper upgrades), Overclock | **Sentry Turret** (levels 10 / 30 / 70), Ammo Drop |
| **Demolisher** | Blast Expert (+40% explosive damage), Resupply | Airstrike: three blasts where you aim |
| **Tank** | Thick Skin (+50% max health), Plating | Taunt: zombies target you, 60% less damage |
| **Gunner** | Heavy Hands (+15% machine gun damage), Belt Feed | Overdrive: double damage |
| **Shock** | Static (bullets slow zombies), Conductor | Chain Lightning: shocks up to 6 zombies |

Some weapons belong to one class and can only be bought and used by it. Each class also has its own player model.

### 🔧 Turrets and wards

Engineer turrets and Medic healing wards come in three tiers, and each tier is its own spell with its own
level, cooldown and stats.

| Tier | Level | Engineer turret | Medic ward |
|---|---:|---|---|
| I | 10 | Sentry Turret: 20 damage, 30 s | Healing Ward: 4 hp/s, 6 m, 2 min |
| II | 30 | Sentry Turret Mk II: 35 damage, 40 s | Healing Ward Mk II: 8 hp/s, 9 m, 1.5 min |
| III | 70 | Heavy Sentry (miniguns): 55 damage, 50 s | Healing Beacon: 15 hp/s, 11 m, 1 min |

Turrets are Meshy models split into a fixed tripod and a rotating gun.

---

## 🔫 Weapons

The trader sells the stock CoD4 arsenal plus five custom weapons, all unlockable by level:

| Weapon | Category | Price | Level |
|---|---|---:|---:|
| Tommy Gun | SMG | 2600 | 70 |
| Plasma Rifle | Assault | 3500 | 85 |
| Steampunk Flamethrower | LMG | 3400 | 87 |
| Steampunk Laser Rifle | Sniper | 3600 | 90 |
| Nuke Launcher | Launcher | 6000 | 100 |

Details and the build steps are in [`custom_weapons/README.md`](custom_weapons/README.md).
Set `btd_custom_weapons 0` on a server whose `mod.ff` was built without these models.

---

## 🌫️ Atmosphere

- **Night and fog**: configurable day and night fog, with the night swapping in thick, short-range fog.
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
| **Safe zone server** | Always-on lobby server (one or more channels). |
| **Supervisor** (`tools/supervisor/btd_supervisor.py`) | Starts and stops game servers on demand, checks free RAM and CPU first, optionally pins servers to CPU cores. |
| **Map installer** | Downloads GameBanana maps, checks archives (paths, sizes, file types), scans with ClamAV, test-loads, then installs. |
| **Monitoring console** | Web page on port 8090 with per-server CPU, RAM, players, wave and zombie count, and a fitted cost model for how many zombies a server can carry. See [`docs/monitoring-console.md`](docs/monitoring-console.md). |
| **Deploy scripts** | Windows batch files and Linux systemd units, plus an nginx config for fast map downloads (`tools/deploy/`). |

---

## 🚀 Installation

**You need**

- Call of Duty 4: Modern Warfare (game files)
- A **[CoD4X](https://cod4x.me)** dedicated server
- Python 3 for the supervisor (standard library only; `psutil` is optional)

**Quick start (Windows)**

1. Put this repository in your CoD4 folder as `mods/btd`.
2. Edit `server_lobby.cfg` (server name, `rcon_password`, `btd_lobby_address`).
3. Copy `tools/deploy/windows/start_lobby.bat` and `start_supervisor.bat` next to `cod4x18_dedrun.exe`.
4. Copy `tools/supervisor/supervisor.example.json` to your supervisor config and fill in your public IP and paths.
5. Run `start_lobby.bat`, then `start_supervisor.bat`.

**Ubuntu** is documented step by step in [`docs/ubuntu-hosting.md`](docs/ubuntu-hosting.md), including
systemd services and nginx for map downloads.

**Building the mod files** (`mod.ff`, `.iwd`) uses the CoD4 Mod Builder with the included `mod.csv`.
Custom weapons and bosses have their own steps in their folders.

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
`btd_flyer_pct`, `btd_custom_weapons`, `btd_custom_bosses`.

---

## 🗂️ Repository layout

```
sourcecode/    GSC scripts, menus, models, sounds (zombies, bosses, lobby, classes, abilities)
tools/         supervisor, monitoring console, deploy scripts, Blender and Meshy converters
custom_weapons/  Meshy weapon pipeline and build notes
custom_bosses/   Blender boss rigs
docs/          hosting guide, monitoring console, safe zone roadmap
```

---

## 🙏 Credits

Based on the original **Before The Dawn** horror co-op bot mod for CoD4 by the Before The Dawn Development Crew
(Abney Park, KiLL3R and others), with PeZBOT for zombie pathing. Extended with the safe zone, classes,
bosses, custom weapons and server tooling in this repository.

<div align="center">

*Hold the line. Dawn is coming.* 🌅

</div>
