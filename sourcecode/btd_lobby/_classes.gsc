//================================================================================================
// File Name  : _classes.gsc
// File Info  : Professions (classes). A player picks one profession in the safe zone (upgrade
//              bench, "Profession"); it is saved in the player's file as "class" and read again on
//              game servers, so it follows the player into matches.
//
//              Some weapons in _weapon_table.gsc belong to one profession (add_class): only that
//              profession can buy, equip, pick up or start a match with them. Everything else
//              stays open to everyone. Owned class weapons stay owned when the player switches
//              profession; they come back when the player switches back.
//
//              Like levels, professions only exist on lobby and game servers. On a normal server
//              (btd_server_role "") every weapon is open to everyone.
//
//              Abilities (2 passives and 1 active per profession) are not part of this file yet;
//              get_class() is the hook they will use.
//
// Dvars: btd_class_change_cost   currency to switch profession in the safe zone (0 = free)
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

setup()
{
	level.btd_class_change_cost = createdvar("btd_class_change_cost", 0, 0, 1000000, "int");

	level.btd_classes = [];
	add("medic", "Medic", 1, "Support: silenced SMGs and pistol");
	add("scout", "Scout", 5, "Fast: light SMGs and carbines");
	add("assassin", "Assassin", 10, "Stealth (weapons coming)");
	add("sniper", "Sniper", 15, "Long range: heavy and semi-auto rifles");
	add("engineer", "Engineer", 20, "Builder (weapons coming)");
	add("demolisher", "Demolisher", 25, "Explosives (weapons coming)");
	add("tank", "Tank", 30, "Close range: heavy shotguns");
	add("gunner", "Gunner", 40, "Suppression: heavy machine guns");
	add("shock", "Shock", 50, "Energy (weapons coming)");
}

add(id, name, unlock, desc)
{
	c = spawnStruct();
	c.id = id;
	c.name = name;
	c.unlock = unlock;
	c.desc = desc;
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

// The player's profession id, "" when none is picked or the server has no levels.
get_class()
{
	if(!self btd_lobby\_progress::has_levels())
		return "";
	id = self get_str("class");
	if(!isDefined(find_class(id)))
		return "";
	return id;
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
// Safe zone menu (btd_class.menu): one button per profession, text from ui_btd_class0..8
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

	info = "Level " + lvl + "    Profession: " + class_name(current);
	if(level.btd_class_change_cost > 0)
		info = info + "    Switch: " + btd_lobby\_progress::format_currency(level.btd_class_change_cost);
	self setClientDvar("ui_btd_class_info", info);

	desc = "Pick a profession to unlock its weapons at the trader";
	c = find_class(current);
	if(isDefined(c))
		desc = c.name + ": " + c.desc;
	self setClientDvar("ui_btd_class_desc", desc);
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
		return;	// professions are picked in the safe zone only

	if(!isDefined(self.btd_persist) || !self.btd_persist)
	{
		self iPrintLnBold("^1Your GUID is missing, a profession can't be saved.");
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
		self iPrintLnBold("^1Saving failed, your profession did not change.");
		self playLocalSound("error_btd");
		return;
	}

	self playLocalSound("mp_level_up");
	self iPrintLnBold("You are now a ^3" + c.name);
	self iPrintLn("^7" + c.desc);

	// Swap the weapons in hand: drop the other profession's weapons, give the saved loadout again.
	if(isAlive(self) && self.sessionstate == "playing")
	{
		self btd_menus\buy_menu\_shop::take_restricted_weapons();
		self btd_menus\buy_menu\_shop::give_saved_loadout();
	}
}
