//================================================================================================
// File Name  : _ev_bloodmoon.gsc
// File Info  : Random event "Blood Moon" (registered in _events.gsc). The sky and fog turn red for
//              the whole wave: zombies are faster and tougher, and everything that pays out
//              (btd_reward_pct: kill XP and currency) pays double. Ends when the wave is defeated.
//
// Dvars (btd_settings.cfg):
//   btd_bloodmoon_speed    added to the zombie speed (btd_zomspeed, 10 is the fastest PeZBOT uses)   default 2
//   btd_bloodmoon_health   zombie health in percent                                                 default 150
//   btd_bloodmoon_reward   reward in percent of the normal reward                                   default 200
//   btd_bloodmoon_dark     black screen overlay in percent (darkens the map)                         default 35
//   btd_bloodmoon_red      red screen overlay in percent (red sky look)                              default 25
//   btd_bloodmoon_fog      red fog "near far r g b" (r g b 0 to 1)                                  default "100 1800 0.45 0 0"
//
// Sky: red fog plus a dark and a red full screen tint. A real red sky needs a vision file or a sky model in
// the mod (the server can not change sun or sky dvars of the map); replace later.
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.bm_speed = createdvar("btd_bloodmoon_speed", 2, 0, 10, "int");
	level.bm_health = createdvar("btd_bloodmoon_health", 150, 100, 1000, "int");
	level.bm_reward = createdvar("btd_bloodmoon_reward", 200, 100, 1000, "int");
	level.bm_dark = createdvar("btd_bloodmoon_dark", 35, 0, 90, "int");
	level.bm_red = createdvar("btd_bloodmoon_red", 25, 0, 90, "int");
	level.bm_fog = createdvar("btd_bloodmoon_fog", "100 1800 0.45 0 0", "", "", "string");
}

run(wave)
{
	iPrintlnBold("^1BLOOD MOON ^7rises! Zombies are faster and tougher, but everything pays double.");

	speed = level.zomspeed;
	health = level.zommaxhealth;
	reward = level.btd_reward_pct;

	level.zomspeed = speed + level.bm_speed;
	level.zommaxhealth = int(health * level.bm_health / 100.0);
	level.btd_reward_pct = int(reward * level.bm_reward / 100.0);

	btd_zombies\_events::set_fog(level.bm_fog, 3);
	dark = btd_zombies\_events::overlay(0, 0, 0, level.bm_dark / 100.0, 3);
	red = btd_zombies\_events::overlay(0.6, 0, 0, level.bm_red / 100.0, 3);

	level waittill("wave_end");

	level.zomspeed = speed;
	level.zommaxhealth = health;
	level.btd_reward_pct = reward;

	btd_zombies\_events::restore_fog(3);
	level thread btd_zombies\_events::overlay_off(dark, 3);
	level thread btd_zombies\_events::overlay_off(red, 3);
	iPrintlnBold("^1The Blood Moon sets.");
}
