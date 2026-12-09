//================================================================================================
// File Name  : _charger.gsc
// File Info  : Charger zombie. Every btd_charger_every zombies of a wave one of them is a Charger.
//              It walks at medium speed with the normal PeZBOT AI. When it sees a player at range it
//              roars (short wind-up), then charges in a straight line at the spot where the player
//              stood. It hits the first player in its way hard. If it misses (reaches the end of the
//              charge or runs into a wall) it is stunned for a few seconds and takes extra damage.
//
//              A Charger is a normal PeZBOT zombie (level.zombies, k3\_zombie::dmg for health, headshots
//              and the reward). Health and damage come from level.zommaxhealth and level.zomdmg, so
//              they scale with the difficulty like every other zombie.
//
// Dvars (btd_settings.cfg):
//   btd_charger_every       one Charger per this many zombies (0 = no Chargers)          default 15
//   btd_charger_wave        first wave with Chargers                                      default 1
//   btd_charger_health      health in percent of a normal zombie                          default 200
//   btd_charger_speed       walking speed in percent of a normal zombie                   default 110
//   btd_charger_charge_speed charge speed, units per 0.05 s (a normal zombie walks at 8)  default 22
//   btd_charger_dmg         charge hit damage, times a normal zombie hit (btd_zomdmg)     default 8
//   btd_charger_range_min   closest and furthest distance it starts a charge from         default 300
//   btd_charger_range_max                                                                  default 900
//   btd_charger_cooldown    seconds between two charges                                   default 6
//   btd_charger_stun        seconds stunned after a miss                                  default 4
//   btd_charger_vuln        damage taken while stunned, in percent                        default 200
//
// Model: with btd_custom_bosses 1 the Meshy model btd_charger (flipbook animation, _zomanim.gsc, built by
// tools/boss/zombie_rig.py), with 0 the normal "zombie" model.
// Effects: one-shot playfx only (no looping fx, no extra sounds), see "too many FX sounds 32".
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.charger_every = createdvar("btd_charger_every", 15, 0, 1000, "int");
	level.charger_wave = createdvar("btd_charger_wave", 1, 1, 50, "int");
	level.charger_health_pct = createdvar("btd_charger_health", 200, 10, 5000, "int");
	level.charger_speed_pct = createdvar("btd_charger_speed", 110, 20, 300, "int");
	level.charger_cspeed = createdvar("btd_charger_charge_speed", 22, 5, 60, "int");
	level.charger_dmg = createdvar("btd_charger_dmg", 8, 1, 500, "int");
	level.charger_rmin = createdvar("btd_charger_range_min", 300, 50, 5000, "int");
	level.charger_rmax = createdvar("btd_charger_range_max", 900, 100, 5000, "int");
	level.charger_cooldown = createdvar("btd_charger_cooldown", 6, 1, 120, "int");
	level.charger_stun = createdvar("btd_charger_stun", 4, 1, 60, "int");
	level.charger_vuln = createdvar("btd_charger_vuln", 200, 100, 1000, "int");
	level.charger_slots = 0;
	// btd_custom_bosses 1 = the Meshy model btd_charger (must be built into mod.ff), 0 = the normal zombie model
	level.charger_custom = getDvarInt("btd_custom_bosses");
	level.charger_model = "zombie";
	if(level.charger_custom)
	{
		level.charger_model = "btd_charger";
		precacheModel(level.charger_model);
	}
	level.charger_fx = loadfx("misc/light_c4_blink");	// one-shot light, no loop
}

// called once per normal zombie slot: true for every btd_charger_every-th slot
want(wave)
{
	if(!level.charger_every || wave < level.charger_wave)
		return false;
	level.charger_slots++;
	if(level.charger_slots < level.charger_every)
		return false;
	level.charger_slots = 0;
	return true;
}

// spawns a Charger like k3\_zombie::spawnzombie; the caller then starts PeZBOT on it and calls start()
spawn_charger()
{
	health = int(level.zommaxhealth * level.charger_health_pct / 100.0);
	if(health < 1)
		health = 1;
	if(level.charger_custom)
	{
		zom = k3\_zombie::spawnzombie(health, level.charger_model);	// own model: no limb parts, animated by _zomanim.gsc
		if(isDefined(zom))
			zom thread btd_zombies\_zomanim::init_parts("tag_arm_", 11);
	}
	else
		zom = k3\_zombie::spawnzombie(health);
	if(!isDefined(zom))
		return undefined;

	zom.name = "^1A Charger";
	zom.ischarger = true;
	zom.bossbusy = false;
	zom.holdstill = false;
	zom.vulnuntil = 0;
	zom.vulnpct = level.charger_vuln;

	// read by svr\PeZBOT.gsc
	speed = int(level.zomspeed * level.charger_speed_pct / 100.0);
	if(speed < 1)
		speed = 1;
	zom.movespeed = speed;
	return zom;
}

// after svr\PeZBOT::Connected
start()
{
	self thread think();
}

think()
{
	self endon("death");
	wait 1;
	self.nextcharge = gettime() + 2000;
	self.nextswing = 0;

	for(;;)
	{
		wait 0.2;

		// custom model: the arms swing when a player is in reach (the damage itself is done by PeZBOT)
		if(level.charger_custom && isDefined(self.bestTarget) && gettime() >= self.nextswing && distance2D(self.bestTarget.origin, self.origin) < 90)
		{
			self.nextswing = gettime() + 1200;
			self thread btd_zombies\_zomanim::play("tag_arm_", 2, 8, 0.06);
		}
		if(gettime() < self.nextcharge)
			continue;
		target = self.bestTarget;
		if(!isDefined(target) || !isDefined(target.sessionstate) || target.sessionstate != "playing")
			continue;

		d = distance2D(target.origin, self.origin);
		if(d < level.charger_rmin || d > level.charger_rmax)
			continue;
		if(!sightTracePassed(self.origin + (0,0,50), target getEye(), false, self))
			continue;

		self charge(target);
	}
}

charge(target)
{
	self.holdstill = true;
	btd_zombies\_boss::set_busy(true);

	// wind-up: stops, faces the player, a light flashes
	self playSound("zom_attack");
	playfx(level.charger_fx, self.origin + (0,0,70));
	if(level.charger_custom)
	{
		self.animlock = false;
		self btd_zombies\_zomanim::hold("tag_arm_", 11);	// roar
	}
	elapsed = 0;
	while(elapsed < 0.8)
	{
		if(isDefined(target) && isDefined(target.sessionstate) && target.sessionstate == "playing")
			self face(target.origin);
		wait 0.05;
		elapsed += 0.05;
	}

	if(level.charger_custom)
		self btd_zombies\_zomanim::set_frame("tag_arm_", 9);	// arms swept back

	// the charge goes where the player stood when it started
	dir = anglesToForward(self.angles);
	dir = vectorNormalize((dir[0], dir[1], 0));
	maxsteps = int((level.charger_rmax + 300) / level.charger_cspeed);
	hit = false;

	for(i = 0; i < maxsteps && !hit; i++)
	{
		next = self.origin + dir * level.charger_cspeed;
		trace = bulletTrace(self.origin + (0,0,30), next + dir * 30 + (0,0,30), false, self);
		if(trace["fraction"] < 1)
			break;	// wall

		self.origin = next;
		self.currentsurface = "default";

		players = btd_zombies\_boss::playing_players();
		for(j = 0; j < players.size; j++)
		{
			p = players[j];
			if(distance2D(p.origin, self.origin) > 60 || abs(p.origin[2] - self.origin[2]) > 80)
				continue;
			hit = true;
			dmg = int(level.zomdmg * level.charger_dmg);
			if(dmg < 1)
				dmg = 1;
			p thread [[level.callbackPlayerDamage]](self, self, dmg, 0, "MOD_MELEE", "", p.origin, dir, "none", 0);
			playfx(level.fx_gib, p.origin + (0,0,45));
			break;
		}
		wait 0.05;
	}

	if(hit)
	{
		wait 1;		// catches its breath
	}
	else
	{
		// missed: stunned and vulnerable
		self.vulnuntil = gettime() + level.charger_stun * 1000;
		self.name = "^3A Stunned Charger";
		if(level.charger_custom)
		{
			self btd_zombies\_zomanim::set_frame("tag_arm_", 10);	// arms dangle
			self.animhold = true;
		}
		pulses = level.charger_stun;
		for(i = 0; i < pulses; i++)
		{
			playfx(level.charger_fx, self.origin + (0,0,70));
			wait 1;
		}
		self.name = "^1A Charger";
		if(level.charger_custom)
			self.animhold = false;
	}

	if(level.charger_custom)
		self btd_zombies\_zomanim::release("tag_arm_");
	self.nextcharge = gettime() + level.charger_cooldown * 1000;
	self.holdstill = false;
	btd_zombies\_boss::set_busy(false);
}

face(pos)
{
	angles = vectorToAngles(pos - self.origin);
	self.angles = (0, angles[1], 0);
}
