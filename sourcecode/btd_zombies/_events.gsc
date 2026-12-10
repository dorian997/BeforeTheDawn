//================================================================================================
// File Name  : _events.gsc
// File Info  : Random events. At the start of every wave (called from the survival wave loop right
//              before "wave_start") the game rolls once for a random event. The chance depends on the
//              match difficulty (Easy 15, Normal 30, Hard 45, Nightmare 55, Insane 75 percent). When the roll
//              passes, one event is picked from the registry by weight (btd_event_<id>_weight, 0 = off).
//              A wave gets at most one event, and never while another event is still running.
//
//              A new event is one register() line in init()
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.events_on = createdvar("btd_events", 1, 0, 1, "int");
	level.event_minwave = createdvar("btd_event_minwave", 2, 1, 50, "int");
	level.event_tier_force = createdvar("btd_event_tier", -1, -1, 4, "int");
	level.event_chance = [];
	level.event_chance[0] = createdvar("btd_event_chance_easy", 15, 0, 100, "int");
	level.event_chance[1] = createdvar("btd_event_chance_normal", 30, 0, 100, "int");
	level.event_chance[2] = createdvar("btd_event_chance_hard", 45, 0, 100, "int");
	level.event_chance[3] = createdvar("btd_event_chance_nightmare", 55, 0, 100, "int");
	level.event_chance[4] = createdvar("btd_event_chance_insane", 75, 0, 100, "int");
	level.event_active = false;
	level.emp_active = false;
	level.zomspawn_scale = 1;	// multiplies the wait between two zombie spawns (Zombie Surge)
	level.toxic_zones = [];	// Toxic Fog zones, see _ev_toxic.gsc
	level.events = [];
	precacheShader("white");

	register("alienship", "Alien Mothership", 10, btd_zombies\_alienship::run);
	register("bloodmoon", "Blood Moon", 10, btd_zombies\_ev_bloodmoon::run);
	register("supplydrop", "Supply Drop", 10, btd_zombies\_ev_supply::run);
	register("horde", "Zombie Horde Siren", 10, btd_zombies\_ev_horde::run);
	register("meteors", "Meteor Shower", 10, btd_zombies\_ev_meteors::run);
	register("emp", "EMP Storm", 10, btd_zombies\_ev_emp::run);
	register("blackout", "Blackout", 10, btd_zombies\_ev_blackout::run);
	register("toxicfog", "Toxic Fog", 10, btd_zombies\_ev_toxic::run);
	register("surge", "Zombie Surge", 10, btd_zombies\_ev_surge::run);

	btd_zombies\_alienship::init();
	btd_zombies\_ev_bloodmoon::init();
	btd_zombies\_ev_supply::init();
	btd_zombies\_ev_horde::init();
	btd_zombies\_ev_meteors::init();
	btd_zombies\_ev_emp::init();
	btd_zombies\_ev_blackout::init();
	btd_zombies\_ev_toxic::init();
	btd_zombies\_ev_surge::init();
}

register(id, name, weight, func)
{
	e = spawnstruct();
	e.id = id;
	e.name = name;
	e.weight = createdvar("btd_event_" + id + "_weight", weight, 0, 1000, "int");
	e.func = func;
	level.events[level.events.size] = e;
}

tier()
{
	if(level.event_tier_force >= 0)
		return level.event_tier_force;
	return btd_lobby\_common::difficulty_tier();
}

// called at the start of a wave; starts at most one event
wave_begin(wave)
{
	if(!level.events_on || wave < level.event_minwave || level.event_active)
		return;
	if(randomInt(100) >= level.event_chance[tier()])
		return;

	total = 0;
	for(i = 0; i < level.events.size; i++)
		total += level.events[i].weight;
	if(total <= 0)
		return;

	roll = randomInt(total);
	for(i = 0; i < level.events.size; i++)
	{
		roll -= level.events[i].weight;
		if(roll < 0)
		{
			level.event_active = true;
			level thread run_event(level.events[i], wave);
			return;
		}
	}
}

run_event(e, wave)
{
	[[e.func]](wave);
	level.event_active = false;
}

// "a b c d e" dvar string -> the value for this match difficulty (0 Easy to 4 Insane)
tier_value(str)
{
	f = strTok(str, " ");
	if(!f.size)
		return 0;
	t = tier();
	if(t >= f.size)
		t = f.size - 1;
	return float(f[t]);
}

// helpers for events
playing_players()
{
	list = [];
	for(i = 0; i < level.players.size; i++)
	{
		p = level.players[i];
		if(isDefined(p) && isDefined(p.sessionstate) && p.sessionstate == "playing")
			list[list.size] = p;
	}
	return list;
}

// the wave is on and zombies are still alive
wave_running()
{
	return (level.status == "play" && level.zombies.size > 0);
}

// a random ground point from the map's spawn points (same ones the ammo drops use)
random_ground_point()
{
	spawns = getentarray("mp_tdm_spawn", "classname");
	if(spawns.size < 2)
		spawns = getentarray("mp_dm_spawn", "classname");
	if(!spawns.size)
		return undefined;
	o = spawns[randomInt(spawns.size)].origin;
	trace = bulletTrace(o + (0,0,40), o + (0,0,-100), false, undefined);
	return trace["position"];
}

// A full screen tint for the sky events (CoD4 MP has no sky or sun dvars a mod can change on the
// server, so the sky look is fog + this overlay). Call overlay_off(h, time) to fade it out and delete it.
overlay(r, g, b, alpha, time)
{
	h = newHudElem();
	h.x = 0;
	h.y = 0;
	h.horzAlign = "fullscreen";
	h.vertAlign = "fullscreen";
	h.sort = -10;
	h.hideWhenInMenu = true;
	h.color = (r, g, b);
	h.alpha = 0;
	h setShader("white", 640, 480);
	h fadeOverTime(time);
	h.alpha = alpha;
	return h;
}

overlay_off(h, time)
{
	if(!isDefined(h))
		return;
	h fadeOverTime(time);
	h.alpha = 0;
	wait time;
	h destroy();
}

// spec is "near far r g b"
set_fog(spec, time)
{
	f = strTok(spec, " ");
	if(f.size >= 5)
		setExpFog(int(f[0]), int(f[1]), float(f[2]), float(f[3]), float(f[4]), time);
}

// back to the map's normal fog (btd_fog, set by _night.gsc)
restore_fog(time)
{
	btd_general\_night::apply_fog(time);
}
