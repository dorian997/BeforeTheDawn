# Crafting and salvage

Button **Crafting** at the upgrade bench in the safe zone (`sourcecode/btd_lobby/_crafting.gsc`).

* **Salvage**: an unlocked weapon that is not equipped is taken apart (second click within 10 s confirms).
  It leaves the player's `owned` list, buying it again costs the full price.
* **Craft**: materials buy the next level of an upgrade (Armor, Bounty, ...) or a weapon. Crafting never
  equips; the weapon is unlocked and picked under *My weapons*.
* Materials: scrap (S), energy cells (C), rare parts (P). Player file keys `mat_scrap`, `mat_cells`, `mat_parts`.
  They only come from salvage.

## Anti exploit
* Salvage pays `btd_salvage_pct` (40, max 90) percent of the trader price as material value
  (`btd_mat_value_*`), so buy -> salvage always loses currency.
* A weapon that has a recipe pays at most that percent of the recipe, so craft -> salvage loses too.
* Equipped weapons (`ld_main`, `ld_main2`, `ld_pistol`) can't be salvaged, the saved loadout and the
  Second Primary Slot are untouched.
* Everything is one save with rollback. Only the safe zone writes (a player is on one server at a time);
  match servers keep the `mat_*` keys as they load them.
* `btd_craft_only "barrett_mp,..."` hides weapons from the trader (class weapons list too) so they can only be
  crafted; players who already own one keep it.

## Limits
* No new menu: it reuses `btd_shop_items` (like cosmetics), so the 32 menu limit is unchanged. Only
  `btd_upgrade.menu` got one more button.
* No new `precacheString`, shader or model, so no new config strings.

## Rebuild
Changed: `btd_upgrade.menu`, `_crafting.gsc` (new), `_shop.gsc`, `_lobby.gsc`. Rebuild `mod.ff` and the `.iwd`
and update the safe zone and the game servers (the trader code is shared). Config: `btd_lobby.cfg`.
