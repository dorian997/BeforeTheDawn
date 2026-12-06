//================================================================================================
// File Name  : _flyer.gsc
// File Info  : Flying zombies. From wave btd_flyer_wave a part of the normal zombie slots comes
//              in as a flyer: it spawns in the air above a spawn point, hovers towards the nearest
//              player, bites up close and spits slow explosive bolts from range.
//
//              Flyers are normal script_model zombies for the rest of the game: they are in
//              level.zombies (so the wave waits for them and the 250 zombie safety limit counts
//              them), use k3\_zombie::dmg for health, headshots and the currency/XP reward, and
//              do not use PeZBOT at all (PeZBOT walks on the ground).
//
// Dvars (btd_settings.cfg):
//   btd_flyer_wave    first wave with flyers (0 = no flyers)                     default 4
//   btd_flyer_pct     chance in percent that a zombie slot becomes a flyer       default 10
//   btd_flyer_health  flyer health in percent of a normal zombie                  default 70
//   btd_flyer_speed   units per 0.05 s (about a normal zombie at 8)             default 8
//   btd_flyer_dmg     bite damage                                                 default 15
//   btd_flyer_spit    damage of the spit bolt (0 = no ranged attack)             default 25
//
// Placeholder: uses the normal "zombie" model until a flying model is in the mod.
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.flyer_wave = createdvar("btd_flyer_wave", 4, 0, 50, "int");
	level.flyer_pct = createdvar("btd_flyer_pct", 10, 0, 100, "int");
	level.flyer_health_pct = createdvar("btd_flyer_health", 70, 10, 1000, "int");
	level.flyer_speed = createdvar("btd_flyer_speed", 8, 1, 30, "int");
	level.flyer_dmg = createdvar("btd_flyer_dmg", 15, 1, 500, "int");
	level.flyer_spit = createdvar("btd_flyer_spit", 25, 0, 500, "int");
	level.flyer_model = "zombie";
}

// true when the next zombie slot of this wave should be a flyer
want_flyer(wave)
{
	if(!level.flyer_wave || wave < level.flyer_wave || !level.flyer_pct)
		return false;
	return randomInt(100) < level.flyer_pct;
}

spawnflyer()
{
	if(!level.zomspawns.size)
		return undefined;
	num = level.currentspawnnum;
	level.currentspawnnum++;
	if(level.currentspawnnum >= level.zomspawns.size)
		level.currentspawnnum = 0;

	zom = spawn("script_model", level.zomspawns[num].origin + (0,0,250));
	zom setModel(level.flyer_model);
	zom.angles = (0,0,0);
	zom.targetname = "zom";
	zom.name = "^1A Flying Zombie";
	zom.currentsurface = "default";
	zom.wasbugged = false;
	zom.isflyer = true;
	zom.attacksoundplaying = false;
	zom.nextbite = 0;
	zom.nextspit = gettime() + 3000;

	health = int(level.zommaxhealth * level.flyer_health_pct / 100.0);
	if(health < 1)
		health = 1;

	zom thread k3\_zombie::zombie_anim_lod();
	zom thread k3\_zombie::moveparts("tag_l_arm_",12);
	zom thread k3\_zombie::moveparts("tag_r_arm_",12);
	zom thread k3\_zombie::moveparts("tag_l_leg_",11);
	zom thread k3\_zombie::moveparts("tag_r_leg_",11);
	zom thread k3\_zombie::dmg(health);
	zom thread k3\_zombie::zombie_sounds();
	zom thread fly();

	level.zombies[level.zombies.size] = zom;
	return zom;
}

nearest_player(origin)
{
	best = undefined;
	bestdist = 999999999;
	for(i = 0; i < level.players.size; i++)
	{
		p = level.players[i];
		if(!isDefined(p) || !isDefined(p.sessionstate) || p.sessionstate != "playing")
			continue;
		d = distanceSquared(p.origin, origin);
		if(d < bestdist)
		{
			bestdist = d;
			best = p;
		}
	}
	return best;
}

fly()
{
	self endon("death");
	wait 0.1;

	while(1)
	{
		wait 0.05;

		target = nearest_player(self.origin);
		if(!isDefined(target))
			continue;

		// aim a bit above the head so it hovers over the player first and then dives in
		goal = target.origin + (0,0,50);
		dist = distance(self.origin, goal);
		flat = distance((self.origin[0], self.origin[1], 0), (goal[0], goal[1], 0));

		dir = vectorNormalize(goal - self.origin);
		self.angles = (0, vectorToAngles(dir)[1], 0);

		// bite
		if(dist < 70)
		{
			if(gettime() >= self.nextbite)
			{
				self.nextbite = gettime() + 1000;
				self playSound("zom_attack");
				target thread [[level.callbackPlayerDamage]](self, self, level.flyer_dmg, 0, "MOD_MELEE", "", target.origin, vectorNormalize(target.origin - self.origin), "none", 0);
			}
			continue;
		}

		// spit from range
		if(level.flyer_spit > 0 && dist > 300 && dist < 1500 && gettime() >= self.nextspit)
		{
			start = self.origin + (0,0,40);
			if(sightTracePassed(start, target getEye(), false, self))
			{
				self.nextspit = gettime() + 4000 + randomInt(2000);
				self thread btd_zombies\_boss::fire_rocket(self, start, target getEye(), 900, 120, level.flyer_spit);
			}
		}

		// when far away stay at least 150 above the target, close in come down to it
		if(flat > 400 && dir[2] < 0 && self.origin[2] < target.origin[2] + 150)
			dir = vectorNormalize((dir[0], dir[1], 0.2));

		next = self.origin + dir * level.flyer_speed;
		trace = bulletTrace(self.origin, next + dir * 40, false, self);
		if(trace["fraction"] < 1)
		{
			// something in the way (wall, roof): climb over it
			next = self.origin + (dir[0] * level.flyer_speed * 0.3, dir[1] * level.flyer_speed * 0.3, level.flyer_speed);
			up = bulletTrace(self.origin, next + (0,0,30), false, self);
			if(up["fraction"] < 1)
				next = self.origin;	// roof above too, wait for the player to move
		}
		self.origin = next;
		self.currentsurface = "default";
	}
}
