//================================================================================================
// File Name  : _spitter.gsc
// File Info  : Spitter zombie. Every btd_spitter_every zombies of a wave one of them is a Spitter.
//              It walks up with the normal PeZBOT AI until it has a player in sight within
//              btd_spitter_range_max, then stops and keeps its distance (backs away from a player
//              closer than btd_spitter_range_min) and spits a poison blob every few seconds. The blob
//              is a green glow that flies in a straight line to where the player stood. A player in the splash takes a little
//              damage and is poisoned: a small amount of damage every second for a few seconds
//              (poison never kills by itself, it stops at 1 hp, like the Brain Servant infection).
//              Spitters are fragile.
//
//              A Spitter is a normal PeZBOT zombie (level.zombies, k3\_zombie::dmg for health, headshots
//              and the reward). Health and damage come from level.zommaxhealth and level.zomdmg, so
//              they scale with the difficulty like every other zombie.
//
// Dvars (btd_settings.cfg):
//   btd_spitter_every       one Spitter per this many zombies (0 = no Spitters)         default 20
//   btd_spitter_wave        first wave with Spitters                                     default 1
//   btd_spitter_health      health in percent of a normal zombie                         default 40
//   btd_spitter_range_min   backs away from players closer than this                     default 350
//   btd_spitter_range_max   stops and spits from this far                                default 800
//   btd_spitter_cooldown    seconds between two spits                                    default 4
//   btd_spitter_speed       blob speed, units per second                                 default 600
//   btd_spitter_dmg         splash damage, times a normal zombie hit (btd_zomdmg)        default 2
//   btd_spitter_poison_dmg  poison damage per second, times btd_zomdmg                   default 1
//   btd_spitter_poison_time seconds the poison lasts (a new hit only restarts it)        default 5
//
// Model: with btd_custom_bosses 1 the Meshy model btd_spitter (flipbook animation, _zomanim.gsc, built by
// tools/boss/zombie_rig.py), with 0 the normal "zombie" model.
// Effects: one-shot playfx only (no looping fx, no extra sounds), see "too many FX sounds 32".
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.spitter_every = createdvar("btd_spitter_every", 20, 0, 1000, "int");
	level.spitter_wave = createdvar("btd_spitter_wave", 1, 1, 50, "int");
	level.spitter_health_pct = createdvar("btd_spitter_health", 40, 5, 5000, "int");
	level.spitter_rmin = createdvar("btd_spitter_range_min", 350, 50, 5000, "int");
	level.spitter_rmax = createdvar("btd_spitter_range_max", 800, 100, 5000, "int");
	level.spitter_cooldown = createdvar("btd_spitter_cooldown", 4, 1, 120, "int");
	level.spitter_bspeed = createdvar("btd_spitter_speed", 600, 100, 3000, "int");
	level.spitter_dmg = createdvar("btd_spitter_dmg", 2, 0, 500, "int");
	level.spitter_pdmg = createdvar("btd_spitter_poison_dmg", 1, 0, 500, "int");
	level.spitter_ptime = createdvar("btd_spitter_poison_time", 5, 1, 60, "int");
	level.spitter_slots = 0;
	// btd_custom_bosses 1 = the Meshy model btd_spitter (must be built into mod.ff), 0 = the normal zombie model
	level.spitter_custom = getDvarInt("btd_custom_bosses");
	level.spitter_model = "zombie";
	if(level.spitter_custom)
	{
		level.spitter_model = "btd_spitter";
		precacheModel(level.spitter_model);
	}
	level.spitter_fx = loadfx("misc/light_c4_blink");	// one-shot light, no loop
	level.spitter_fx_blob = loadfx("misc/ui_pickup_available");	// green one-shot glow: pulsed along the flight so the blob is visible, and where it lands
}

// called once per normal zombie slot: true for every btd_spitter_every-th slot
want(wave)
{
	if(!level.spitter_every || wave < level.spitter_wave)
		return false;
	level.spitter_slots++;
	if(level.spitter_slots < level.spitter_every)
		return false;
	level.spitter_slots = 0;
	return true;
}

// spawns a Spitter like k3\_zombie::spawnzombie; the caller then starts PeZBOT on it and calls start()
spawn_spitter()
{
	health = int(level.zommaxhealth * level.spitter_health_pct / 100.0);
	if(health < 1)
		health = 1;
	if(level.spitter_custom)
	{
		zom = k3\_zombie::spawnzombie(health, level.spitter_model);	// own model: no limb parts, animated by _zomanim.gsc
		if(isDefined(zom))
			zom thread btd_zombies\_zomanim::init_parts("tag_up_", 8);
	}
	else
		zom = k3\_zombie::spawnzombie(health);
	if(!isDefined(zom))
		return undefined;

	zom.name = "^2A Spitter";
	zom.isspitter = true;
	zom.bossbusy = false;
	zom.holdstill = false;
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
	self.nextspit = gettime() + 2000;
	lostsight = 0;

	for(;;)
	{
		wait 0.05;

		target = self.bestTarget;
		valid = isDefined(target) && isDefined(target.sessionstate) && target.sessionstate == "playing";
		d = 999999;
		los = false;
		if(valid)
		{
			d = distance2D(target.origin, self.origin);
			// the sight check is the expensive part: only while the player is in range
			if(d <= level.spitter_rmax + 100)
				los = sightTracePassed(self.origin + (0,0,50), target getEye(), false, self);
		}

		if(!self.holdstill)
		{
			// walks up with PeZBOT until it sees a player in range
			if(valid && los && d <= level.spitter_rmax)
			{
				self.holdstill = true;
				lostsight = 0;
				btd_zombies\_boss::set_busy(true);
			}
			continue;
		}

		// holding position
		if(!valid || d > level.spitter_rmax + 100)
			lostsight = 100;
		else if(!los)
			lostsight++;
		else
			lostsight = 0;

		if(lostsight >= 20)
		{
			// lost the player for a second: walk again
			self.holdstill = false;
			if(level.spitter_custom)
				self.animhold = false;
			btd_zombies\_boss::set_busy(false);
			continue;
		}
		if(!valid)
			continue;

		// custom model: the legs only move while it backs away
		if(level.spitter_custom)
			self.animhold = (d >= level.spitter_rmin);

		self face(target.origin);

		if(d < level.spitter_rmin)
			self backaway(target);

		if(los && gettime() >= self.nextspit)
		{
			self.nextspit = gettime() + level.spitter_cooldown * 1000 + randomInt(1000);
			self thread spit(target.origin + (0,0,30));
		}
	}
}

// one step away from the player, never into a wall or off a ledge
backaway(target)
{
	dir = vectorNormalize((self.origin[0] - target.origin[0], self.origin[1] - target.origin[1], 0));
	speed = self.movespeed;
	if(!isDefined(speed))
		speed = level.zomspeed;
	next = self.origin + dir * speed;

	wall = bulletTrace(self.origin + (0,0,30), next + dir * 30 + (0,0,30), false, self);
	if(wall["fraction"] < 1)
		return;
	ground = bulletTrace(next + (0,0,40), next + (0,0,-80), false, self);
	if(ground["fraction"] >= 1)
		return;

	self.origin = next;
}

spit(aim)
{
	self endon("death");

	// custom model: head back and snap forward, the blob leaves on the snap
	if(level.spitter_custom)
	{
		self thread btd_zombies\_zomanim::play("tag_up_", 2, 8, 0.07);
		wait 0.28;
		if(isDefined(self.bestTarget) && isDefined(self.bestTarget.sessionstate) && self.bestTarget.sessionstate == "playing")
			aim = self.bestTarget.origin + (0,0,30);
	}

	start = self.origin + (0,0,60);
	dir = vectorNormalize(aim - start);
	trace = bulletTrace(start, aim + dir * 100, false, self);
	impact = trace["position"];
	time = distance(start, impact) / level.spitter_bspeed;
	if(time < 0.1)
		time = 0.1;

	playfx(level.spitter_fx, start);
	self playSound("zom_attack");

	// the blob is a green glow: a one-shot fx pulsed every 0.1 s at its position (no looping fx, no sound)
	blob = spawn("script_model", start);
	blob setModel("tag_origin");
	blob moveTo(impact, time);
	left = time;
	while(left > 0)
	{
		playfx(level.spitter_fx_blob, blob.origin);
		step = 0.1;
		if(left < step)
			step = left;
		wait step;
		left -= step;
	}
	blob delete();

	// the spitter may have died while the blob flew: the blob still lands
	playfx(level.spitter_fx_blob, impact);

	players = btd_zombies\_boss::playing_players();
	for(i = 0; i < players.size; i++)
	{
		p = players[i];
		if(distance(p.origin + (0,0,30), impact) > 90)
			continue;
		dmg = int(level.zomdmg * level.spitter_dmg);
		if(dmg > 0)
			p thread [[level.callbackPlayerDamage]](self, self, dmg, 0, "MOD_EXPLOSIVE", "", p.origin, (0,0,1), "none", 0);
		p thread poison();
	}
}

face(pos)
{
	angles = vectorToAngles(pos - self.origin);
	self.angles = (0, angles[1], 0);
}

//================================================================================================
// Poison (runs on the player)
//================================================================================================
poison()
{
	if(!isDefined(self) || !isDefined(self.sessionstate) || self.sessionstate != "playing")
		return;

	self.btd_poison_end = gettime() + level.spitter_ptime * 1000;
	if(isDefined(self.btd_poisoned))
		return;		// already poisoned: only the timer was restarted

	self.btd_poisoned = true;
	self iPrintln("^2You are poisoned!");

	tick = int(level.zomdmg * level.spitter_pdmg);
	if(tick < 1)
		tick = 1;

	while(isDefined(self) && self.sessionstate == "playing" && gettime() < self.btd_poison_end)
	{
		wait 1;
		if(!isDefined(self) || self.sessionstate != "playing")
			break;
		if(level.spitter_pdmg > 0 && self.health > tick + 1)
			self thread [[level.callbackPlayerDamage]](self, self, tick, 0, "MOD_EXPLOSIVE", "", self.origin, (0,0,1), "none", 0);
	}

	if(!isDefined(self))
		return;
	self.btd_poisoned = undefined;
	self.btd_poison_end = undefined;
}
