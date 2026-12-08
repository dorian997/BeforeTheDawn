# Stat upgrades (Training)

Permanent character stats bought with the persistent currency at the upgrade bench, button **Training (stats)**. They are saved in the player file as `upg_<id>` (same place as Armor and Bounty), follow the player from the safe zone into every match, and survive prestige. Engineer's Thrifty (-20%) applies to the prices. Code: `sourcecode/btd_lobby/_training.gsc`.

| Upgrade | Levels | Effect per level | Level 1 / total price | Unlock |
|---|---|---|---|---|
| Fleet Foot | 5 | +4% run speed (stacks with Light Feet, not with Sprint) | 600 / 9,000 | 5 |
| Firepower | 5 | +4% damage to zombies and bosses | 800 / 12,000 | 10 |
| Deep Pockets | 5 | +10% reserve ammo on every refill (buy, ammo box, supply drop) | 500 / 7,500 | 8 |
| Regeneration | 5 | +1 health every 2 s while hurt (matches only) | 700 / 10,500 | 12 |
| Toughness | 5 | -3% damage taken | 900 / 13,500 | 18 |
| Critical Strike | 5 | +4% chance a hit does double damage | 1,000 / 15,000 | 25 |
| Quick Hands | 1 | Reloads take half the time (Sleight of Hand) | 6,000 | 15 |

Already existing and unchanged: **Armor** (+10 max health per level, 6,000 total), **Bounty** (+10% currency per kill per level, 7,500 total), Second Primary Slot (15,000, level 70). Everything bought is 73,500 for Training, which is about 7,350 kills at the default 10 currency per kill, in line with the 40,000 to 250,000 prestige items and the weapon prices (up to about 11,750).

## Notes

- **Reload speed can't be graded.** CoD4 only has the Sleight of Hand perk (global factor `perk_weapReloadMultiplier`, same for all players), so Quick Hands is one level.
- **Ammo** bonus uses `setWeaponAmmoStock` after the normal refill. If the engine caps the stock at the weapon's maximum, the bonus has no effect on that weapon (check in game).
- **Menu.** It reuses `btd_shop_items` (like Crafting and Cosmetics) because CoD4 allows 32 menus and no new one fits. The upgrade bench menu got one more button.
- **Config** (`btd_lobby.cfg`): `btd_su 0` turns it all off; `btd_su_cost_<id>`, `btd_su_pow_<id>`, `btd_su_unlock_<id>` change price, effect per level and unlock level. Ids: `speed dmg ammo regen resist crit reload`.
- Buying is only possible in the safe zone. Crafting recipes for these upgrades are not added yet.
