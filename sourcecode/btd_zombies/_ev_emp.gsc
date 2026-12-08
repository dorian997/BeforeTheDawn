//================================================================================================
// File Name  : _ev_emp.gsc
// File Info  : Random event "EMP Storm" (registered in _events.gsc) for btd_emp_time seconds. The sky
//              turns blue and flickers with electric flashes. While it lasts level.emp_active is true:
//              the class ability HUD is hidden, ability keys do nothing ("abilities offline"), and
//              sentry turrets and tesla coils stop firing (btd_lobby\_abilities.gsc checks the flag).
//              Passive abilities and weapons are not affected.
//
// Dvars (btd_settings.cfg):
//   btd_emp_time    seconds the storm lasts                                              default 30
//   btd_emp_tint    blue screen overlay in percent                                       default 20
//   btd_emp_fog     blue fog "near far r g b"                                            default "100 2500 0.1 0.2 0.5"
//
// Placeholder: stock fx (ui_pickup_available glow) for the sparks and white flashes of the overlay.
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.emp_time = createdvar("btd_emp_time", 30, 5, 300, "int");
	level.emp_tint = createdvar("btd_emp_tint", 20, 0, 90, "int");
	level.emp_fog = createdvar("btd_emp_fog", "100 2500 0.1 0.2 0.5", "", "", "string");
}

run(wave)
{
	iPrintlnBold("^5EMP STORM! ^7Abilities and turrets are offline for " + level.emp_time + " seconds!");
	level.emp_active = true;

	btd_zombies\_events::set_fog(level.emp_fog, 2);
	tint = btd_zombies\_events::overlay(0.1, 0.3, 1, level.emp_tint / 100.0, 2);

	end = gettime() + level.emp_time * 1000;
	while(gettime() < end)
	{
		wait 0.5 + randomInt(15) / 10.0;
		flash(tint);
	}

	level.emp_active = false;
	btd_zombies\_events::restore_fog(2);
	level thread btd_zombies\_events::overlay_off(tint, 2);
	iPrintlnBold("^5The EMP storm has passed. Abilities are back online.");
}

// a flash of lightning: bright overlay for a moment and sparks above random players
flash(tint)
{
	white = btd_zombies\_events::overlay(0.8, 0.9, 1, 0.45, 0.05);
	players = btd_zombies\_events::playing_players();
	for(i = 0; i < players.size && i < 4; i++)
	{
		o = players[randomInt(players.size)].origin;
		btd_lobby\_common::fx_pulse(level.btd_fx_shock, o + (randomInt(400) - 200, randomInt(400) - 200, 40 + randomInt(60)));
	}
	earthquake(0.2, 0.4, btd_general\_night::map_center(), 5000);
	wait 0.1;
	level thread btd_zombies\_events::overlay_off(white, 0.25);
}
