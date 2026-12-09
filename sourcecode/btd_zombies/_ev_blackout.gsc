//================================================================================================
// File Name  : _ev_blackout.gsc
// File Info  : Random event "Blackout" (registered in _events.gsc). For the whole wave the lights go
//              out: the screen is almost black (vision file) with black fog, so the night vision
//              (the player's own nightvision key) is the main way to see. While it lasts the night
//              vision uses a bright green vision file. The zombies are 10 percent faster
//              (btd_blackout_speed). Ends when the wave is defeated, then the map's normal fog and
//              vision come back. No entities and no FX.
//
// Dvars (btd_settings.cfg):
//   btd_blackout_speed    zombie speed in percent of normal                                             default 110
//   btd_blackout_fog      black fog distance (far) by difficulty "Easy Normal Hard Nightmare Insane"    default "1400 1200 1000 850 700"
//   btd_blackout_vision   vision file when the lights are out (a dark one)                              default "blacktest"
//   btd_blackout_nvg      vision file while the night vision is on                                      default "blackout_nvg"
//
// Players who have no night vision key (a class without it) only see the HUD, so the message tells
// everybody to press it.
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.bo_speed = createdvar("btd_blackout_speed", 110, 100, 200, "int");
	level.bo_fog = createdvar("btd_blackout_fog", "1400 1200 1000 850 700", "", "", "string");
	level.bo_vision = createdvar("btd_blackout_vision", "blacktest", "", "", "string");
	level.bo_nvg = createdvar("btd_blackout_nvg", "blackout_nvg", "", "", "string");
}

run(wave)
{
	iPrintlnBold("^0BLACKOUT! ^7The lights are out. Use your ^2night vision ^7to see, and the zombies are faster!");

	speed = level.zomspeed;
	level.zomspeed = speed * level.bo_speed / 100.0;

	far = int(btd_zombies\_events::tier_value(level.bo_fog));
	setExpFog(100, far, 0, 0, 0, 3);
	visionSetNight(level.bo_nvg, 0);
	visionSetNaked(level.bo_vision, 3);

	level waittill("wave_end");

	level.zomspeed = speed;
	btd_zombies\_events::restore_fog(3);
	visionSetNight("default_night", 0);
	vis = getDvar("scr_setvisionmap");
	if(vis == "")
		vis = getDvar("mapname");
	visionSetNaked(vis, 3);
	iPrintlnBold("^7The lights are back on.");
}
