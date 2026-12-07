//================================================================================================
// File Name  : _classes.gsc
// File Info  : Classes. A player picks one class in the safe zone (upgrade
//              bench, "Class"); it is saved in the player's file as "class" and read again on
//              game servers, so it follows the player into matches.
//
//              Some weapons in _weapon_table.gsc belong to one class (add_class): only that
//              class can buy, equip, pick up or start a match with them. Everything else
//              stays open to everyone. Owned class weapons stay owned when the player switches
//              class; they come back when the player switches back.
//
//              Like levels, classes only exist on lobby and game servers. On a normal server
//              (btd_server_role "") every weapon is open to everyone.
//
//              Every class can be picked from level 1; its abilities (btd_lobby\_abilities.gsc)
//              unlock one by one with the player's level.
//
// Dvars: btd_class_change_cost   currency to switch class in the safe zone (0 = free)
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

setup()
{
	level.btd_class_change_cost = createdvar("btd_class_change_cost", 0, 0, 1000000, "int");

	// Player model: one of the ten stock CoD4 soldier bodies, "team" and "type" pick it from
	// game["allies_model"] / game["axis_model"] (set up and precached by _teams.gsc, so no new
	// assets). The allies set is the survivors' own soldier type of the map, the axis set gives
	// the other five looks.
	level.btd_classes = [];
	add("soldier", "Soldier", 1, "All-rounder: red dot assault rifles", "allies", "ASSAULT");
	add("medic", "Medic", 1, "Support: silenced SMGs and pistol", "allies", "SUPPORT");
	add("scout", "Scout", 1, "Fast: light SMGs and carbines", "allies", "SPECOPS");
	add("assassin", "Assassin", 1, "Stealth: silenced pistols and SMGs", "axis", "SPECOPS");
	add("sniper", "Sniper", 1, "Long range: heavy and semi-auto rifles", "allies", "SNIPER");
	add("engineer", "Engineer", 1, "Builder: tools and industrial SMGs", "allies", "RECON");
	add("demolisher", "Demolisher", 1, "Explosives: launchers and grenade guns", "axis", "RECON");
	add("tank", "Tank", 1, "Close range: heavy shotguns", "axis", "SUPPORT");
	add("gunner", "Gunner", 1, "Suppression: heavy machine guns", "axis", "ASSAULT");
	add("shock", "Shock", 1, "Energy: electric weapons", "axis", "SNIPER");
}

add(id, name, unlock, desc, model_team, model_type)
{
	c = spawnStruct();
	c.id = id;
	c.name = name;
	c.unlock = unlock;
	c.desc = desc;
	c.model_team = model_team;
	c.model_type = model_type;
	level.btd_classes[level.btd_classes.size] = c;
}

find_class(id)
{
	if(!isDefined(level.btd_classes) || !isDefined(id) || id == "")
		return undefined;
	for(i = 0; i < level.btd_classes.size; i++)
	{
		if(level.btd_classes[i].id == id)
			return level.btd_classes[i];
	}
	return undefined;
}

class_name(id)
{
	c = find_class(id);
	if(!isDefined(c))
		return "None";
	return c.name;
}

// The player's class id, "" when none is picked or the server has no levels.
get_class()
{
	if(!self btd_lobby\_progress::has_levels())
		return "";
	if(isDefined(self.btd_class_swap) && isDefined(find_class(self.btd_class_swap)))
		return self.btd_class_swap;	// Prestige 8: Class Swap, until the match ends (not saved)
	id = self get_str("class");
	if(!isDefined(find_class(id)))
		return "";
	return id;
}

// Gives the player the model of their class (or of btd_preview_class, set by the class viewer in
// _showcase.gsc). Returns false when there is none, so the caller keeps the stock model by weapon.
// The caller detaches the old model (detachAll) first. Needs the model sets from _teams.gsc.
apply_model()
{
	// A bought skin (btd_lobby\_cosmetics.gsc) wins over the class model, except in the class preview.
	if(!isDefined(self.btd_preview_class) && self btd_lobby\_cosmetics::apply_skin())
		return true;

	id = "";
	if(isDefined(self.btd_preview_class))
		id = self.btd_preview_class;
	else
		id = self get_class();

	c = find_class(id);
	if(!isDefined(c))
		return false;
	if(!isDefined(game[c.model_team + "_model"]) || !isDefined(game[c.model_team + "_model"][c.model_type]))
		return false;

	[[game[c.model_team + "_model"][c.model_type]]]();
	return true;
}

// Puts the class model on a player who is alive right now (after picking a class).
refresh_model()
{
	if(!isAlive(self) || self.sessionstate != "playing")
		return;
	self detachAll();
	if(!self apply_model())
		self maps\mp\gametypes\_teams::playerModelForWeapon(self.pers["primaryWeapon"]);
}

// True if the player may buy, hold and spawn with this shop weapon (a _weapon_table entry).
can_use(w)
{
	if(!isDefined(w) || !isDefined(w.class) || w.class == "")
		return true;
	if(!self btd_lobby\_progress::has_levels())
		return true;
	return (self get_class() == w.class);
}

//================================================================================================
// Safe zone menu (btd_class.menu): one button per class, text from ui_btd_class0..9
//================================================================================================

open_menu()
{
	self closeMenu();
	self update_menu_dvars();
	self openMenu(game["menu_btd_class"]);
}

update_menu_dvars()
{
	lvl = self btd_lobby\_progress::get_level();
	current = self get_class();

	for(i = 0; i < level.btd_classes.size; i++)
	{
		c = level.btd_classes[i];
		if(c.id == current)
			text = "^3" + c.name + "  (current)";
		else if(lvl >= c.unlock)
			text = c.name + "  ^2available";
		else
			text = "^1" + c.name + "  (Level " + c.unlock + ")";
		self setClientDvar("ui_btd_class" + i, text);
	}

	info = "Level " + lvl + "    Class: " + class_name(current);
	if(level.btd_class_change_cost > 0)
		info = info + "    Switch: " + btd_lobby\_progress::format_currency(level.btd_class_change_cost);
	self setClientDvar("ui_btd_class_info", info);

	desc = "Pick a class to unlock its weapons at the trader";
	c = find_class(current);
	if(isDefined(c))
		desc = c.name + ": " + c.desc;
	self setClientDvar("ui_btd_class_desc", desc);

	// Abilities of the current class, with the level each unlocks at (btd_lobby\_abilities.gsc).
	lines = btd_lobby\_abilities::describe(current, lvl);
	for(i = 0; i < 4; i++)
	{
		text = "";
		if(i < lines.size)
			text = lines[i];
		self setClientDvar("ui_btd_class_ab" + i, text);
	}
}

// Menu response "class<n>".
on_menu_response(response)
{
	if(response.size <= 5 || getSubStr(response, 0, 5) != "class")
		return;
	index = int(getSubStr(response, 5));
	if(index < 0 || index >= level.btd_classes.size)
		return;

	self choose(level.btd_classes[index]);
	self update_menu_dvars();
}

choose(c)
{
	if(!btd_lobby\_common::is_lobby())
		return;	// classes are picked in the safe zone only

	if(!isDefined(self.btd_persist) || !self.btd_persist)
	{
		self iPrintLnBold("^1Your GUID is missing, a class can't be saved.");
		return;
	}

	if(self get_class() == c.id)
	{
		self iPrintLn("You already are a ^3" + c.name);
		return;
	}

	if(self btd_lobby\_progress::get_level() < c.unlock)
	{
		self iPrintLnBold("^1" + c.name + " ^7unlocks at level ^3" + c.unlock);
		self playLocalSound("error_btd");
		return;
	}

	// Switching costs currency (if set); the first pick is always free.
	cost = 0;
	if(self get_class() != "")
		cost = level.btd_class_change_cost;
	if(cost > 0 && self btd_lobby\_progress::get_currency() < cost)
	{
		self iPrintLnBold("^1Not enough currency. ^7Switching costs " + btd_lobby\_progress::format_currency(cost));
		self playLocalSound("error_btd");
		return;
	}

	old = self get_str("class");
	self set_value("class", c.id);
	if(cost > 0)
		saved = self btd_lobby\_progress::spend_currency(cost);	// saves the file
	else
		saved = self save_player();
	if(!saved)
	{
		self set_value("class", old);
		self iPrintLnBold("^1Saving failed, your class did not change.");
		self playLocalSound("error_btd");
		return;
	}

	self playLocalSound("mp_level_up");
	self iPrintLnBold("You are now a ^3" + c.name);
	self iPrintLn("^7" + c.desc);

	// Swap the weapons in hand: drop the other class's weapons, give the saved loadout again.
	if(isAlive(self) && self.sessionstate == "playing")
	{
		self btd_menus\buy_menu\_shop::take_restricted_weapons();
		self btd_menus\buy_menu\_shop::give_saved_loadout();
		self refresh_model();	// the class has its own player model
	}
}
