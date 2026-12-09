//================================================================================================
// File Name  : _alienship.gsc
// File Info  : Random event "Alien Mothership" (registered in _events.gsc). A mothership arrives
//              high above the players, circles over them and launches 2 small ships per player
//              one after the other. The small ships hover around the nearest player and fire visible red rays
//              like the Eye Brain (charge, then a ray that stays on, aim slower than a running
//              player). Rays use the Eye Brain's bars and the same global ray limit
//              (btd_eye_maxbeams, level.eye_beams), so the entity budget is not exceeded.
//
//              All ships are normal script_model zombies (in level.zombies, k3\_zombie::dmg for
//              health and the currency/XP reward, counted by the 250 zombie safety limit and the
//              wave waits for them). Assumptions:
//                - players shoot them down with normal weapons, each kill pays like a zombie kill
//                  (the mothership is a tough one, btd_alien_mother_health percent of a zombie)
//                - ships that are still alive after btd_alien_stay seconds fly away and are removed
//                  without reward, so the wave can never get stuck
//
// Dvars (btd_settings.cfg):
//   btd_alien_delay          seconds after wave start before the mothership arrives         default 20
//   btd_alien_stay           seconds until remaining ships leave                            default 75
//   btd_alien_per_player     small ships launched per player in the match                  default 2
//   btd_alien_max            most small ships in one event (ray and zombie limits)         default 12
//   btd_alien_mother_health  mothership health, percent of a normal zombie                  default 3000
//   btd_alien_scout_health   small ship health, percent of a normal zombie                  default 400
//   btd_alien_speed          small ship speed, units per 0.05 s                             default 6
//   btd_alien_cooldown       seconds between two rays of one small ship                     default 5
//   btd_alien_charge / _beam charge and ray seconds                                         default 1 / 1.5
//   btd_alien_dmg            ray damage every 0.1 s                                         default 4
//   btd_alien_track          aim speed, units per 0.05 s                                    default 7
//   btd_alien_range          farthest ray distance                                          default 1800
//   btd_alien_custom_models  1 = use the Meshy models below (must be in the mod)            default 0
//
// Models (Meshy, built by tools/boss/boss_flipbook.py alien_mothership / alien_scout, in custom_bosses/):
//   btd_alien_mothership   saucer, 500 units wide, 340 high, origin in the middle
//   btd_alien_scout        fighter, 90 long, 143 wide, tag_flash at the nose is where the ray comes out
//   btd_ray                existing ray bar (used by the Eye Brain)
// With btd_alien_custom_models 0 both are the placeholder "zombie" model (a server whose mod.ff does not
// have the models crashes on precache, so only turn it on after the models are built into mod.ff).
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.alien_delay = createdvar("btd_alien_delay", 20, 0, 300, "int");
	level.alien_stay = createdvar("btd_alien_stay", 75, 20, 600, "int");
	level.alien_per_player = createdvar("btd_alien_per_player", 2, 1, 6, "int");
	level.alien_max = createdvar("btd_alien_max", 12, 1, 24, "int");
	level.alien_mother_pct = createdvar("btd_alien_mother_health", 3000, 100, 100000, "int");
	level.alien_scout_pct = createdvar("btd_alien_scout_health", 400, 10, 100000, "int");
	level.alien_speed = createdvar("btd_alien_speed", 6, 1, 30, "int");
	level.alien_cooldown = createdvar("btd_alien_cooldown", 5, 1, 60, "int");
	level.alien_charge = createdvar("btd_alien_charge", 1, 0.2, 5, "float");
	level.alien_beam = createdvar("btd_alien_beam", 1.5, 0.3, 10, "float");
	level.alien_dmg = createdvar("btd_alien_dmg", 4, 0, 100, "int");
	level.alien_track = createdvar("btd_alien_track", 7, 1, 30, "int");
	level.alien_range = createdvar("btd_alien_range", 1800, 400, 3000, "int");
	level.alien_custom = createdvar("btd_alien_custom_models", 0, 0, 1, "int");

	level.alien_mother_model = "zombie";
	level.alien_scout_model = "zombie";
	if(level.alien_custom)
	{
		level.alien_mother_model = "btd_alien_mothership";
		level.alien_scout_model = "btd_alien_scout";
	}
	precacheModel(level.alien_mother_model);
	precacheModel(level.alien_scout_model);
}

run(wave)
{
	iPrintlnBold("^5ALIEN MOTHERSHIP ^7APPROACHING!");
	wait level.alien_delay;
	if(level.status != "play")
		return;	// the wave was already cleared

	// room for the mothership and at least one small ship
	if(level.maxzombies && level.zombies.size + 2 > level.maxzombies)
		return;
	if(!isDefined(nearest_player((0,0,0))))
		return;

	level.alien_gone = false;
	if(!isDefined(level.alien_id))
		level.alien_id = 0;
	level.alien_id++;
	level thread leave_timer(level.alien_id);

	mother = spawn_ship(true, undefined);
	if(!isDefined(mother))
		return;
	iPrintlnBold("^5ALIEN MOTHERSHIP ^7has arrived! Shoot down its ships!");

	// 2 small ships per player (counted when the mothership has arrived), at least 2, capped by btd_alien_max
	n = level.alien_per_player * btd_zombies\_events::playing_players().size;
	if(n < level.alien_per_player)
		n = level.alien_per_player;
	if(n > level.alien_max)
		n = level.alien_max;

	scouts = [];
	for(i = 0; i < n; i++)
	{
		wait 3;
		if(!isDefined(mother))
			break;	// shot down before it launched everything
		if(level.alien_gone)
			break;
		s = spawn_ship(false, mother.origin);
		if(isDefined(s))
		{
			s.slot = i;
			s.slots = n;
		}
	}

	// the event is over when the ships are dead or gone
	while(!level.alien_gone && count_ships() > 0)
		wait 0.5;

	if(level.alien_gone)
		iPrintlnBold("^5The alien ships have retreated.");
	else
		iPrintlnBold("^2The alien ships have been destroyed!");
	level.alien_id++;	// the leave timer of this event must not hit the next one
}

leave_timer(id)
{
	wait level.alien_stay;
	if(level.alien_id != id)
		return;
	level.alien_gone = true;
	for(i = 0; i < level.zombies.size; i++)
	{
		if(isDefined(level.zombies[i]) && isDefined(level.zombies[i].isalien))
			level.zombies[i] thread leave();
	}
}

count_ships()
{
	n = 0;
	for(i = 0; i < level.zombies.size; i++)
	{
		if(isDefined(level.zombies[i]) && isDefined(level.zombies[i].isalien))
			n++;
	}
	return n;
}

spawn_ship(ismother, from)
{
	if(level.maxzombies && level.zombies.size >= level.maxzombies)
		return undefined;

	target = nearest_player((0,0,0));
	if(ismother)
	{
		ang = randomInt(360);
		origin = target.origin + anglesToForward((0, ang, 0)) * 1400 + (0,0,800);
		model = level.alien_mother_model;
		health = level.zommaxhealth * level.alien_mother_pct / 100.0;
	}
	else
	{
		origin = from + (0,0,-180);	// under the saucer
		model = level.alien_scout_model;
		health = level.zommaxhealth * level.alien_scout_pct / 100.0;
	}

	zom = spawn("script_model", origin);
	zom setModel(model);
	zom.angles = (0,0,0);
	zom.targetname = "zom";
	zom.name = "^5An Alien Ship";
	zom.currentsurface = "default";
	zom.wasbugged = false;
	zom.isalien = true;
	zom.ismother = ismother;
	zom.attacksoundplaying = false;
	zom.nextray = gettime() + 2000 + randomInt(2000);
	zom.orbit = randomInt(360);
	zom.slot = 0;
	zom.slots = 1;

	zom thread k3\_zombie::dmg(int(health));
	if(ismother)
		zom thread mother_think();
	else
		zom thread scout_think();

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

// one step towards a point, over or around things in the way
step_to(goal, speed)
{
	d = distance(self.origin, goal);
	if(d < speed)
		return;
	dir = vectorNormalize(goal - self.origin);
	next = self.origin + dir * speed;
	trace = bulletTrace(self.origin, next + dir * 40, false, self);
	if(trace["fraction"] < 1)
	{
		next = self.origin + (dir[0] * speed * 0.3, dir[1] * speed * 0.3, speed);
		up = bulletTrace(self.origin, next + (0,0,30), false, self);
		if(up["fraction"] < 1)
			next = self.origin;
	}
	self.origin = next;
	self.currentsurface = "default";
}

// the mothership circles slowly high above the nearest player
mother_think()
{
	self endon("death");
	wait 0.1;
	while(1)
	{
		wait 0.05;
		target = nearest_player(self.origin);
		if(!isDefined(target))
			continue;
		self.orbit += 0.3;
		goal = target.origin + anglesToForward((0, self.orbit, 0)) * 900 + (0,0,800);
		self.angles = (0, self.orbit + 90, 0);
		self step_to(goal, 5);
	}
}

// small ships hover around the nearest player (their own spot on a ring) and fire rays
scout_think()
{
	self endon("death");
	wait 0.1;
	while(1)
	{
		wait 0.05;
		target = nearest_player(self.origin);
		if(!isDefined(target))
			continue;

		self.orbit += 0.5;
		ring = self.orbit + self.slot * (360.0 / self.slots);
		goal = target.origin + anglesToForward((0, ring, 0)) * 700 + (0,0,260);
		dir = vectorNormalize(target.origin - self.origin);
		self.angles = (0, vectorToAngles(dir)[1], 0);

		flat = distance((self.origin[0], self.origin[1], 0), (target.origin[0], target.origin[1], 0));
		if(gettime() >= self.nextray && flat < level.alien_range && level.eye_beams < level.eye_maxbeams && !level.alien_gone)
		{
			if(sightTracePassed(self eye_origin(), target getEye(), false, self))
			{
				self fire_ray(target);
				self.nextray = gettime() + level.alien_cooldown * 1000 + randomInt(1500);
				continue;
			}
		}
		self step_to(goal, level.alien_speed);
	}
}

eye_origin()
{
	if(level.alien_custom)
		return self getTagOrigin("tag_flash");
	return self.origin + (0,0,-20);
}

fire_ray(target)
{
	b = spawnstruct();
	b.segs = [];
	b.removed = false;
	level.eye_beams++;	// shared with the Eye Brains, so the global limit counts both
	self thread watch_ray(b);

	self.rayaim = target getEye();

	endtime = gettime() + int(level.alien_charge * 1000);
	nextglow = 0;
	while(gettime() < endtime)
	{
		wait 0.05;
		self aim_at(target, level.alien_track * 2);
		if(gettime() >= nextglow)
		{
			nextglow = gettime() + 250;
			btd_lobby\_common::fx_pulse(level.eye_fx_dot, self eye_origin());
		}
	}

	endtime = gettime() + int(level.alien_beam * 1000);
	nextdmg = 0;
	tick = 0;
	while(gettime() < endtime)
	{
		wait 0.05;
		tick++;
		self aim_at(target, level.alien_track);

		start = self eye_origin();
		dir = vectorNormalize(self.rayaim - start);
		trace = bulletTrace(start, start + dir * level.alien_range, false, self);
		end = trace["position"];
		btd_zombies\_eyebrain::draw_ray(b, start, end, tick);

		if(level.alien_dmg > 0 && gettime() >= nextdmg)
		{
			nextdmg = gettime() + 100;
			self ray_damage(start, end);
		}
	}

	self notify("ray_end");
	btd_zombies\_eyebrain::remove_ray(b);
}

aim_at(target, speed)
{
	if(!isDefined(target) || !isDefined(target.sessionstate) || target.sessionstate != "playing")
		return;
	goal = target getEye();
	d = distance(self.rayaim, goal);
	if(d <= speed)
		self.rayaim = goal;
	else
		self.rayaim = self.rayaim + vectorNormalize(goal - self.rayaim) * speed;
}

ray_damage(start, end)
{
	v = end - start;
	vv = btd_zombies\_eyebrain::dot(v, v);
	if(vv < 1)
		return;

	for(i = 0; i < level.players.size; i++)
	{
		p = level.players[i];
		if(!isDefined(p) || !isDefined(p.sessionstate) || p.sessionstate != "playing")
			continue;
		pos = p.origin + (0,0,40);
		t = btd_zombies\_eyebrain::dot(pos - start, v) / vv;
		if(t < 0)
			t = 0;
		if(t > 1)
			t = 1;
		if(distance(start + v * t, pos) > 36)
			continue;
		p thread [[level.callbackPlayerDamage]](self, self, level.alien_dmg, 0, "MOD_EXPLOSIVE", "", pos, vectorNormalize(v), "none", 0);
	}
}

watch_ray(b)
{
	self endon("ray_end");
	self waittill("death");
	btd_zombies\_eyebrain::remove_ray(b);
}

// flies straight up and is removed without reward
leave()
{
	self notify("death_dmg");	// stops the damage thread: no reward, no more damage
	self.isleaving = true;
	self notify("death");
	for(i = 0; i < 60; i++)
	{
		wait 0.05;
		self.origin = self.origin + (0,0,25);
	}
	self delete();
	zombies = level.zombies;
	level.zombies = [];
	for(i = 0; i < zombies.size; i++)
	{
		if(isDefined(zombies[i]))
			level.zombies[level.zombies.size] = zombies[i];
	}
}
