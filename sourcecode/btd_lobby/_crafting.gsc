//================================================================================================
// File Name  : _crafting.gsc
// File Info  : Salvage and crafting at the upgrade bench (button "Crafting").
//
//   Salvage   an unlocked weapon that is not equipped is taken apart for materials. The weapon
//             leaves the player's "owned" list (buying it again costs the full price).
//   Craft     materials are spent on the next level of an upgrade (Armor, Bounty, ...) or on a
//             weapon from the trader's table. Weapons listed in btd_craft_only are not sold at
//             the trader any more and can only be crafted ("rare weapons").
//
// Materials: scrap, energy cells, rare parts. They only come from salvaging, they are never
// dropped by zombies. Kept in the player file as mat_scrap, mat_cells, mat_parts.
//
// Menu: no new menu. It reuses btd_shop_items (like _cosmetics.gsc), so the 32 menu limit and the
// config strings are untouched. No new precacheString/precacheShader/precacheModel either; every
// text goes through setClientDvar (ui_btd_shop0..7) and iPrintLn.
//
// Servers: crafting only exists in the safe zone (the bench is there), which is the one server a
// player is on, so the "one server writes the player file" rule holds. Match servers load and
// save the mat_* keys unchanged with the rest of the file.
//
// Anti exploit:
//   * Salvage pays at most btd_salvage_pct (default 40, never above 90) percent of the weapon's
//     trader price in material value (btd_mat_value_*), so buy -> salvage always loses.
//   * A weapon that has a craft recipe returns at most btd_salvage_pct of that recipe, so
//     craft -> salvage loses too.
//   * Equipped weapons (ld_main, ld_main2, ld_pistol) can't be salvaged, the loadout stays as is.
//   * Salvage needs a second click within 10 seconds, and every change is saved in one write
//     and rolled back when the save fails.
//   * Crafting never equips anything, and a weapon the player already owns can't be crafted.
//
// Dvars (btd_lobby.cfg, section "Crafting and salvage"):
//   btd_craft                0 = off, the button says so
//   btd_salvage_pct          percent of the price paid back as material value (40)
//   btd_mat_value_scrap/_cells/_parts   currency value of one material (15 / 75 / 300, 3x the old values so materials per weapon stay the same)
//   btd_salvage_mid_price, btd_salvage_high_price   price tiers (4500 / 7500)
//   btd_salvage_split_low/_mid/_high    percent of the value paid as "scrap cells parts"
//   btd_craft_only           weapon files only craftable, e.g. "barrett_mp,rpg_mp" ("")
//   btd_recipe0..btd_recipe23   "weapon <weapon file> <scrap> <cells> <parts>" or
//                            "upgrade <upgrade id> <scrap> <cells> <parts>" (cost x next level);
//                            "off" removes a default recipe
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

setup()
{
	level.btd_craft = createdvar("btd_craft", 1, 0, 1, "int");
	level.btd_salvage_pct = createdvar("btd_salvage_pct", 40, 1, 90, "int");
	level.btd_salvage_mid = createdvar("btd_salvage_mid_price", 4500, 1, 100000000, "int");
	level.btd_salvage_high = createdvar("btd_salvage_high_price", 7500, 1, 100000000, "int");

	level.btd_mats = [];
	level.btd_mats[0] = "scrap";
	level.btd_mats[1] = "cells";
	level.btd_mats[2] = "parts";

	level.btd_mat_name = [];
	level.btd_mat_name["scrap"] = "scrap";
	level.btd_mat_name["cells"] = "energy cells";
	level.btd_mat_name["parts"] = "rare parts";

	level.btd_mat_short = [];
	level.btd_mat_short["scrap"] = "S";
	level.btd_mat_short["cells"] = "C";
	level.btd_mat_short["parts"] = "P";

	level.btd_mat_value = [];
	level.btd_mat_value["scrap"] = createdvar("btd_mat_value_scrap", 15, 1, 1000000, "int");
	level.btd_mat_value["cells"] = createdvar("btd_mat_value_cells", 75, 1, 1000000, "int");
	level.btd_mat_value["parts"] = createdvar("btd_mat_value_parts", 300, 1, 1000000, "int");

	level.btd_salvage_split = [];
	level.btd_salvage_split["low"] = parse_split(createdvar("btd_salvage_split_low", "100 0 0", 0, 0, "string"));
	level.btd_salvage_split["mid"] = parse_split(createdvar("btd_salvage_split_mid", "70 30 0", 0, 0, "string"));
	level.btd_salvage_split["high"] = parse_split(createdvar("btd_salvage_split_high", "50 30 20", 0, 0, "string"));

	level.btd_craft_only = strTok(createdvar("btd_craft_only", "", 0, 0, "string"), ", ");

	define_recipes();
}

parse_split(str)
{
	parts = strTok(str, " ");
	split = [];
	total = 0;
	for(i = 0; i < 3; i++)
	{
		v = 0;
		if(i < parts.size)
			v = int(parts[i]);
		if(v < 0)
			v = 0;
		split[i] = v;
		total += v;
	}
	if(total > 100)
	{
		// More than 100% would pay more than the salvage value: scrap only.
		split[0] = 100;
		split[1] = 0;
		split[2] = 0;
	}
	return split;
}

//================================================================================================
// Recipes
//================================================================================================

define_recipes()
{
	level.btd_recipes = [];
	defaults = [];
	defaults[0] = "upgrade armor 30 3 0";
	defaults[1] = "upgrade cash 40 4 1";
	defaults[2] = "weapon deserteaglegold_mp 220 20 2";
	defaults[3] = "weapon rpg_mp 240 24 3";
	defaults[4] = "weapon barrett_mp 260 26 3";
	defaults[5] = "weapon stormbreakerrailgun_mp 280 28 4";
	defaults[6] = "weapon longshotamr_mp 300 30 4";
	defaults[7] = "weapon handcannonrevolver_mp 320 32 5";

	for(i = 0; i < 24; i++)
	{
		def = "";
		if(i < defaults.size)
			def = defaults[i];
		str = createdvar("btd_recipe" + i, def, 0, 0, "string");
		if(str == "" || str == "off")
			continue;

		parts = strTok(str, " ");
		if(parts.size < 5)
		{
			println("^3BTD crafting: bad recipe btd_recipe" + i + ": " + str);
			continue;
		}
		if(parts[0] != "weapon" && parts[0] != "upgrade")
		{
			println("^3BTD crafting: bad recipe type in btd_recipe" + i + ": " + str);
			continue;
		}

		r = spawnStruct();
		r.type = parts[0];
		r.target = parts[1];
		r.cost = [];
		for(m = 0; m < 3; m++)
		{
			c = int(parts[2 + m]);
			if(c < 0)
				c = 0;
			r.cost[level.btd_mats[m]] = c;
		}
		level.btd_recipes[level.btd_recipes.size] = r;
	}
}

// The recipe for a weapon file, or undefined.
weapon_recipe(weapon)
{
	for(i = 0; i < level.btd_recipes.size; i++)
	{
		if(level.btd_recipes[i].type == "weapon" && level.btd_recipes[i].target == weapon)
			return level.btd_recipes[i];
	}
	return undefined;
}

// True for a weapon the trader does not sell (btd_craft_only), unless the player already has it.
is_craft_only(weapon)
{
	if(!isDefined(level.btd_craft_only) || !isDefined(level.btd_craft) || !level.btd_craft)
		return false;
	for(i = 0; i < level.btd_craft_only.size; i++)
	{
		if(level.btd_craft_only[i] == weapon)
			return true;
	}
	return false;
}

// What the trader shows this player: craft only weapons are hidden until owned.
hidden_in_shop(w)
{
	if(!self btd_lobby\_progress::has_levels())
		return false;
	return (is_craft_only(w.weapon) && !self btd_menus\buy_menu\_shop::is_owned(w.weapon));
}

//================================================================================================
// Materials in the player file
//================================================================================================

get_mat(mat)
{
	return self get_int("mat_" + mat);
}

mats_text()
{
	return "You have: " + self get_mat("scrap") + " S   " + self get_mat("cells") + " C   " + self get_mat("parts") + " P";
}

// "90S 10C 1P", only the materials that are not 0.
cost_text(amounts)
{
	text = "";
	for(i = 0; i < level.btd_mats.size; i++)
	{
		m = level.btd_mats[i];
		if(amounts[m] > 0)
		{
			if(text != "")
				text += " ";
			text += amounts[m] + level.btd_mat_short[m];
		}
	}
	if(text == "")
		text = "nothing";
	return text;
}

total_value(amounts)
{
	total = 0;
	for(i = 0; i < level.btd_mats.size; i++)
		total += amounts[level.btd_mats[i]] * level.btd_mat_value[level.btd_mats[i]];
	return total;
}

can_afford(cost, mult)
{
	for(i = 0; i < level.btd_mats.size; i++)
	{
		m = level.btd_mats[i];
		if(self get_mat(m) < cost[m] * mult)
			return false;
	}
	return true;
}

//================================================================================================
// Salvage value
//================================================================================================

// Materials a weapon gives. From its trader price, and when it has a recipe also from that recipe;
// the one worth less is used, so neither buy -> salvage nor craft -> salvage can profit.
salvage_yield(w)
{
	budget = int(w.price * level.btd_salvage_pct / 100);

	tier = "low";
	if(w.price >= level.btd_salvage_high)
		tier = "high";
	else if(w.price >= level.btd_salvage_mid)
		tier = "mid";

	y = [];
	for(i = 0; i < level.btd_mats.size; i++)
	{
		m = level.btd_mats[i];
		share = level.btd_salvage_split[tier][i];
		y[m] = int(budget * share / 100 / level.btd_mat_value[m]);
	}
	if(total_value(y) > budget)
	{
		y["scrap"] = int(budget / level.btd_mat_value["scrap"]);
		y["cells"] = 0;
		y["parts"] = 0;
	}

	r = weapon_recipe(w.weapon);
	if(isDefined(r))
	{
		ry = [];
		for(i = 0; i < level.btd_mats.size; i++)
		{
			m = level.btd_mats[i];
			ry[m] = int(r.cost[m] * level.btd_salvage_pct / 100);
		}
		if(total_value(ry) < total_value(y))
			y = ry;
	}
	return y;
}

//================================================================================================
// Menu (btd_shop_items, driven from the upgrade bench)
//================================================================================================

open_menu()
{
	if(!isDefined(level.btd_craft) || !level.btd_craft)
	{
		self iPrintLnBold("Crafting is off on this server");
		return;
	}
	if(!isDefined(self.btd_data) || !self.btd_persist)
	{
		self iPrintLnBold("^1Your GUID is missing, crafting can't be saved.");
		return;
	}

	self.btd_shop_cat = "craft";
	self.btd_cr_mode = "";
	self.btd_cr_page = 0;
	self.btd_cr_pending = undefined;
	self show_page();
}

// Weapons that can be listed for salvage: unlocked ones in shop order, equipped ones included
// (greyed out and refused when clicked).
salvage_list()
{
	list = [];
	owned = strTok(self get_str("owned"), ",");
	for(i = 0; i < level.btd_weapons.size; i++)
	{
		w = level.btd_weapons[i];
		found = false;
		for(j = 0; j < owned.size; j++)
		{
			if(owned[j] == w.weapon)
				found = true;
		}
		if(found || self is_equipped_weapon(w.weapon))
			list[list.size] = w;
	}
	return list;
}

is_equipped_weapon(weapon)
{
	return (weapon != "" && (weapon == self get_str("ld_main") || weapon == self get_str("ld_main2") || weapon == self get_str("ld_pistol")));
}

craft_list()
{
	list = [];
	for(i = 0; i < level.btd_recipes.size; i++)
	{
		r = level.btd_recipes[i];
		if(r.type == "weapon" && !isDefined(btd_menus\buy_menu\_shop::find_weapon(r.target)))
			continue;	// e.g. class weapons are off on this server
		if(r.type == "upgrade" && !isDefined(btd_lobby\_lobby::get_upgrade(r.target)))
			continue;
		list[list.size] = r;
	}
	return list;
}

show_page()
{
	page_size = 8;
	self.btd_cr_slots = [];
	title = "Crafting";
	pages = 1;

	if(self.btd_cr_mode == "")
	{
		self.btd_cr_slots[0] = "salvage";
		self.btd_cr_slots[1] = "craft";
		for(i = 0; i < page_size; i++)
			self setClientDvar("ui_btd_shop" + i, "");
		self setClientDvar("ui_btd_shop0", "Salvage weapons");
		self setClientDvar("ui_btd_shop1", "Craft upgrades and weapons");
		self setClientDvar("ui_btd_shop2", "^8S scrap, C energy cells, P rare parts");
	}
	else
	{
		if(self.btd_cr_mode == "salvage")
		{
			list = self salvage_list();
			title = "Salvage";
		}
		else
		{
			list = self craft_list();
			title = "Craft";
		}

		pages = int((list.size + page_size - 1) / page_size);
		if(pages < 1)
			pages = 1;
		if(self.btd_cr_page >= pages)
			self.btd_cr_page = pages - 1;
		if(self.btd_cr_page < 0)
			self.btd_cr_page = 0;

		for(i = 0; i < page_size; i++)
		{
			index = self.btd_cr_page * page_size + i;
			text = "";
			if(index < list.size)
			{
				self.btd_cr_slots[i] = list[index];
				if(self.btd_cr_mode == "salvage")
					text = self salvage_text(list[index]);
				else
					text = self craft_text(list[index]);
			}
			self setClientDvar("ui_btd_shop" + i, text);
		}
		if(list.size == 0 && self.btd_cr_mode == "salvage")
			self setClientDvar("ui_btd_shop0", "^1No unlocked weapons to salvage");
		if(list.size == 0 && self.btd_cr_mode == "craft")
			self setClientDvar("ui_btd_shop0", "^1No recipes on this server");
		if(pages > 1)
			title = title + "  " + (self.btd_cr_page + 1) + "/" + pages;
	}

	self setClientDvar("ui_btd_shop_title", title);
	self setClientDvar("ui_btd_shop_info", self mats_text());
	self setClientDvar("ui_btd_shop_prev", (self.btd_cr_page > 0));
	self setClientDvar("ui_btd_shop_next", (self.btd_cr_mode != "" && self.btd_cr_page < pages - 1));
	self openMenu(game["menu_btd_shop_items"]);
}

salvage_text(w)
{
	if(self is_equipped_weapon(w.weapon))
		return "^8" + w.name + "  (equipped)";
	text = w.name + "  ^2" + cost_text(self salvage_yield(w));
	if(isDefined(self.btd_cr_pending) && self.btd_cr_pending == w.weapon && getTime() < self.btd_cr_pending_until)
		text = "^1Click again: ^7" + w.name + "  ^2" + cost_text(self salvage_yield(w));
	return text;
}

craft_text(r)
{
	if(r.type == "weapon")
	{
		w = btd_menus\buy_menu\_shop::find_weapon(r.target);
		if(self btd_menus\buy_menu\_shop::is_owned(w.weapon))
			return w.name + "  ^2OWNED";
		if(!self btd_lobby\_classes::can_use(w))
			return "^5" + w.name + "  (" + btd_lobby\_classes::class_name(w.class) + " only)";
		if(self btd_lobby\_progress::get_level() < w.unlock)
			return "^1" + w.name + "  (Level " + w.unlock + ")";
		return w.name + "  " + self cost_color(r.cost, 1) + cost_text(r.cost);
	}

	u = btd_lobby\_lobby::get_upgrade(r.target);
	current = self get_int("upg_" + u.id);
	if(current >= u.maxlevel)
		return u.name + "  ^2level " + current + " (max)";
	if(self btd_lobby\_progress::get_level() < u.unlock)
		return "^1" + u.name + "  (Level " + u.unlock + ")";
	if(self btd_lobby\_progress::get_prestige() < u.prestige)
		return "^1" + u.name + "  (Prestige " + u.prestige + ")";
	nextlvl = current + 1;
	return u.name + " " + nextlvl + "  " + self cost_color(r.cost, nextlvl) + cost_text(scaled_cost(r.cost, nextlvl));
}

cost_color(cost, mult)
{
	if(self can_afford(cost, mult))
		return "^2";
	return "^1";
}

scaled_cost(cost, mult)
{
	c = [];
	for(i = 0; i < level.btd_mats.size; i++)
		c[level.btd_mats[i]] = cost[level.btd_mats[i]] * mult;
	return c;
}

// Responses of btd_shop_items while self.btd_shop_cat is "craft" (called from _shop.gsc).
on_response(response)
{
	if(response == "next")
	{
		self.btd_cr_page++;
		self show_page();
	}
	else if(response == "prev")
	{
		self.btd_cr_page--;
		self show_page();
	}
	else if(response == "back")
	{
		self closeMenu();
		self.btd_cr_pending = undefined;
		if(self.btd_cr_mode != "")
		{
			self.btd_cr_mode = "";
			self.btd_cr_page = 0;
			self show_page();
		}
		else
		{
			self.btd_shop_cat = "";
			self btd_lobby\_lobby::open_upgrade_menu();
		}
	}
	else if(response.size > 4 && getSubStr(response, 0, 4) == "item")
	{
		slot = int(getSubStr(response, 4));
		if(!isDefined(self.btd_cr_slots) || !isDefined(self.btd_cr_slots[slot]))
			return;

		if(self.btd_cr_mode == "")
		{
			self.btd_cr_mode = self.btd_cr_slots[slot];
			self.btd_cr_page = 0;
			self show_page();
			return;
		}

		if(self.btd_cr_mode == "salvage")
			self salvage(self.btd_cr_slots[slot]);
		else
			self craft(self.btd_cr_slots[slot]);
		self show_page();
	}
}

//================================================================================================
// Salvage and craft
//================================================================================================

// Owned list without the weapon.
owned_without(weapon)
{
	list = strTok(self get_str("owned"), ",");
	out = "";
	for(i = 0; i < list.size; i++)
	{
		if(list[i] == weapon)
			continue;
		if(out != "")
			out += ",";
		out += list[i];
	}
	return out;
}

salvage(w)
{
	if(!isDefined(self.btd_data) || !self.btd_persist || !btd_lobby\_common::is_lobby())
		return;

	if(self is_equipped_weapon(w.weapon))
	{
		self iPrintLnBold("^1" + w.name + " ^7is equipped. Equip another weapon first (My weapons).");
		self playLocalSound("error_btd");
		return;
	}

	y = self salvage_yield(w);
	if(total_value(y) <= 0)
	{
		self iPrintLnBold("^1" + w.name + " ^7is worth no materials");
		self playLocalSound("error_btd");
		return;
	}

	now = getTime();
	if(!isDefined(self.btd_cr_pending) || self.btd_cr_pending != w.weapon || now > self.btd_cr_pending_until)
	{
		self.btd_cr_pending = w.weapon;
		self.btd_cr_pending_until = now + 10000;
		self iPrintLnBold("^3Salvage " + w.name + "? ^7You get " + cost_text(y) + ". Buying it again costs " + btd_lobby\_progress::format_currency(w.price) + ".");
		self iPrintLn("Click it again within 10 seconds to confirm.");
		return;
	}
	self.btd_cr_pending = undefined;

	// Removed and paid in the same save, rolled back when saving fails.
	old_owned = self get_str("owned");
	old = [];
	for(i = 0; i < level.btd_mats.size; i++)
	{
		m = level.btd_mats[i];
		old[m] = self get_str("mat_" + m);
		self set_value("mat_" + m, self get_mat(m) + y[m]);
	}
	self set_value("owned", self owned_without(w.weapon));
	if(!self save_player())
	{
		self set_value("owned", old_owned);
		for(i = 0; i < level.btd_mats.size; i++)
			self set_value("mat_" + level.btd_mats[i], old[level.btd_mats[i]]);
		self iPrintLnBold("^1Saving failed, nothing was salvaged.");
		self playLocalSound("error_btd");
		return;
	}

	if(self hasWeapon(w.weapon))
		self takeWeapon(w.weapon);
	self playLocalSound("mouse_click");
	self iPrintLn("Salvaged ^3" + w.name + "^7: ^2" + cost_text(y));
	logPrint("BTD craft: " + self.name + " salvaged " + w.weapon + " for " + cost_text(y) + "\n");
}

craft(r)
{
	if(!isDefined(self.btd_data) || !self.btd_persist || !btd_lobby\_common::is_lobby())
		return;

	if(r.type == "weapon")
		self craft_weapon(r);
	else
		self craft_upgrade(r);
}

// Takes the materials in memory and returns the old values; the caller saves and calls
// restore_materials() when that fails.
pay_materials(cost, mult)
{
	old = [];
	for(i = 0; i < level.btd_mats.size; i++)
	{
		m = level.btd_mats[i];
		old[m] = self get_str("mat_" + m);
		self set_value("mat_" + m, self get_mat(m) - cost[m] * mult);
	}
	return old;
}

restore_materials(old)
{
	for(i = 0; i < level.btd_mats.size; i++)
		self set_value("mat_" + level.btd_mats[i], old[level.btd_mats[i]]);
}

craft_weapon(r)
{
	w = btd_menus\buy_menu\_shop::find_weapon(r.target);
	if(!isDefined(w))
		return;

	if(self btd_menus\buy_menu\_shop::is_owned(w.weapon))
	{
		self iPrintLn("You already own the ^3" + w.name);
		return;
	}
	if(!self btd_lobby\_classes::can_use(w))
	{
		self btd_menus\buy_menu\_shop::class_refusal(w);
		return;
	}
	if(self btd_lobby\_progress::get_level() < w.unlock)
	{
		self iPrintLnBold("^1" + w.name + " ^7unlocks at level ^3" + w.unlock);
		self playLocalSound("error_btd");
		return;
	}
	if(!self can_afford(r.cost, 1))
	{
		self iPrintLnBold("^1Not enough materials. ^7" + w.name + " needs " + cost_text(r.cost));
		self playLocalSound("error_btd");
		return;
	}

	old_owned = self get_str("owned");
	old = self pay_materials(r.cost, 1);
	if(old_owned == "")
		self set_value("owned", w.weapon);
	else
		self set_value("owned", old_owned + "," + w.weapon);
	if(!self save_player())
	{
		self set_value("owned", old_owned);
		self restore_materials(old);
		self iPrintLnBold("^1Saving failed, nothing was crafted.");
		self playLocalSound("error_btd");
		return;
	}

	self playLocalSound("kaching");
	self iPrintLnBold("^2Crafted ^3" + w.name);
	self iPrintLn("It is unlocked. Equip it under My weapons at the bench.");
	logPrint("BTD craft: " + self.name + " crafted " + w.weapon + "\n");
}

craft_upgrade(r)
{
	u = btd_lobby\_lobby::get_upgrade(r.target);
	if(!isDefined(u))
		return;

	current = self get_int("upg_" + u.id);
	if(current >= u.maxlevel)
	{
		self iPrintLnBold(u.name + " ^7is already at max level.");
		return;
	}
	if(self btd_lobby\_progress::get_level() < u.unlock)
	{
		self iPrintLnBold("^1" + u.name + " ^7unlocks at level ^3" + u.unlock);
		self playLocalSound("error_btd");
		return;
	}
	if(self btd_lobby\_progress::get_prestige() < u.prestige)
	{
		self iPrintLnBold("^1" + u.name + " ^7needs prestige rank ^3" + u.prestige);
		self playLocalSound("error_btd");
		return;
	}

	nextlvl = current + 1;
	if(!self can_afford(r.cost, nextlvl))
	{
		self iPrintLnBold("^1Not enough materials. ^7" + u.name + " " + nextlvl + " needs " + cost_text(scaled_cost(r.cost, nextlvl)));
		self playLocalSound("error_btd");
		return;
	}

	old = self pay_materials(r.cost, nextlvl);
	self set_value("upg_" + u.id, nextlvl);
	if(!self save_player())
	{
		self set_value("upg_" + u.id, current);
		self restore_materials(old);
		self iPrintLnBold("^1Saving failed, nothing was crafted.");
		self playLocalSound("error_btd");
		return;
	}

	self playLocalSound("kaching");
	if(u.maxlevel == 1)
		self iPrintLnBold("^2Crafted " + u.name + ": ^7" + u.bought_msg);
	else
		self iPrintLnBold("^2" + u.name + " crafted to level " + nextlvl + ".");
	logPrint("BTD craft: " + self.name + " crafted " + u.id + " level " + nextlvl + "\n");
	self btd_lobby\_lobby::update_upgrade_dvars();
}
