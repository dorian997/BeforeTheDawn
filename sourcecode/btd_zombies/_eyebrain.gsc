//================================================================================================
// File Name  : _eyebrain.gsc
// File Info  : Eye Brains. Every time the Brood Mother has lost btd_eye_step (10) percent of her
//              health, a floating Eye Brain comes out of her. It has btd_eye_health (1500)
//              health, plus btd_eye_health_per_player (150) per player beyond the first. It keeps its distance from the nearest
//              player and, when it sees one, charges up for a moment (a red glow at its eye, the
//              aim still follows the player) and then fires a red ray from its eye. The ray is a
//              chain of red bars from the eye to where it hits (a wall or a player) and stays on
//              for btd_eye_beam seconds, so everybody can see where it points and step out of it.
//              The aim moves slower than a running player. A player in the ray takes damage.
//
//              Eye Brains are normal script_model zombies for the rest of the game, like flyers:
//              they are in level.zombies (the wave waits for them and the 250 zombie safety limit
//              counts them), use k3\_zombie::dmg for health, headshots and the currency/XP reward,
//              and do not use PeZBOT. No fire effects.
//
// Dvars (btd_settings.cfg):
//   btd_eye_step       Brood Mother health lost per Eye Brain, percent of her max health   default 10
//   btd_eye_health     Eye Brain health for one player (absolute)                          default 1500
//   btd_eye_health_per_player  extra health per player beyond the first                    default 150
//   btd_eye_max        most Eye Brains alive at once                                       default 6
//   btd_eye_speed      units per 0.05 s                                                    default 5
//   btd_eye_range      farthest distance it fires the ray from                             default 1500
//   btd_eye_cooldown   seconds between two rays of one Eye Brain                           default 6
//   btd_eye_charge     seconds of charging before the ray                                  default 1
//   btd_eye_beam       seconds the ray stays on                                            default 1.5
//   btd_eye_dmg        ray damage to a player in it, every 0.1 s                           default 3
//   btd_eye_track      how fast the aim follows a player, units per 0.05 s                 default 7
//   btd_eye_maxbeams   most rays on at once in the whole match (they each use up to 24 entities) default 3
//
// Placeholder: uses the normal "zombie" model and glowing dots for the ray until btd_custom_bosses is
// on (models btd_eyebrain and btd_ray).
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.eye_step = createdvar("btd_eye_step", 10, 1, 100, "int");
	level.eye_health = createdvar("btd_eye_health", 1500, 1, 1000000, "int");
	level.eye_health_pp = createdvar("btd_eye_health_per_player", 150, 0, 1000000, "int");
	level.eye_max = createdvar("btd_eye_max", 6, 0, 30, "int");
	level.eye_speed = createdvar("btd_eye_speed", 5, 1, 30, "int");
	level.eye_range = createdvar("btd_eye_range", 1500, 400, 3000, "int");
	level.eye_cooldown = createdvar("btd_eye_cooldown", 6, 1, 60, "int");
	level.eye_charge = createdvar("btd_eye_charge", 1, 0.2, 5, "float");
	level.eye_beam = createdvar("btd_eye_beam", 1.5, 0.3, 10, "float");
	level.eye_dmg = createdvar("btd_eye_dmg", 3, 0, 100, "int");
	level.eye_track = createdvar("btd_eye_track", 7, 1, 30, "int");
	level.eye_maxbeams = createdvar("btd_eye_maxbeams", 3, 1, 10, "int");

	level.eye_custom = getDvarInt("btd_custom_bosses");
	level.eye_beams = 0;
	level.eye_model = "zombie";
	level.eye_ray_model = undefined;
	if(level.eye_custom)
	{
		level.eye_model = "btd_eyebrain";
		level.eye_ray_model = "btd_ray";
		precacheModel(level.eye_ray_model);
	}
	precacheModel(level.eye_model);
	level.eye_fx_dot = loadfx("misc/light_c4_blink");	// small red light: eye glow, and the ray itself without the custom models
}

// Called by _boss.gsc after every hit on a boss that has def.eyes set.
boss_hit(boss)
{
	if(!level.eye_max || !isDefined(boss.maxhealth) || boss.maxhealth < 1)
		return;
	if(!isDefined(boss.eye_next))
		boss.eye_next = 1;

	while(boss.eye_next * level.eye_step < 100 && boss.health <= boss.maxhealth * (100 - boss.eye_next * level.eye_step) / 100.0)
	{
		boss.eye_next++;
		boss thread release();
	}
}

release()
{
	pos = self.origin + (randomInt(81) - 40, randomInt(81) - 40, 120);
	numplayers = btd_zombies\_boss::playing_players().size;
	if(numplayers < 1)
		numplayers = 1;
	spawneye(pos, level.eye_health + level.eye_health_pp * (numplayers - 1));
}

count_alive()
{
	n = 0;
	for(i = 0; i < level.zombies.size; i++)
	{
		if(isDefined(level.zombies[i]) && isDefined(level.zombies[i].iseyebrain))
			n++;
	}
	return n;
}

spawneye(origin, health)
{
	if(level.maxzombies && level.zombies.size >= level.maxzombies)
		return undefined;
	if(count_alive() >= level.eye_max)
		return undefined;
	if(health < 1)
		health = 1;

	zom = spawn("script_model", origin);
	zom setModel(level.eye_model);
	zom.angles = (0,0,0);
	zom.targetname = "zom";
	zom.name = "^1An Eye Brain";
	zom.currentsurface = "default";
	zom.wasbugged = false;
	zom.iseyebrain = true;
	zom.attacksoundplaying = false;
	zom.nextray = gettime() + 2000 + randomInt(2000);

	zom thread k3\_zombie::dmg(health);
	zom thread think();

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

// where the ray comes out: tag_flash of the model, or in front of the zombie model
eye_origin()
{
	if(level.eye_custom)
		return self getTagOrigin("tag_flash");
	return self.origin + anglesToForward(self.angles) * 20 + (0,0,60);
}

// hovers above the nearest player, closes in to ray range and backs off when a player gets too close
think()
{
	self endon("death");
	wait 0.1;

	stuck = 0;
	self.spawnz = self.origin[2];
	while(1)
	{
		wait 0.1;	// was 0.05, halves traces and entity updates with up to 6 eyes

		target = nearest_player(self.origin);
		if(!isDefined(target))
			continue;

		goal = target.origin + (0,0,140);
		if(goal[2] > self.spawnz + 700)	// never float far above where it came from (roofs, building tops)
			goal = (goal[0], goal[1], self.spawnz + 700);
		flat = distance((self.origin[0], self.origin[1], 0), (target.origin[0], target.origin[1], 0));
		dir = vectorNormalize(goal - self.origin);
		self.angles = (0, vectorToAngles(dir)[1], 0);

		// ray
		if(gettime() >= self.nextray && flat > 300 && flat < level.eye_range && level.eye_beams < level.eye_maxbeams)
		{
			if(sightTracePassed(self eye_origin(), target getEye(), false, self))
			{
				self fire_ray(target);
				self.nextray = gettime() + level.eye_cooldown * 1000 + randomInt(1500);
				continue;
			}
		}

		// movement: come closer when far, back away when close, otherwise float
		if(flat > level.eye_range * 0.6)
			move = dir;
		else if(flat < 400)
			move = vectorNormalize((self.origin[0] - target.origin[0], self.origin[1] - target.origin[1], 0.3));
		else
			continue;

		next = self.origin + move * level.eye_speed * 2;
		trace = bulletTrace(self.origin, next + move * 40, false, self);
		if(trace["fraction"] < 1)
		{
			next = self.origin + (move[0] * level.eye_speed * 0.6, move[1] * level.eye_speed * 0.6, level.eye_speed * 2);
			up = bulletTrace(self.origin, next + (0,0,30), false, self);
			if(up["fraction"] < 1)
				next = self.origin;
		}
		// stuck in geometry: after 1.5 s without moving, put it above the player in the open
		if(distanceSquared(next, self.origin) < 4 && flat > 400)
		{
			stuck++;
			if(stuck >= 15)
			{
				stuck = 0;
				free = target.origin + (0,0,140);
				if(bulletTrace(target.origin + (0,0,40), free, false, self)["fraction"] >= 1)
					next = free;
			}
		}
		else
			stuck = 0;
		self.origin = next;
		self.currentsurface = "default";
	}
}

// charge (red glow at the eye), then the ray. The aim point follows the player's eye at a limited speed.
fire_ray(target)
{
	b = spawnstruct();
	b.segs = [];
	b.removed = false;
	level.eye_beams++;
	self thread watch_ray(b);

	self.rayaim = target getEye();
	self playSound("btd_boss_brood_eyeray");

	// charge
	endtime = gettime() + int(level.eye_charge * 1000);
	nextglow = 0;
	while(gettime() < endtime)
	{
		wait 0.05;
		self aim_at(target, level.eye_track * 2);
		if(gettime() >= nextglow)
		{
			nextglow = gettime() + 250;
			btd_lobby\_common::fx_pulse(level.eye_fx_dot, self eye_origin());
		}
	}

	// ray
	endtime = gettime() + int(level.eye_beam * 1000);
	nextdmg = 0;
	tick = 0;
	while(gettime() < endtime)
	{
		wait 0.05;
		tick++;
		self aim_at(target, level.eye_track);

		start = self eye_origin();
		dir = vectorNormalize(self.rayaim - start);
		trace = bulletTrace(start, start + dir * level.eye_range, false, self);
		end = trace["position"];
		if(tick % 2 == 0 || b.segs.size == 0)	// the 24 bars are entity updates, every 0.1 s is enough
			draw_ray(b, start, end, tick);

		if(level.eye_dmg > 0 && gettime() >= nextdmg)
		{
			nextdmg = gettime() + 100;
			self ray_damage(start, end);
		}
	}

	self notify("ray_end");
	remove_ray(b);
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

// anybody close to the line from start to end takes damage, not only the target
ray_damage(start, end)
{
	v = end - start;
	vv = dot(v, v);
	if(vv < 1)
		return;

	for(i = 0; i < level.players.size; i++)
	{
		p = level.players[i];
		if(!isDefined(p) || !isDefined(p.sessionstate) || p.sessionstate != "playing")
			continue;
		pos = p.origin + (0,0,40);
		t = dot(pos - start, v) / vv;
		if(t < 0)
			t = 0;
		if(t > 1)
			t = 1;
		if(distance(start + v * t, pos) > 36)
			continue;
		p thread [[level.callbackPlayerDamage]](self, self, level.eye_dmg, 0, "MOD_EXPLOSIVE", "", pos, vectorNormalize(v), "none", 0);
	}
}

// the Eye Brain died or was removed while the ray was on
watch_ray(b)
{
	self endon("ray_end");
	self waittill("death");
	remove_ray(b);
}

remove_ray(b)
{
	if(b.removed)
		return;
	b.removed = true;
	level.eye_beams--;
	for(i = 0; i < b.segs.size; i++)
	{
		if(isDefined(b.segs[i]))
			b.segs[i] delete();
	}
	b.segs = [];
}

// red bars (btd_ray, 96 units long) end to end from start to end, or glowing dots when the models are off
draw_ray(b, start, end, tick, maxn)
{
	if(!isDefined(maxn))
		maxn = 16;
	len = distance(start, end);
	dir = vectorNormalize(end - start);

	if(!level.eye_custom)
	{
		if(tick % 4 != 0)
			return;
		n = int(len / 64);
		if(n > 24)
			n = 24;
		for(i = 0; i <= n; i++)
			btd_lobby\_common::fx_pulse(level.eye_fx_dot, start + dir * (i * 64));
		btd_lobby\_common::fx_pulse(level.eye_fx_dot, end);
		return;
	}

	n = int(len / 96) + 1;
	if(n > maxn)
		n = maxn;

	while(b.segs.size < n)
	{
		seg = spawn("script_model", start);
		seg setModel(level.eye_ray_model);
		b.segs[b.segs.size] = seg;
	}
	while(b.segs.size > n)
	{
		b.segs[b.segs.size - 1] delete();
		last = [];
		for(i = 0; i < b.segs.size - 1; i++)
			last[i] = b.segs[i];
		b.segs = last;
	}

	angles = vectorToAngles(dir);
	for(i = 0; i < n; i++)
	{
		pos = start + dir * (i * 96);
		if(i == n - 1 && i > 0)
			pos = end - dir * 96;	// the last bar ends at the hit point instead of poking through it
		b.segs[i].origin = pos;
		b.segs[i].angles = angles;
	}
}

dot(a, b)
{
	return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}
