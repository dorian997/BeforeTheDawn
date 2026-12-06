//================================================================================================
// File Name  : _ev_supply.gsc
// File Info  : Random event "Supply Drop" (registered in _events.gsc). After a short warning a crate
//              comes down on a parachute at a random spot of the map (the map's spawn points), with a
//              waypoint marker for everybody. The first player who walks up to it opens it: max ammo
//              for all weapons, a medpack (and full health) or a random weapon from btd_supply_weapons.
//              It stays btd_supply_stay seconds on the ground.
//
// Dvars (btd_settings.cfg):
//   btd_supply_delay       seconds from the warning until the crate starts to fall          default 5
//   btd_supply_fall        seconds the crate needs to land                                  default 8
//   btd_supply_stay        seconds it stays on the ground                                   default 60
//   btd_supply_weapons     stock weapons the crate can hold (space separated)               default "m4_mp ak47_mp mp5_mp m1014_mp saw_mp"
//   btd_supply_custom_models   1 = use btd_supplycrate and btd_parachute (must be in mod.ff) default 0
//
// Models (Meshy, custom_bosses/): btd_supplycrate (90 x 63 x 63, origin on the floor) and btd_parachute
// (canopy 250 wide, 332 high, origin at the bottom, it is linked 35 above the crate). Placeholder without
// them: the ammo crate model (com_bomb_objective), no parachute.
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.sd_delay = createdvar("btd_supply_delay", 5, 0, 60, "int");
	level.sd_fall = createdvar("btd_supply_fall", 8, 2, 30, "int");
	level.sd_stay = createdvar("btd_supply_stay", 60, 10, 600, "int");
	level.sd_weapons = strTok(createdvar("btd_supply_weapons", "m4_mp ak47_mp mp5_mp m1014_mp saw_mp", "", "", "string"), " ");
	level.sd_custom = createdvar("btd_supply_custom_models", 0, 0, 1, "int");

	level.sd_crate_model = "com_bomb_objective";
	level.sd_chute_model = undefined;
	if(level.sd_custom)
	{
		level.sd_crate_model = "btd_supplycrate";
		level.sd_chute_model = "btd_parachute";
		precacheModel(level.sd_chute_model);
	}
	precacheModel(level.sd_crate_model);
	precacheShader("waypoint_ammo_box");
	for(i = 0; i < level.sd_weapons.size; i++)
		precacheItem(level.sd_weapons[i]);
}

run(wave)
{
	spot = btd_zombies\_events::random_ground_point();
	if(!isDefined(spot))
		return;

	iPrintlnBold("^3SUPPLY DROP ^7inbound! Look for the marker.");
	wait level.sd_delay;
	if(level.status != "play")
		return;

	crate = spawn("script_model", spot + (0, 0, 2500));
	crate setModel(level.sd_crate_model);
	crate.angles = (0, randomInt(360), 0);
	chute = undefined;
	if(isDefined(level.sd_chute_model))
	{
		chute = spawn("script_model", crate.origin);
		chute setModel(level.sd_chute_model);
		chute linkTo(crate, "", (0, 0, 35), (0, 0, 0));	// the payload box of the model sits inside the crate
	}

	marker = newHudElem();
	marker.hideWhenInMenu = true;
	marker setTargetEnt(crate);
	marker.sort = 1;
	marker setWayPoint(true, "waypoint_ammo_box");

	crate moveTo(spot + (0, 0, 2), level.sd_fall);
	wait level.sd_fall;
	if(isDefined(chute))
		chute delete();

	iPrintlnBold("^3The supply drop has landed!");
	taker = undefined;
	left = level.sd_stay;
	while(left > 0 && !isDefined(taker))
	{
		wait 0.2;
		left -= 0.2;
		players = btd_zombies\_events::playing_players();
		for(i = 0; i < players.size; i++)
		{
			if(isDefined(players[i].btd_loadtest_bot) && players[i].btd_loadtest_bot)
				continue;
			if(distance(players[i].origin, spot) < 90)
			{
				taker = players[i];
				break;
			}
		}
	}

	marker destroy();
	crate delete();
	if(isDefined(taker))
	{
		taker give_reward();
		iPrintlnBold("^3" + taker.name + " ^7opened the supply drop.");
	}
	else
		iPrintlnBold("^3The supply drop was not claimed and is gone.");
}

// ammo, a medpack or a weapon
give_reward()
{
	kind = randomInt(3);
	if(kind == 1 && btd_general\_hardcore::no_healing())	// no medpack drop in hardcore
		kind = 2;
	self playLocalSound("weap_pickup");
	if(kind == 0)
	{
		weapons = self getWeaponsList();
		for(i = 0; i < weapons.size; i++)
		{
			if(weapons[i] != "none")
				self btd_general\_hardcore::give_ammo(weapons[i]);
		}
		self iPrintLnBold("^2Supply drop: max ammo");
	}
	else if(kind == 1)
	{
		self btd_lobby\_abilities::give_medpacks(1);
		self.health = self.maxhealth;
		self iPrintLnBold("^2Supply drop: medpack and full health");
	}
	else
	{
		w = level.sd_weapons[randomInt(level.sd_weapons.size)];
		self giveWeapon(w);
		self btd_general\_hardcore::give_ammo(w);
		self switchToWeapon(w);
		self iPrintLnBold("^2Supply drop: weapon");
	}
}
