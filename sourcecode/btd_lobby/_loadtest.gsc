//================================================================================================
// File Name  : _loadtest.gsc
// File Info  : Load test for game servers: adds test clients (bots) that join the survivors and
//              cannot die, so the waves start and zombies spawn without real players. Used to
//              measure CPU / RAM per zombie in the monitoring console. Never set it on a real match.
//
// Dvars:
//   btd_loadtest_bots          number of bots to add when the map starts (default 0 = off)
//   btd_loadtest_zombie_life   seconds a zombie lives before the load test kills it, so waves end
//                              without armed players (default 30, 0 = never)
//
// The bots skip the safe zone ticket, never save anything, are put in the world without weapons
// (not through the class menus), stand where they spawn and get their health back every half second. Damage to them is ignored (Callback_PlayerDamage). They count as players in the heartbeat, so the server reports
// "in_match" while they are here.
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.btd_loadtest_bots = createdvar("btd_loadtest_bots", 0, 0, 32, "int");
	level.btd_loadtest_zombie_life = createdvar("btd_loadtest_zombie_life", 30, 0, 600, "int");
	level.btd_loadtest_adding = false;
	if(level.btd_loadtest_bots > 0)
	{
		thread add_bots(level.btd_loadtest_bots);
		if(level.btd_loadtest_zombie_life > 0)
			thread kill_old_zombies(level.btd_loadtest_zombie_life);
	}
}

enabled()
{
	return (isDefined(level.btd_loadtest_bots) && level.btd_loadtest_bots > 0);
}

// True for a player that add_bots() created: marked by add_bots(), or connected while it was
// adding, or a test client by name and GUID.
is_bot()
{
	if(!enabled())
		return false;
	if(isDefined(self.btd_loadtest_bot) && self.btd_loadtest_bot)
		return true;
	// Test clients are named bot0, bot1, ... and have no GUID.
	if(level.btd_loadtest_adding || (getsubstr(self.name, 0, 3) == "bot" && self getGuid() == ""))
	{
		self.btd_loadtest_bot = true;
		return true;
	}
	return false;
}

add_bots(count)
{
	// Let the gametype and the menus finish their setup first.
	while(!isDefined(level.players))
		wait 0.05;
	wait 5;

	println("BTD load test: adding " + count + " bots");
	for(i = 0; i < count; i++)
	{
		level.btd_loadtest_adding = true;
		bot = addtestclient();
		level.btd_loadtest_adding = false;

		if(!isDefined(bot))
		{
			println("BTD load test: could not add a test client");
			wait 1;
			continue;
		}
		bot.btd_loadtest_bot = true;
		bot.pers["isBot"] = true;
		bot thread bot_play();
		wait 0.5;
	}
}

bot_play()
{
	self endon("disconnect");

	if(isDefined(self.btd_loadtest_playing))
		return;
	self.btd_loadtest_playing = true;
	self.btd_persist = false;

	// Let Callback_PlayerConnect finish (it puts the client in spectator first).
	while(!isDefined(self.pers["team"]))
		wait 0.05;
	wait 1;

	// The normal team / class menus give a loadout through _class.gsc, which needs class data a
	// test client doesn't have (runtime errors on every spawn). The bots need no weapons, so they
	// are put in the world directly.
	while(1)
	{
		if(isDefined(level.gameEnded) && level.gameEnded)
			return;
		if(self.sessionstate != "playing")
			self bot_spawn();
		if(self.sessionstate == "playing")
		{
			self.maxhealth = 100000;
			self.health = self.maxhealth;
		}
		wait 0.5;
	}
}

bot_spawn()
{
	origin = (0, 0, 0);
	angles = (0, 0, 0);
	names = [];
	names[0] = "mp_tdm_spawn";
	names[1] = "mp_dm_spawn";
	names[2] = "mp_tdm_spawn_allies_start";
	names[3] = "mp_sab_spawn_allies";
	names[4] = "mp_global_intermission";
	for(i = 0; i < names.size; i++)
	{
		spawns = getentarray(names[i], "classname");
		if(spawns.size)
		{
			s = spawns[randomint(spawns.size)];
			origin = s.origin;
			if(isDefined(s.angles))
				angles = s.angles;
			break;
		}
	}

	self.pers["team"] = "allies";
	self.team = "allies";
	self.sessionteam = "allies";
	self.sessionstate = "playing";
	self.spectatorclient = -1;
	self.killcamentity = -1;
	self.archivetime = 0;
	self.psoffsettime = 0;
	self.statusicon = "";
	self.maxhealth = 100000;
	self.health = self.maxhealth;
	self.hasSpawned = true;
	self spawn(origin, angles);
	self takeAllWeapons();
	self freezecontrols(true);
}

// The bots don't shoot, so without this the first wave never ends. Each zombie (and boss) is
// killed btd_loadtest_zombie_life seconds after it appeared, through its normal damage handler.
kill_old_zombies(life)
{
	while(1)
	{
		wait 1;
		if(!isDefined(level.zombies))
			continue;
		now = gettime();
		zombies = level.zombies;
		if(isDefined(level.bosses))	// boss waves wait for the bosses too
		{
			for(i = 0; i < level.bosses.size; i++)
				zombies[zombies.size] = level.bosses[i];
		}
		for(i = 0; i < zombies.size; i++)
		{
			z = zombies[i];
			if(!isDefined(z))
				continue;
			if(!isDefined(z.btd_loadtest_born))
			{
				z.btd_loadtest_born = now;
				continue;
			}
			if(now - z.btd_loadtest_born < life * 1000)
				continue;
			if(!isDefined(z.health) || z.health <= 0)
				continue;
			z notify("damage", z.health + 1, z, (0, 0, 1), z.origin, "MOD_SUICIDE", "", "", "", 0);
		}
	}
}

bot_count()
{
	n = 0;
	if(!isDefined(level.players))
		return 0;
	for(i = 0; i < level.players.size; i++)
	{
		p = level.players[i];
		if(isDefined(p) && isDefined(p.btd_loadtest_bot) && p.btd_loadtest_bot)
			n++;
	}
	return n;
}
