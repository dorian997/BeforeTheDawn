# Cosmetics shop

Items that only change how a player looks. They never touch damage, health, speed or weapons.

Open it at the upgrade bench in the safe zone: **Cosmetics**. Four categories, bought with the persistent currency, saved in the player's file (`cos_owned`, `cos_name`, `cos_title`, `cos_trail`, `cos_skin`) and used on lobby and game servers. Click an owned item to equip it, click the equipped one to take it off.

| Category | What it does |
|---|---|
| Name colors | Colour or rainbow on the name in the mod's messages (kill sprees, multikills, "is here") |
| Titles | `[Title]` in front of the name in the same messages |
| Trails | A stock effect at the feet while walking (smoke, sparks, red blips, beacon, flames) |
| Skins | Player models. Empty until models are added ("coming soon" in the menu) |

Prices and unlock levels are in `define_items()` in `sourcecode/btd_lobby/_cosmetics.gsc`.

## Adding a skin (for example a Meshy model)

1. Export the model rigged to the CoD4 MP player skeleton, add body, head and viewhands as `xmodel,...` lines in `mod.csv`.
2. In `define_items()` add `add_skin("hunter", "Hunter", 8000, 40, "body_btd_hunter", "head_btd_hunter", "viewhands_btd_hunter");`
3. Rebuild `mod.ff`. The skin is applied at spawn (it wins over the class model, but not in the class preview).

## Limits

- No new menu: it reuses `btd_shop_items` (CoD4 allows 32 menus, the safe zone is near that). The upgrade bench menu got one more button.
- Effects: 5 `loadfx` strings, 4 of them already used by other scripts.
- Each skin precaches 3 models, keep to about 10 skins.
- Names in the scoreboard and normal chat are set by the client and cannot be coloured from the server, so colours and titles show in the mod's own messages.
