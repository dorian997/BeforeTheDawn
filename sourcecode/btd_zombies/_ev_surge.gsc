//================================================================================================
// File Name  : _ev_surge.gsc
// File Info  : Random event "Zombie Surge" (registered in _events.gsc). For a number of seconds the
//              zombies of the wave spawn twice as fast (the wait between two spawns is multiplied by
//              btd_surge_rate), but every zombie that spawns in that time has only half health
//              (btd_surge_health). Zombies that spawned before or after the surge keep their normal
//              health. Rewards are not changed. The surge ends early when the wave is defeated. It only
//              uses the zombie slots the wave already has (the 250 limit still applies), no extra FX.
//
// Dvars (btd_settings.cfg):
//   btd_surge_time     seconds the surge lasts, by difficulty "Easy Normal Hard Nightmare Insane"   default "25 30 35 40 45"
//   btd_surge_rate     spawn wait multiplier (0.5 = twice as fast)                                  default 0.5
//   btd_surge_health   health of zombies spawned during the surge, in percent                       default 50
//==============================================================================================

#include btd_general\_dvardef;

init()
{
	level.sg_time = createdvar("btd_surge_time", "25 30 35 40 45", "", "", "string");
	level.sg_rate = createdvar("btd_surge_rate", 0.5, 0.1, 1, "float");
	level.sg_health = createdvar("btd_surge_health", 50, 10, 100, "int");
}

run(wave)
{
	secs = int(btd_zombies\_events::tier_value(level.sg_time));
	if(secs < 5)
		secs = 30;

	health = level.zommaxhealth;
	level.zomspawn_scale = level.sg_rate;
	level.zommaxhealth = int(health * level.sg_health / 100.0);
	if(level.zommaxhealth < 1)
		level.zommaxhealth = 1;

	iPrintlnBold("^1ZOMBIE SURGE! ^7They come twice as fast for " + secs + " seconds, but they are frail!");

	level thread surge_timer(secs);
	level thread surge_wave_end();
	level waittill("surge_stop");

	level.zomspawn_scale = 1;
	level.zommaxhealth = health;
	iPrintlnBold("^1The surge is over.");
}

surge_timer(secs)
{
	level endon("surge_stop");
	wait secs;
	level notify("surge_stop");
}

surge_wave_end()
{
	level endon("surge_stop");
	level waittill("wave_end");
	level notify("surge_stop");
}
