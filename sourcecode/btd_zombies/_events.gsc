//================================================================================================
// File Name  : _events.gsc
// File Info  : Random events. At the start of every wave (called from the survival wave loop right
//              before "wave_start") the game rolls once for a random event. The chance depends on the
//              match difficulty tier, a wave gets at most one event.
//
//              Events are in a registry, so a new event is one register() line in init() plus its own
//              file with a run(wave) function. Per event dvars are read by the registry itself:
//                btd_event_<id>_chance_<tier>   percent chance per wave, tier = easy, medium, hard, hardcore
//
//              Tier comes from the match difficulty (btd_reward_pct set by the lobby: 50 = Easy,
//              100 = Normal/medium, 150 = Hard, 200 = Nightmare/hardcore) unless btd_event_tier is 0 to 3
//              (0 easy, 1 medium, 2 hard, 3 hardcore), -1 = automatic.
//
// Dvars (btd_settings.cfg):
//   btd_events          1 = random events on                                  default 1
//   btd_event_minwave   first wave that can have an event                     default 2
//   btd_event_tier      -1 auto, 0 to 3 force a tier                          default -1
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.events_on = createdvar("btd_events", 1, 0, 1, "int");
	level.event_minwave = createdvar("btd_event_minwave", 2, 1, 50, "int");
	level.event_tier_force = createdvar("btd_event_tier", -1, -1, 3, "int");
	level.event_active = false;
	level.events = [];

	// id, name, chances (easy, medium, hard, hardcore), function
	register("alienship", "Alien Mothership", 5, 10, 20, 35, btd_zombies\_alienship::run);
	btd_zombies\_alienship::init();
}

register(id, name, easy, medium, hard, hardcore, func)
{
	e = spawnstruct();
	e.id = id;
	e.name = name;
	e.chance = [];
	e.chance[0] = createdvar("btd_event_" + id + "_chance_easy", easy, 0, 100, "int");
	e.chance[1] = createdvar("btd_event_" + id + "_chance_medium", medium, 0, 100, "int");
	e.chance[2] = createdvar("btd_event_" + id + "_chance_hard", hard, 0, 100, "int");
	e.chance[3] = createdvar("btd_event_" + id + "_chance_hardcore", hardcore, 0, 100, "int");
	e.func = func;
	level.events[level.events.size] = e;
}

tier()
{
	if(level.event_tier_force >= 0)
		return level.event_tier_force;
	r = getDvarInt("btd_reward_pct");
	if(r <= 0 || r == 100)
		return 1;
	if(r < 100)
		return 0;
	if(r <= 150)
		return 2;
	return 3;
}

// called at the start of a wave; starts at most one event
wave_begin(wave)
{
	if(!level.events_on || wave < level.event_minwave || level.event_active)
		return;

	t = tier();
	// random start so events do not always win in registry order
	start = randomInt(level.events.size);
	for(i = 0; i < level.events.size; i++)
	{
		e = level.events[(start + i) % level.events.size];
		if(randomInt(100) < e.chance[t])
		{
			level.event_active = true;
			level thread run_event(e, wave);
			return;
		}
	}
}

run_event(e, wave)
{
	[[e.func]](wave);
	level.event_active = false;
}
