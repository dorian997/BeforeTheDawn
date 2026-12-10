//================================================================================================
// File Name  : _ev_meteors.gsc
// File Info  : Random event "Meteor Shower" (registered in _events.gsc) for btd_meteor_time seconds.
//              Meteors come down from the sky at an angle with a fire trail, every one aimed at a
//              spot near a random player. The spot is marked on the ground with a ring of lights
//              while the meteor falls, so players can run out of it. A meteor explodes with
//              btd_meteor_radius, hurting players (falloff) and zombies. Nobody gets kill credit for
//              the zombies it kills. At most btd_meteor_max meteors fall at once (one entity each).
//
// Dvars (btd_settings.cfg):
//   btd_meteor_time     seconds the shower lasts                                        default 30
//   btd_meteor_gap      seconds between two meteors (random, up to +50 %)               default 1.2
//   btd_meteor_max      most meteors in the air at once                                  default 4
//   btd_meteor_fall     seconds a meteor needs from the sky to the ground                default 2
//   btd_meteor_radius   explosion radius                                                 default 220
//   btd_meteor_dmg      damage to a player at the center (less to the edge)              default 45
//   btd_meteor_zomdmg   damage to a zombie in the radius                                 default 300
//   btd_meteor_custom_models   1 = use the model btd_meteor (must be in mod.ff)          default 0
//
// Model: btd_meteor (Meshy, custom_bosses/), about 75 units long, flies along +x with its flame tail behind.
// Placeholder without it: the cluster bomb model. The fire trail is stock fx (flamethrower fx plus smoke puffs).
//================================================================================================

#include btd_general\_dvardef;
#include btd_general\_sound_util;

init()
{
	level.mt_time = createdvar("btd_meteor_time", 30, 5, 300, "int");
	level.mt_gap = createdvar("btd_meteor_gap", 1.2, 0.3, 10, "float");
	level.mt_max = createdvar("btd_meteor_max", 4, 1, 12, "int");
	level.mt_fall = createdvar("btd_meteor_fall", 2, 1, 6, "float");
	level.mt_radius = createdvar("btd_meteor_radius", 220, 50, 600, "int");
	level.mt_dmg = createdvar("btd_meteor_dmg", 45, 0, 500, "int");
	level.mt_zomdmg = createdvar("btd_meteor_zomdmg", 300, 0, 10000, "int");
	level.mt_custom = createdvar("btd_meteor_custom_models", 0, 0, 1, "int");

	level.mt_model = level.boss_rocket_model;
	if(level.mt_custom)
		level.mt_model = "btd_meteor";
	precacheModel(level.mt_model);
	level.mt_air = 0;
}

run(wave)
{
	iPrintlnBold("^3METEOR SHOWER! ^7Watch the sky and run from the marked rings!");
	end = gettime() + level.mt_time * 1000;
	while(gettime() < end)
	{
		if(level.mt_air < level.mt_max)
			level thread meteor();
		wait level.mt_gap * (1.0 + randomInt(50) / 100.0);
	}
	while(level.mt_air > 0)
		wait 0.2;
	iPrintlnBold("^3The meteor shower is over.");
}

// a long fire trail behind the meteor: the flamethrower fx pointing back along the flight path, plus a spark
// of fire along the way. Only playfx, no entities.
fire_trail(dir)
{
	self endon("exploded");
	self endon("death");
	back = dir * -1;
	while(isDefined(self))
	{
		for(i = 0; i < 4; i++)
			btd_lobby\_common::fx_pulse(level.btd_fx_flame, self.origin + back * (i * 40), back);
		playfx(level.boss_fx_explosion, self.origin + back * 120 + (randomInt(30) - 15, randomInt(30) - 15, 0));
		wait 0.1;
	}
}

meteor()
{
	players = btd_zombies\_events::playing_players();
	if(!players.size)
		return;
	level.mt_air++;

	p = players[randomInt(players.size)];
	a = randomInt(360);
	d = 80 + randomInt(420);
	spot = p.origin + (cos(a) * d, sin(a) * d, 100);
	trace = bulletTrace(spot, spot + (0, 0, -500), false, undefined);
	spot = trace["position"];

	// comes in at an angle from high up
	from = spot + (cos(a + 180) * 1200, sin(a + 180) * 1200, 1600);
	dir = vectorNormalize(spot - from);

	rock = spawn("script_model", from);
	rock setModel(level.mt_model);
	rock.angles = vectorToAngles(dir);
	rock moveTo(spot, level.mt_fall);
	rock thread btd_zombies\_boss::rocket_trail(dir);
	rock thread fire_trail(dir);

	// the ring on the ground while it falls
	t = 0;
	while(t < level.mt_fall)
	{
		btd_lobby\_abilities::fx_ring(spot, level.mt_radius, 12);
		wait 0.5;
		t += 0.5;
	}
	wait level.mt_fall - t + 0.05;

	rock notify("exploded");
	rock delete();
	level.mt_air--;

	playfx(level.boss_fx_explosion, spot);
	earthquake(0.6, 1, spot, level.mt_radius * 3);
	thread playsoundatlocation(level.boss_snd_explosion, spot, 3);

	pl = btd_zombies\_events::playing_players();
	for(i = 0; i < pl.size; i++)
	{
		dist = distance(pl[i].origin, spot);
		if(dist > level.mt_radius)
			continue;
		dmg = int(level.mt_dmg * (1.0 - (dist / level.mt_radius) * 0.75));
		if(dmg < 1)
			continue;
		pl[i] thread [[level.callbackPlayerDamage]](pl[i], pl[i], dmg, 0, "MOD_EXPLOSIVE", "", pl[i].origin, vectorNormalize(pl[i].origin - spot), "none", 0);
	}
	if(level.mt_zomdmg > 0)
	{
		zl = btd_lobby\_abilities::zombies_near(spot, level.mt_radius, false);
		for(i = 0; i < zl.size; i++)
			zl[i] notify("damage", level.mt_zomdmg, undefined, (0, 0, 1), zl[i].origin, "MOD_EXPLOSIVE", "", "", "", 0);
	}
}
