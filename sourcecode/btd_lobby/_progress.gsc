//================================================================================================
// File Name  : _progress.gsc
// File Info  : Server-side XP and levels (1 to btd_max_level, default 100). Stored in the player's
//              file next to currency and upgrades, so it can't be edited on the client. Only lobby
//              and game servers keep levels; a normal server (btd_server_role "") has no levels and
//              every weapon is unlocked there.
//
// XP needed to go from level n to n+1 = btd_xp_base + btd_xp_step * (n - 1)
// With the defaults (100, 25) level 100 needs 131,175 XP, about 6,500 zombie kills.
//
// Dvars: btd_max_level (100), btd_xp_base (100), btd_xp_step (25), btd_xp_kill (20),
//        btd_xp_assist (10), btd_money_value (money per zombie kill, 20),
//        btd_reward_pct (XP and currency in percent, 50 to 200, set per match by the lobby)
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

setup()
{
	level.btd_max_level = createdvar("btd_max_level", 100, 1, 1000, "int");
	level.btd_xp_base = createdvar("btd_xp_base", 100, 1, 1000000, "int");
	level.btd_xp_step = createdvar("btd_xp_step", 25, 0, 1000000, "int");
	level.btd_xp_kill = createdvar("btd_xp_kill", 20, 0, 100000, "int");
	level.btd_xp_assist = createdvar("btd_xp_assist", 10, 0, 100000, "int");
	level.btd_money_per_kill = createdvar("btd_money_value", 20, 0, 100000, "int");
	// Reward in percent from the match difficulty, set by the supervisor on game servers.
	level.btd_reward_pct = createdvar("btd_reward_pct", 100, 50, 200, "int");

	precacheString(&"Level: ");
}

// True when this server keeps levels and the player's data is loaded.
has_levels()
{
	return (isDefined(level.btd_role) && level.btd_role != "" && isDefined(self.btd_data));
}

// Total XP needed to reach a level.
xp_for_level(lvl)
{
	n = lvl - 1;
	return n * level.btd_xp_base + level.btd_xp_step * int((n * (n - 1)) / 2);
}

level_for_xp(xp)
{
	lvl = 1;
	while(lvl < level.btd_max_level && xp >= xp_for_level(lvl + 1))
		lvl++;
	return lvl;
}

get_level()
{
	if(!self has_levels())
		return level.btd_max_level;
	return level_for_xp(self get_int("xp"));
}

add_xp(amount)
{
	if(!self has_levels() || amount <= 0)
		return;

	before = self get_level();
	self set_value("xp", self get_int("xp") + amount);
	after = self get_level();

	if(after > before)
	{
		self iPrintLnBold("^2LEVEL UP! ^7You are now level ^3" + after);
		self playLocalSound("mp_level_up");
		self update_level_hud();
		self save_player();	// don't lose a level if the server crashes
	}
}

// Admin menu: raises the level by n (up to btd_max_level) by setting XP to the start of the new level.
add_levels(n)
{
	if(!self has_levels())
	{
		self iPrintLnBold("This server has no levels");
		return;
	}

	before = self get_level();
	target = before + n;
	if(target > level.btd_max_level)
		target = level.btd_max_level;

	if(target <= before)
	{
		self iPrintLnBold("Already at the max level (^3" + level.btd_max_level + "^7)");
		return;
	}

	self set_value("xp", xp_for_level(target));
	self iPrintLnBold("^2LEVEL UP! ^7You are now level ^3" + self get_level());
	self playLocalSound("mp_level_up");
	self update_level_hud();
	self save_player();
}

create_level_hud()
{
	self.btd_level_hud = newClientHudElem(self);
	self.btd_level_hud.x = 40;
	self.btd_level_hud.y = 384;
	self.btd_level_hud.alignX = "left";
	self.btd_level_hud.alignY = "middle";
	self.btd_level_hud.horzAlign = "left";
	self.btd_level_hud.vertAlign = "top";
	self.btd_level_hud.fontscale = 1.4;
	self.btd_level_hud.archived = false;
	self.btd_level_hud.color = (1, 0.8, 0.4);
	self.btd_level_hud.label = &"Level: ";
	self update_level_hud();
}

update_level_hud()
{
	if(isDefined(self.btd_level_hud))
		self.btd_level_hud setValue(self get_level());
}

// Called from k3\_zombie.gsc when a player kills a zombie.
on_zombie_kill()
{
	if(isDefined(self.money))
		self.money += level.btd_money_per_kill;
	self add_xp(scaled(level.btd_xp_kill));
}

// Applies the match difficulty reward (btd_reward_pct) to an amount of XP or currency.
scaled(amount)
{
	return int(amount * level.btd_reward_pct / 100);
}

on_zombie_assist()
{
	self add_xp(scaled(level.btd_xp_assist));
}
