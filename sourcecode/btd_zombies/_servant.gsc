//================================================================================================
// File Name  : _servant.gsc
// File Info  : Brain Servants. The Brood Mother releases one every time she has lost btd_servant_pct
//              percent (2) of her health. A servant is a small flying brain: it races at the nearest player,
//              and when it reaches the player it bursts and infects them. An infected player takes
//              a little damage every second, is slowed and gets a blurred screen until the
//              infection runs out (reaching another servant only restarts the timer, it does not stack).
//
//              Servants are normal script_model zombies for the rest of the game, like flyers: they
//              are in level.zombies (the wave waits for them and the 250 zombie safety limit counts
//              them), use k3\_zombie::dmg for health, headshots and the currency/XP reward when
//              a player kills one, and do not use PeZBOT. A servant that bursts on a player gives
//              no reward. No fire effects.
//
// Dvars (btd_settings.cfg):
//   btd_servant_pct      percent of her max health the Brood Mother loses per released servant default 2
//   btd_servant_burst    most servants released by one hit (the rest of the damage is lost) default 4
//   btd_servant_max      most servants alive at once (0 = no servants)                  default 24
//   btd_servant_health   servant health for one player (absolute)                       default 500
//   btd_servant_health_per_player  extra health per player beyond the first             default 100
//   btd_servant_speed    units per 0.05 s (a normal zombie is 8)                        default 11
//   btd_servant_dmg      damage of the burst itself                                     default 5
//   btd_infect_time      seconds the infection lasts                                    default 10
//   btd_infect_dmg       infection damage per second (it never kills, it stops at 1 hp) default 3
//   btd_infect_slow      move speed of an infected player in percent                    default 80
//
// Placeholder: uses the normal "zombie" model until btd_custom_bosses is on (model btd_servant).
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.servant_pct = createdvar("btd_servant_pct", 2, 1, 100, "int");
	level.servant_burst = createdvar("btd_servant_burst", 4, 1, 20, "int");
	level.servant_max = createdvar("btd_servant_max", 24, 0, 100, "int");
	level.servant_health = createdvar("btd_servant_health", 500, 1, 1000000, "int");
	level.servant_health_pp = createdvar("btd_servant_health_per_player", 100, 0, 1000000, "int");
	level.servant_speed = createdvar("btd_servant_speed", 11, 1, 30, "int");
	level.servant_dmg = createdvar("btd_servant_dmg", 5, 0, 500, "int");
	level.infect_time = createdvar("btd_infect_time", 10, 1, 120, "int");
	level.infect_dmg = createdvar("btd_infect_dmg", 3, 0, 100, "int");
	level.infect_slow = createdvar("btd_infect_slow", 80, 20, 100, "int");

	level.servant_model = "zombie";
	if(getDvarInt("btd_custom_bosses"))
		level.servant_model = "btd_servant";
	precacheModel(level.servant_model);
}

// Called by _boss.gsc after every hit on a boss that has def.servants set. taken = health lost in that hit.
boss_hit(boss, taken)
{
	if(!level.servant_max || taken <= 0)
		return;
	if(!isDefined(boss.servant_acc))
		boss.servant_acc = 0;

	if(!isDefined(boss.maxhealth) || boss.maxhealth < 1)
		return;
	step = boss.maxhealth * level.servant_pct / 100.0;	// every 2 % of her health lost
	boss.servant_acc += taken;
	count = int(boss.servant_acc / step);
	if(count < 1)
		return;
	boss.servant_acc -= count * step;

	if(count > level.servant_burst)
		count = level.servant_burst;
	boss thread release(count);
}

// the servants come out of the brain, not off the ground
release(count)
{
	self endon("death");

	for(i = 0; i < count; i++)
	{
		pos = self.origin + (randomInt(81) - 40, randomInt(81) - 40, 100);
		spawnservant(pos);
		wait 0.15;
	}
}

count_alive()
{
	n = 0;
	for(i = 0; i < level.zombies.size; i++)
	{
		if(isDefined(level.zombies[i]) && isDefined(level.zombies[i].isservant))
			n++;
	}
	return n;
}

spawnservant(origin)
{
	// 250 zombie safety limit (the zombie limit includes servants) and the own limit
	if(level.maxzombies && level.zombies.size >= level.maxzombies)
		return undefined;
	if(count_alive() >= level.servant_max)
		return undefined;

	zom = spawn("script_model", origin);
	zom setModel(level.servant_model);
	zom.angles = (0,0,0);
	zom.targetname = "zom";
	zom.name = "^2A Brain Servant";
	zom.currentsurface = "default";
	zom.wasbugged = false;
	zom.isservant = true;
	zom.attacksoundplaying = false;

	numplayers = btd_zombies\_boss::playing_players().size;
	if(numplayers < 1)
		numplayers = 1;
	health = level.servant_health + level.servant_health_pp * (numplayers - 1);
	if(health < 1)
		health = 1;

	zom thread k3\_zombie::dmg(health);
	zom thread charge();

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

// flies straight at the nearest player, over obstacles, and bursts on contact
charge()
{
	self endon("death");
	wait 0.1;

	stuck = 0;
	while(1)
	{
		wait 0.1;	// was 0.05: up to 24 servants x trace + entity update 20 times a second hitched the server

		target = nearest_player(self.origin);
		if(!isDefined(target))
			continue;

		goal = target.origin + (0,0,45);
		dist = distance(self.origin, goal);

		dir = vectorNormalize(goal - self.origin);
		self.angles = (0, vectorToAngles(dir)[1], 0);

		if(dist < 55)
		{
			self burst(target);
			return;
		}

		step = level.servant_speed * 2;	// twice per move, so the speed stays the same
		if(step > dist)
			step = dist;
		next = self.origin + dir * step;
		trace = bulletTrace(self.origin, next + dir * 30, false, self);
		if(trace["fraction"] < 1)
		{
			// wall or roof in the way: climb over it
			next = self.origin + (dir[0] * step * 0.3, dir[1] * step * 0.3, step);
			up = bulletTrace(self.origin, next + (0,0,30), false, self);
			if(up["fraction"] < 1)
				next = self.origin;
		}
		// stuck (geometry, other servants): after about 1 s hop up and toward the player, after 3 s burst where it is
		if(distanceSquared(next, self.origin) < 4)
		{
			stuck++;
			if(stuck >= 30)
			{
				self burst(target);
				return;
			}
			if(stuck >= 10 && stuck % 10 == 0)
				next = self.origin + (dir[0] * 40, dir[1] * 40, 60);
		}
		else
			stuck = 0;
		self.origin = next;
		self.currentsurface = "default";
	}
}

burst(player)
{
	if(isDefined(self.bursting))
		return;
	self.bursting = true;
	if(!isDefined(player) || !isDefined(player.sessionstate) || player.sessionstate != "playing")
		player = undefined;

	if(isDefined(player) && level.servant_dmg > 0)
		player thread [[level.callbackPlayerDamage]](self, self, level.servant_dmg, 0, "MOD_EXPLOSIVE", "", player.origin, vectorNormalize(player.origin - self.origin), "none", 0);
	if(isDefined(player))
		player thread infect();
	playfx(level.fx_gib, self.origin);
	self playSound("btd_boss_brood_servant");

	// same way as a zombie that fell under the map: dies without a reward and leaves level.zombies
	self notify("damage", self.maxhealth, undefined, (0,1,0), self.origin, "MOD_SUICIDE", "", "", "", 1);
}

//================================================================================================
// Infection (runs on the player)
//================================================================================================
infect()
{
	if(!isDefined(self) || !isDefined(self.sessionstate) || self.sessionstate != "playing")
		return;

	self.btd_infect_end = gettime() + level.infect_time * 1000;
	if(isDefined(self.btd_infected))
		return;		// already infected: only the timer was restarted

	self.btd_infected = true;
	self iPrintlnBold("^2You are infected by a Brain Servant!");
	self btd_lobby\_abilities::update_speed();

	while(isDefined(self) && self.sessionstate == "playing" && gettime() < self.btd_infect_end)
	{
		self shellshock("default", 1.5);
		if(level.infect_dmg > 0 && self.health > level.infect_dmg + 1)
			self thread [[level.callbackPlayerDamage]](self, self, level.infect_dmg, 0, "MOD_EXPLOSIVE", "", self.origin, (0,0,1), "none", 0);
		wait 1;
	}

	if(!isDefined(self))
		return;
	self.btd_infected = undefined;
	self.btd_infect_end = undefined;
	if(self.sessionstate == "playing")
	{
		self iPrintln("^2The infection is gone.");
		self btd_lobby\_abilities::update_speed();
	}
}
