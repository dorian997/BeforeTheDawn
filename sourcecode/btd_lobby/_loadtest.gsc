//================================================================================================
// File Name  : _loadtest.gsc
// File Info  : Load test for game servers: adds test clients (bots) that join the survivors and
//              cannot die, so the waves start and zombies spawn without real players. Used to
//              measure CPU / RAM per zombie in the monitoring console. Never set it on a real match.
//
// Dvars:
//   btd_loadtest_bots   number of bots to add when the map starts (default 0 = off)
//
// The bots skip the safe zone ticket, never save anything, stand where they spawn and get their
// health back every half second. They count as players in the heartbeat, so the server reports
// "in_match" while they are here.
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.btd_loadtest_bots = createdvar("btd_loadtest_bots", 0, 0, 32, "int");
	level.btd_loadtest_adding = false;
	if(level.btd_loadtest_bots > 0)
		thread add_bots(level.btd_loadtest_bots);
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

	while(!isDefined(self.pers["team"]))
		wait 0.05;
	wait 0.5;

	self notify("menuresponse", game["menu_team"], "allies");
	wait 0.5;
	self notify("menuresponse", game["menu_changeclass"], "assault_mp,0");

	// The survival logic only respawns survivors between waves, so check it ourselves.
	while(1)
	{
		if(self.sessionstate == "playing")
		{
			self freezecontrols(true);
			if(self.health < 1000)
			{
				self.maxhealth = 100000;
				self.health = self.maxhealth;
			}
			else if(self.health < self.maxhealth)
				self.health = self.maxhealth;
		}
		else if(self.pers["team"] == "allies" && self.sessionstate == "spectator" && !level.gameEnded)
		{
			self thread maps\mp\gametypes\_globallogic::spawnPlayer();
		}
		wait 0.5;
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
