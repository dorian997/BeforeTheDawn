//================================================================================================
// File Name  : _ev_horde.gsc
// File Info  : Random event "Zombie Horde Siren" (registered in _events.gsc). A siren sounds and
//              everybody is told, btd_horde_delay seconds later an extra horde runs in all at once
//              from one spawn point. The horde is normal zombies (level.zombies, PeZBOT), so it keeps
//              the 250 zombie safety limit: it is cut down to the free slots (minus btd_horde_margin
//              left for the wave itself). If the wave is already cleared before the horde would
//              come, the siren was a false alarm.
//
// Dvars (btd_settings.cfg):
//   btd_horde_delay    seconds from the siren to the horde                              default 30
//   btd_horde_pct      horde size in percent of the wave's zombies                      default 30
//   btd_horde_min      smallest horde                                                   default 5
//   btd_horde_max      biggest horde                                                    default 60
//   btd_horde_margin   zombie slots kept free of the horde                              default 20
//
// Placeholder: the siren sound is the zombie moan alias (level.boss_snd_roar), replace with a siren alias.
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.hd_delay = createdvar("btd_horde_delay", 30, 5, 120, "int");
	level.hd_pct = createdvar("btd_horde_pct", 30, 5, 300, "int");
	level.hd_min = createdvar("btd_horde_min", 5, 1, 100, "int");
	level.hd_max = createdvar("btd_horde_max", 60, 1, 200, "int");
	level.hd_margin = createdvar("btd_horde_margin", 20, 0, 100, "int");
}

run(wave)
{
	iPrintlnBold("^1ZOMBIE HORDE SIREN! ^7A horde is coming in " + level.hd_delay + " seconds!");
	for(i = 0; i < 3; i++)
	{
		players = btd_zombies\_events::playing_players();
		for(p = 0; p < players.size; p++)
			players[p] playLocalSound(level.boss_snd_roar);
		wait 1.5;
	}
	wait level.hd_delay - 4.5;

	if(!btd_zombies\_events::wave_running() || !level.zomspawns.size)
	{
		iPrintlnBold("^1The siren was a false alarm.");
		return;
	}

	n = int(level.totalzomsinwave * level.hd_pct / 100.0);
	if(n < level.hd_min)
		n = level.hd_min;
	if(n > level.hd_max)
		n = level.hd_max;
	free = level.maxzombies - level.zombies.size - level.hd_margin;
	if(n > free)
		n = free;
	if(n < 1)
		return;

	idx = randomInt(level.zomspawns.size);
	dir = compass(level.zomspawns[idx].origin);
	iPrintlnBold("^1THE HORDE IS HERE! ^7" + n + " zombies from the " + dir + "!");

	for(i = 0; i < n; i++)
	{
		level.currentspawnnum = idx;	// every zombie of the horde comes from the same spawn point
		ent = k3\_zombie::spawnzombie();
		if(!isDefined(ent))
			break;
		ent.pers["isBot"] = true;
		ent.bIsBot = true;
		ent thread svr\PeZBOT::Connected();
		wait 0.1;
	}
}

// direction of a point from the middle of the map
compass(origin)
{
	c = btd_general\_night::map_center();
	a = vectorToAngles(origin - c)[1];	// 0 = +x (east on the map grid)
	names = [];
	names[0] = "east";
	names[1] = "north-east";
	names[2] = "north";
	names[3] = "north-west";
	names[4] = "west";
	names[5] = "south-west";
	names[6] = "south";
	names[7] = "south-east";
	i = int((a + 22.5) / 45) % 8;
	return names[i];
}
