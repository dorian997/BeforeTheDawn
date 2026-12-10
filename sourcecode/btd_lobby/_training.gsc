//================================================================================================
// File Name  : _training.gsc
// File Info  : Permanent player stat upgrades ("Training" at the upgrade bench, shown in the btd_shop_items menu like Crafting).
//              Bought with the persistent currency (Thrifty applies), saved in the player file as
//              upg_<id> next to Armor and Bounty, applied in matches:
//
//   speed   Fleet Foot       5 levels  +4% run speed per level (stacks with Light Feet), unlock lvl 5
//   dmg     Firepower        5 levels  +4% damage to zombies per level (bonus_damage hook)
//   ammo    Deep Pockets     5 levels  +10% reserve ammo per level (every ammo refill, give_ammo)
//   regen   Regeneration     5 levels  +1 health per level every 2 s while hurt
//   resist  Toughness        5 levels  -3% damage taken per level (incoming_damage hook)
//   crit    Critical Strike  5 levels  +4% chance per level that a hit does double damage
//   reload  Quick Hands      1 level   Sleight of Hand: reloads take half the time. CoD4 only has the
//                                      perk (the factor is the global dvar perk_weapReloadMultiplier,
//                                      shared by all players), so this one can't be graded.
//
// Max health is the existing Armor upgrade (+10 per level), currency per kill is Bounty.
//
// Dvars: btd_su 0 turns the whole feature off (nothing is applied, menu empty),
// btd_su_cost_<id> base price (level n costs cost * n), btd_su_pow_<id> effect per level,
// btd_su_unlock_<id> level needed to buy it.
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

setup()
{
	level.btd_su = createdvar("btd_su", 1, 0, 1, "int");
	define();
}

// id, name, max level, base price, unlock level, effect per level, description ({p} = total effect)
define()
{
	level.btd_su_items = [];
	add_item("speed", "Fleet Foot", 5, 600, 5, 4, "run speed");
	add_item("dmg", "Firepower", 5, 800, 10, 4, "damage to zombies");
	add_item("ammo", "Deep Pockets", 5, 500, 8, 10, "reserve ammo");
	add_item("regen", "Regeneration", 5, 700, 12, 1, "health per 2 s while hurt");
	add_item("resist", "Toughness", 5, 900, 18, 3, "damage taken");
	add_item("crit", "Critical Strike", 5, 1000, 25, 4, "chance of double damage");
	add_item("reload", "Quick Hands", 1, 6000, 15, 0, "reloads take half the time");
}

add_item(id, name, maxlevel, cost, unlock, pow, desc)
{
	i = spawnStruct();
	i.id = id;
	i.name = name;
	i.maxlevel = maxlevel;
	i.cost = createdvar("btd_su_cost_" + id, cost, 0, 100000000, "int");
	i.unlock = createdvar("btd_su_unlock_" + id, unlock, 0, 100, "int");
	i.pow = pow;
	if(maxlevel > 1)
		i.pow = createdvar("btd_su_pow_" + id, pow, 0, 100, "int");
	i.desc = desc;
	level.btd_su_items[level.btd_su_items.size] = i;
}

find(id)
{
	for(i = 0; i < level.btd_su_items.size; i++)
	{
		if(level.btd_su_items[i].id == id)
			return level.btd_su_items[i];
	}
	return undefined;
}

// Level of an upgrade the player owns (0 when off or no player file).
lvl(id)
{
	if(!level.btd_su || !isDefined(self.btd_data))
		return 0;
	n = self get_int("upg_" + id);
	it = find(id);
	if(isDefined(it) && n > it.maxlevel)
		n = it.maxlevel;
	return n;
}

// Percent per level times level, for the percent upgrades.
pct(id)
{
	it = find(id);
	if(!isDefined(it))
		return 0;
	return self lvl(id) * it.pow;
}

//================================================================================================
// Effects (called from _abilities.gsc, _hardcore.gsc and below)
//================================================================================================

// _abilities::update_speed: multiplier on the base move speed.
speed_mult()
{
	return (100 + self pct("speed")) / 100.0;
}

// _abilities::bonus_damage: percent added to a hit on a zombie (Firepower, and Critical Strike
// doubles the hit now and then).
hit_bonus_pct()
{
	p = self pct("dmg");
	chance = self pct("crit");
	if(chance > 0 && randomInt(100) < chance)
		p += 100;
	return p;
}

// _abilities::incoming_damage: percent of the damage that still gets through.
resist_mult_pct()
{
	r = self pct("resist");
	if(r > 90)
		r = 90;
	return 100 - r;
}

// _hardcore::give_ammo: after a refill, add the Deep Pockets bonus to the reserve.
extra_ammo(weapon)
{
	p = self pct("ammo");
	if(p <= 0)
		return;
	if(isSubStr(weapon, "grenade") || isSubStr(weapon, "flash") || isSubStr(weapon, "smoke"))
		return;
	stock = self getWeaponAmmoStock(weapon);
	self setWeaponAmmoStock(weapon, int(stock * (100 + p) / 100));
}

// Threaded from _abilities::player_init (every server): Quick Hands at every spawn and Regeneration.
player_init()
{
	self endon("disconnect");
	self thread regen_loop();
	while(1)
	{
		self waittill("spawned_player");
		wait 0.1;	// after the class loadout clears the perks
		if(self lvl("reload") >= 1)
			self setPerk("specialty_fastreload");
	}
}

regen_loop()
{
	self endon("disconnect");
	while(1)
	{
		wait 2;
		if(self.sessionstate != "playing" || btd_lobby\_common::is_lobby())
			continue;
		n = self pct("regen");
		if(n > 0 && self.health < self.maxhealth)
			self btd_lobby\_abilities::heal(n);
	}
}

//================================================================================================
// Menu (btd_shop_items, driven from the upgrade bench)
//================================================================================================

// The screen lists the Training upgrades, then the universal abilities (_universal.gsc), 8 rows
// per page.
entries()
{
	list = [];
	if(level.btd_su)
	{
		for(i = 0; i < level.btd_su_items.size; i++)
			list[list.size] = level.btd_su_items[i];
	}
	if(level.btd_ua)
	{
		for(i = 0; i < level.btd_ua_items.size; i++)
			list[list.size] = level.btd_ua_items[i];
	}
	return list;
}

// Opens the list in the btd_shop_items menu (the 32 menu limit leaves no room for a new menu).
open_menu()
{
	if(!level.btd_su && !level.btd_ua)
	{
		self iPrintLnBold("Training is off on this server");
		return;
	}
	if(!isDefined(self.btd_data) || !self.btd_persist)
	{
		self iPrintLnBold("^1Your GUID is missing, upgrades can't be saved.");
		return;
	}
	self.btd_shop_cat = "training";
	self.btd_tr_page = 0;
	self show_page();
}

// Responses of btd_shop_items while self.btd_shop_cat is "training" (called from _shop.gsc).
on_response(response)
{
	if(response == "back")
	{
		self closeMenu();
		self.btd_shop_cat = "";
		self btd_lobby\_lobby::open_upgrade_menu();
	}
	else if(response == "prev")
	{
		if(self.btd_tr_page > 0)
			self.btd_tr_page--;
		self show_page();
	}
	else if(response == "next")
	{
		self.btd_tr_page++;	// show_page keeps it in range
		self show_page();
	}
	else if(response.size > 4 && getSubStr(response, 0, 4) == "item")
	{
		list = self entries();
		n = self.btd_tr_page * 8 + int(getSubStr(response, 4));
		if(n >= 0 && n < list.size && btd_lobby\_common::is_lobby())
		{
			if(isDefined(list[n].ua))
				self btd_lobby\_universal::buy(list[n]);
			else
				self buy(list[n]);
		}
		self show_page();
	}
}

price(it, current)
{
	return self btd_lobby\_abilities::upgrade_price(it.cost * (current + 1));
}

effect_text(it, n)
{
	if(it.id == "reload")
		return it.desc;
	if(it.id == "regen")
		return "+" + (n * it.pow) + " " + it.desc;
	if(it.id == "resist")
		return "-" + (n * it.pow) + "% " + it.desc;
	return "+" + (n * it.pow) + "% " + it.desc;
}

row_text(it)
{
	n = self lvl(it.id);
	head = it.name + " " + n + "/" + it.maxlevel;
	if(n >= it.maxlevel)
		return "^2" + head + " (max): ^7" + self effect_text(it, n);
	if(self btd_lobby\_progress::get_level() < it.unlock)
		return "^1" + head + ": unlocks at level " + it.unlock;
	cost = btd_lobby\_progress::format_currency(self price(it, n));
	if(it.maxlevel == 1)
		return head + ": buy " + cost + "  ^7" + it.desc;
	return head + ": next " + cost + "  ^7" + self effect_text(it, n + 1);
}

show_page()
{
	list = self entries();
	pages = int((list.size + 7) / 8);
	if(self.btd_tr_page >= pages)
		self.btd_tr_page = pages - 1;
	if(self.btd_tr_page < 0)
		self.btd_tr_page = 0;
	title = "Training";
	if(self.btd_tr_page > 0 || pages > 1)
		title = "Training and Skills, page " + (self.btd_tr_page + 1) + "/" + pages;
	self setClientDvar("ui_btd_shop_title", title);
	self setClientDvar("ui_btd_shop_info", "Currency " + btd_lobby\_progress::format_currency(self btd_lobby\_progress::get_currency()) + "    permanent, saved with your profile");
	prev = 0;
	next = 0;
	if(self.btd_tr_page > 0)
		prev = 1;
	if(self.btd_tr_page < pages - 1)
		next = 1;
	self setClientDvar("ui_btd_shop_prev", prev);
	self setClientDvar("ui_btd_shop_next", next);
	for(i = 0; i < 8; i++)
	{
		text = "";
		n = self.btd_tr_page * 8 + i;
		if(n < list.size)
		{
			if(isDefined(list[n].ua))
				text = self btd_lobby\_universal::row_text(list[n]);
			else
				text = self row_text(list[n]);
		}
		self setClientDvar("ui_btd_shop" + i, text);
	}
	self openMenu(game["menu_btd_shop_items"]);
}

buy(it)
{
	if(!level.btd_su)
		return;
	if(!self.btd_persist)
	{
		self iPrintLnBold("^1Your GUID is missing, nothing can be saved.");
		return;
	}
	if(self btd_lobby\_progress::get_level() < it.unlock)
	{
		self iPrintLnBold("^1" + it.name + " ^7unlocks at level ^3" + it.unlock);
		return;
	}
	current = self lvl(it.id);
	if(current >= it.maxlevel)
	{
		self iPrintLnBold(it.name + " ^7is already at max level.");
		return;
	}
	cost = self price(it, current);
	if(self btd_lobby\_progress::get_currency() < cost)
	{
		self iPrintLnBold("^1Not enough currency. ^7" + it.name + " costs " + btd_lobby\_progress::format_currency(cost) + ".");
		return;
	}

	// Same save as the payment; roll back if it fails, so nobody pays for something not saved.
	self set_value("upg_" + it.id, current + 1);
	if(!self btd_lobby\_progress::spend_currency(cost))
	{
		self set_value("upg_" + it.id, current);
		self iPrintLnBold("^1Saving failed, nothing was bought.");
		return;
	}
	if(it.maxlevel == 1)
		self iPrintLnBold("^2" + it.name + " bought: ^7" + it.desc);
	else
		self iPrintLnBold("^2" + it.name + " level " + (current + 1) + ": ^7" + self effect_text(it, current + 1));
	self btd_lobby\_lobby::update_upgrade_dvars();
}
