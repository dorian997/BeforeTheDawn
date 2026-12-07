# Player trading

Two players in the same safe zone swap currency, weapons and cosmetics. Open the trader (F) and pick **Trade with players**.

## How a trade goes

1. Pick a player in the list. They get a request that opens on their screen (Accept / Decline). It runs out after 30 s. A player can switch **Requests: OFF** in the list; a declined player can't ask again for 2 minutes.
2. Both open **You give** and build an offer: currency (+100, +1,000, +10,000, clear), weapons, cosmetics. **You get** shows what the other offers. Items already owned by the other player, class weapons and anything the other can't use yet (level) are greyed out with the reason.
3. **Confirm trade.** Confirming locks your offer. Any change by either side clears both confirmations, and a changed offer can only be confirmed `btd_trade_confirm_delay` seconds later, so nobody can swap the offer right under a click. The confirm prints both sides in chat.
4. When both confirmed, the server checks everything again and commits. The result is saved at once in both player files.

The menu is the existing `btd_shop_items` menu (8 rows), reached from a new button in `btd_shop`. No new menu, config string, HUD or precache.

## What can and can't be traded

| Tradable | Not tradable (bound) |
|---|---|
| Currency, up to `btd_trade_max_currency` per trade | Class weapons |
| Unlocked ("owned") weapons | XP, level, prestige rank, class |
| Owned cosmetics (name colours, titles, trails, skins) | Upgrades and prestige items (Hoverboard, Second Wind, ...), Dawn Bearer |
| | Anything in `btd_trade_bound` (`w:<weapon>` or `c:<cat>:<id>`, space separated) or in the player's own `bound` key |

A traded weapon or cosmetic leaves the giver completely (also from the equipped slot) and is added to the receiver's owned list; the receiver equips it from My Weapons / Cosmetics. A weapon is "unlocked for good" in this mod, so trading it means giving up the unlock.

## Limits and abuse protection

- Both players need level `btd_trade_min_level` (10) and a GUID. Nobody can trade while heading to a match.
- Per side: `btd_trade_max_currency`, `btd_trade_max_items`, `btd_trade_max_value` (currency plus shop price of the items), and `btd_trade_daily` per player and day (UTC).
- `btd_trade_cooldown` seconds between trades, request flood limits.
- Everything is validated again at the commit: items and currency still there, same limits, receiver doesn't own the item.
- Audit log: `btd_data/trades/audit.log` (one line per trade, refusal and recovery, with names and GUID keys) and the server log (`BTD trade: ...`).

## Safety of the commit (disconnects, crashes, two servers)

- Offers are only notes in memory until the commit (no escrow). A disconnect, leaving, cancel or a failed check before the commit changes nothing, so there is nothing to roll back.
- The commit has no `wait()`; both players are changed and both files written in one go. Before that it writes a journal, `btd_data/trades/pend_<guid>.txt` per player (what leaves and arrives, trade id). The player files carry `trade_last` (id of the last applied trade). If the server dies or the disk fails between the two file writes, the player whose file is behind gets the trade applied the next time their file loads (`recover()` in `_common::load_player`), from any server, only when both journals exist. If a write fails but the server lives, it retries every 5 s; the players keep what they got meanwhile. A player with an unfinished journal can't start another trade.
- Several safe zones share the player files, but a player is on one server at a time and only that server writes the file. Trade works **only between players on the same safe zone**; cross-zone trading is not offered because it would need two servers writing two files with no lock. As a second guard, the commit compares the tracked keys in memory with the file on disk and cancels if something else wrote it.
- Known limit: the journal covers one crash window of a few milliseconds between two file writes. In the (very unlikely) case that both journal writes of one trade are cut by a crash and a later trade overwrites a pending journal before the other player reconnects, an admin would see `recover skipped` in the audit log.

## Setup

- The supervisor creates `btd_data/trades/`. Without the supervisor, create it by hand (the commit refuses to run if the journal can't be written, so nothing is traded without it).
- Dvars: `btd_lobby.cfg`, section "Player trading". `btd_trade 0` hides the button and turns it all off.
- Files: `sourcecode/btd_lobby/_trade.gsc` (new), `_lobby.gsc`, `_game.gsc`, `_common.gsc`, `_cosmetics.gsc`, `btd_menus/buy_menu/_shop.gsc`, `ui_mp/scriptmenus/btd_shop.menu`. **Rebuild mod.ff** (scripts and the menu) and restart the safe zones; players download the new mod.ff. Game servers need the new mod.ff too (they hide the button).
