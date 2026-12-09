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
//        btd_xp_assist (10), btd_reward_pct (XP and currency in percent, 50 to 300, set per
//        match by the lobby)
//
// Currency is the only money in the mod. It is kept in the player's file, earned per zombie kill
// (plus a bonus per wave at the end of a match) and spent on everything: weapons at the trader
// (safe zone and matches) and upgrades at the bench.
//   btd_currency_per_kill   currency per zombie kill (10), times btd_reward_pct and the Bounty upgrade
//   btd_currency_per_wave   currency per wave played, paid at the end of a match (25)
//   btd_start_currency      currency a brand new player starts with (1000)
//
// Prestige: a player at btd_max_level can prestige at the upgrade bench in the safe zone. Level
// and XP go back to 0 (level 1), prestige rank +1 (key "prestige" in the player file). Everything
// bought stays: currency, owned weapons, upgrades, class. Unlocks that depend on level (weapons,
// classes, abilities) stay unlocked, see get_level() (gating) and get_display_level() (shown).
//   btd_prestige_max           highest prestige rank, 0 = prestige off (10, the stock CoD4 icons)
//   btd_prestige_xp_pct        % more XP per prestige rank (5)
//   btd_prestige_currency_pct  % more currency per kill per prestige rank (5)
//   btd_prestige_health        max health per prestige rank in matches (5)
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
	level.btd_currency_per_kill = createdvar("btd_currency_per_kill", 10, 0, 100000, "int");
	level.btd_currency_per_wave = createdvar("btd_currency_per_wave", 25, 0, 100000, "int");
	level.btd_start_currency = createdvar("btd_start_currency", 1000, 0, 1000000, "int");
	level.btd_prestige_max = createdvar("btd_prestige_max", 10, 0, 100, "int");
	level.btd_prestige_xp_pct = createdvar("btd_prestige_xp_pct", 5, 0, 1000, "int");
	level.btd_prestige_currency_pct = createdvar("btd_prestige_currency_pct", 5, 0, 1000, "int");
	level.btd_prestige_health = createdvar("btd_prestige_health", 5, 0, 1000, "int");
	// Reward in percent from the match difficulty, set by the supervisor on game servers.
	level.btd_reward_pct = createdvar("btd_reward_pct", 100, 50, 300, "int");

	precacheString(&"Level: ");
	precacheString(&"Prestige: ");	// one more config string, only used when a player has prestiged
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

// The level that gates weapons, classes, abilities and upgrades. A prestiged player has already
// unlocked everything, so it stays at the max level after the level itself restarts.
get_level()
{
	if(!self has_levels())
		return level.btd_max_level;
	if(self get_prestige() > 0)
		return level.btd_max_level;
	return level_for_xp(self get_int("xp"));
}

// The level the player is on now (restarts at 1 after a prestige). Used for display and level ups.
get_display_level()
{
	if(!self has_levels())
		return level.btd_max_level;
	return level_for_xp(self get_int("xp"));
}

add_xp(amount)
{
	if(!self has_levels() || amount <= 0)
		return;

	// Prestige bonus, at least 1 so a small amount never rounds to nothing.
	pct = self get_prestige() * level.btd_prestige_xp_pct;
	if(pct > 0)
		amount = int(amount * (100 + pct) / 100);
	if(amount < 1)
		amount = 1;

	self btd_general\_anticheat::on_gain("xp", amount);
	before = self get_display_level();
	self set_value("xp", self get_int("xp") + amount);
	after = self get_display_level();

	if(after > before)
	{
		self iPrintLnBold("^2LEVEL UP! ^7You are now level ^3" + after);
		self playLocalSound("mp_level_up");
		self update_level_hud();
		if(after >= level.btd_max_level && self can_prestige_rank())
			self iPrintLn("^3Max level! ^7Prestige is open at the upgrade bench in the safe zone.");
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

	before = self get_display_level();
	target = before + n;
	if(target > level.btd_max_level)
		target = level.btd_max_level;

	if(target <= before)
	{
		self iPrintLnBold("Already at the max level (^3" + level.btd_max_level + "^7)");
		return;
	}

	self set_value("xp", xp_for_level(target));
	self iPrintLnBold("^2LEVEL UP! ^7You are now level ^3" + self get_display_level());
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

	self.btd_prestige_hud = newClientHudElem(self);
	self.btd_prestige_hud.x = 40;
	self.btd_prestige_hud.y = 368;
	self.btd_prestige_hud.alignX = "left";
	self.btd_prestige_hud.alignY = "middle";
	self.btd_prestige_hud.horzAlign = "left";
	self.btd_prestige_hud.vertAlign = "top";
	self.btd_prestige_hud.fontscale = 1.4;
	self.btd_prestige_hud.archived = false;
	self.btd_prestige_hud.color = (1, 0.6, 0.1);
	self.btd_prestige_hud.label = &"Prestige: ";
	self update_level_hud();
}

update_level_hud()
{
	if(isDefined(self.btd_level_hud))
		self.btd_level_hud setValue(self get_display_level());
	if(isDefined(self.btd_prestige_hud))
	{
		p = self get_prestige();
		if(p > 0)
		{
			self.btd_prestige_hud setValue(p);
			self.btd_prestige_hud.alpha = 1;
		}
		else
			self.btd_prestige_hud.alpha = 0;
	}
}

//================================================================================================
// Prestige
//================================================================================================

// The player's prestige rank (0 = none), never above btd_prestige_max.
get_prestige()
{
	if(!isDefined(self.btd_data) || level.btd_prestige_max <= 0)
		return 0;
	p = self get_int("prestige");
	if(p > level.btd_prestige_max)
		p = level.btd_prestige_max;
	return p;
}

// True when prestige is on and this player is not at the top rank yet (level not checked).
can_prestige_rank()
{
	return (self has_levels() && level.btd_prestige_max > 0 && self get_prestige() < level.btd_prestige_max);
}

// "[P3] " in front of a name in lobby lists, "" without prestige.
prestige_tag()
{
	p = self get_prestige();
	if(p <= 0)
		return "";
	return "^3[P" + p + "]^7 ";
}

// Scoreboard icon: the stock CoD4 prestige icons through setRank (rank 0, so only the prestige
// icon shows). Needs no extra config strings. The stock rank code sets prestige 0 when a player
// connects, so this waits a moment and sets it after that.
apply_prestige_badge()
{
	self endon("disconnect");
	wait 2;
	p = self get_prestige();
	if(p > 0 && isDefined(level.maxPrestige) && p > level.maxPrestige)
		p = level.maxPrestige;
	self.pers["prestige"] = p;
	self setRank(0, p);
}

// Text for the bench menu (ui_btd_prestige).
prestige_status()
{
	if(!self has_levels() || level.btd_prestige_max <= 0)
		return "";
	p = self get_prestige();
	if(p >= level.btd_prestige_max)
		return "Prestige " + p + " (max)";
	if(self get_display_level() >= level.btd_max_level)
		return "^3Prestige " + p + "/" + level.btd_prestige_max + ": ready!";
	return "Prestige " + p + "/" + level.btd_prestige_max + ": reach level " + level.btd_max_level;
}

// Bench button. The first press explains, a second press within 10 seconds confirms.
prestige_request()
{
	if(!self has_levels() || level.btd_prestige_max <= 0)
	{
		self iPrintLnBold("Prestige is off on this server");
		return;
	}
	if(!self.btd_persist)
	{
		self iPrintLnBold("^1Your GUID is missing, prestige can't be saved.");
		return;
	}

	p = self get_prestige();
	if(p >= level.btd_prestige_max)
	{
		self iPrintLnBold("You are at the top prestige rank (^3" + p + "^7)");
		return;
	}
	if(self get_display_level() < level.btd_max_level)
	{
		self iPrintLnBold("^1Prestige needs level " + level.btd_max_level + ". ^7You are level " + self get_display_level() + ".");
		return;
	}

	now = getTime();
	if(!isDefined(self.btd_prestige_confirm) || now > self.btd_prestige_confirm)
	{
		self.btd_prestige_confirm = now + 10000;
		self iPrintLnBold("^3Prestige " + (p + 1) + ": ^7your level goes back to 1. Currency, weapons and upgrades stay.");
		self iPrintLn("Press Prestige again within 10 seconds to confirm. Bonus per rank: +" + level.btd_prestige_xp_pct + "% XP, +" + level.btd_prestige_currency_pct + "% currency, +" + level.btd_prestige_health + " max health in matches.");
		return;
	}

	self.btd_prestige_confirm = undefined;
	old_xp = self get_str("xp");
	old_p = self get_str("prestige");
	self set_value("xp", 0);
	self set_value("prestige", p + 1);
	if(!self save_player())
	{
		self set_value("xp", old_xp);
		self set_value("prestige", old_p);
		self iPrintLnBold("^1Saving failed, nothing changed.");
		return;
	}

	self iPrintLnBold("^3PRESTIGE " + (p + 1) + "! ^7Your level is back to 1.");
	self playLocalSound("mp_level_up");
	self update_level_hud();
	self thread apply_prestige_badge();
	logPrint("BTD prestige: " + self.name + " reached prestige " + (p + 1) + "\n");
}

// Called from k3\_zombie.gsc when a player kills a zombie.
on_zombie_kill(sMeansOfDeath)
{
	self earn_kill_currency(1);
	self add_xp(scaled(level.btd_xp_kill));
	self btd_lobby\_stats::on_kill();
	self btd_lobby\_challenges::on_kill(sMeansOfDeath);	// daily and weekly challenges
}

// Applies the match difficulty reward (btd_reward_pct) to an amount of XP or currency.
scaled(amount)
{
	pct = level.btd_reward_pct;
	if(isDefined(level.btd_hc_reward_pct))	// hardcore bonus on top of the difficulty reward
		pct = pct * level.btd_hc_reward_pct / 100;
	return int(amount * pct / 100);
}

on_zombie_assist()
{
	self add_xp(scaled(level.btd_xp_assist));
}

//================================================================================================
// Currency (self.btd_data["currency"]). On lobby and game servers it is the player's file; on a
// normal server (btd_server_role "") the buy menu gives each player a wallet for the visit only.
//================================================================================================

get_currency()
{
	if(!isDefined(self.btd_data))
		return 0;
	return self get_int("currency");
}

// Earned currency (kills, bosses, waves, admin). Kept in memory and saved by currency_save_loop
// every few seconds, at the end of the match and when the player leaves.
// notstat: don't count it as earned in the player's statistics (admin menu).
add_currency(amount, notstat)
{
	if(!isDefined(self.btd_data) || amount <= 0)
		return;
	if(!isDefined(notstat) || !notstat)
		self btd_lobby\_stats::on_earned(amount);

	if(!isDefined(notstat) || !notstat)
		self btd_general\_anticheat::on_gain("cur", amount);
	self set_value("currency", self get_currency() + amount);
	self.btd_currency_dirty = true;
	if(isDefined(self.btd_match_earned))
		self.btd_match_earned += amount;
}

// Currency for killmult zombie kills: btd_currency_per_kill, times the match reward and the
// Bounty upgrade (+10% per level).
earn_kill_currency(killmult)
{
	amount = scaled(level.btd_currency_per_kill * killmult);
	if(isDefined(self.btd_data))
		amount = int(amount * (100 + 10 * self get_int("upg_cash")) / 100);
	amount = int(amount * (100 + self get_prestige() * level.btd_prestige_currency_pct) / 100);	// prestige
	amount = int(amount * self btd_lobby\_abilities::currency_pct() / 100);	// Scout: Scavenger
	self add_currency(amount);
}

// Takes currency and saves the player's file right away. Returns false, and takes nothing, if the
// player has too little or the file can't be saved. Callers check get_currency() first for the
// "not enough" message.
spend_currency(amount)
{
	if(amount <= 0)
		return true;
	if(!isDefined(self.btd_data))
		return false;

	have = self get_currency();
	if(have < amount)
		return false;

	self set_value("currency", have - amount);
	if(!self save_currency())
	{
		self set_value("currency", have);
		return false;
	}
	return true;
}

// Saves the player's file when this server keeps one. True when saved or when there is nothing
// to save to (normal server).
save_currency()
{
	if(!isDefined(self.btd_persist) || !self.btd_persist)
		return true;
	if(!self save_player())
		return false;
	self.btd_currency_dirty = undefined;
	return true;
}

// Game servers thread this per player: saves earned currency every 10 s, and once more when the
// player leaves, so little is lost if the server crashes or the player drops.
currency_save_loop()
{
	self thread save_currency_on_disconnect();
	self endon("disconnect");

	while(1)
	{
		wait 10;
		if(isDefined(self.btd_currency_dirty))
			self save_currency();
	}
}

save_currency_on_disconnect()
{
	self waittill("disconnect");
	if(isDefined(self))
		self btd_lobby\_stats::record_wave();	// best wave, also when leaving early
	if(isDefined(self) && isDefined(self.btd_currency_dirty))
		self save_currency();
}

// Shown in the shop, the upgrade bench and chat, e.g. "1,250"
format_currency(amount)
{
	str = "" + amount;
	neg = "";
	if(amount < 0)
	{
		neg = "-";
		str = getSubStr(str, 1);
	}
	out = "";
	count = 0;
	for(i = str.size - 1; i >= 0; i--)
	{
		if(count > 0 && count % 3 == 0)
			out = "," + out;
		out = str[i] + out;
		count++;
	}
	return neg + out;
}
