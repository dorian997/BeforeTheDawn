//================================================================================================
// File Name  : _pyramid.gsc
// File Info  : The final boss "Eye of the Void": a pyramid-shaped spaceship with a giant eye in the
//              middle (Eye of Providence), corrupted by demonism and technology. It is boss number 6
//              in _boss.gsc (after Butcher, Reaper, Warlord, Brood Mother and Behemoth), so it comes
//              after every five boss waves, and again one step stronger on every later round.
//              Set btd_pyramid_enable 0 to leave it out of the rotation.
//
//              It flies (no PeZBOT): it circles high above the nearest player and
//                - fires red rays from its eye at random players (same ray bars, same global ray
//                  entity counter as the Eye Brain and the Alien ships, level.eye_beams),
//                - launches small alien ships (_alienship.gsc scouts, they are normal zombies),
//                - launches zombies (ground zombies and flying zombies from _flyer.gsc),
//                - drops demonic cyborgs: tough fast melee zombies that fall out of the ship to the
//                  ground (drop pods) and then run at the players on foot (PeZBOT, like zombies),
//                - fires one rocket at one random player every btd_pyramid_rocket seconds (default 2),
//                  using the Warlord's rocket (_boss.gsc fire_rocket).
//              Under btd_pyramid_enrage (30 %) of its health everything comes faster.
//              Health, name, reward and the health bar are the normal boss code in _boss.gsc.
//              When it dies every ship it launched flies away so the wave can end.
//
// Dvars (btd_settings.cfg):
//   btd_pyramid_custom_model  1 = use the btd_pyramid model (must be built into mod.ff)       default 0
//   btd_pyramid_cyborg_custom_model / _abom_custom_model  1 = use btd_cyborg / btd_abomination (must be in mod.ff)  default 0
//   btd_pyramid_enable        1 = in the boss rotation                                        default 1
//   btd_pyramid_health        base health for one player (scaled by wave like every boss)      default 25000
//   btd_pyramid_health_per_player  extra health per player beyond the first                    default 20000
//   btd_pyramid_speed         flight speed, units per 0.05 s                                  default 4
//   btd_pyramid_height        hover height above the target player                            default 900
//   btd_pyramid_radius        circle radius around the target player                          default 1100
//   btd_pyramid_ray_cooldown  seconds between two rays                                        default 6
//   btd_pyramid_ray_charge    ray charge seconds (red glow, then the ray)                     default 1.2
//   btd_pyramid_ray_time      ray duration seconds                                            default 2
//   btd_pyramid_ray_dmg       ray damage every 0.1 s                                          default 6
//   btd_pyramid_ray_track     ray aim speed, units per 0.05 s                                 default 6
//   btd_pyramid_ray_max       most rays of the boss on at the same time                       default 2
//   btd_pyramid_rocket        seconds between rockets (each at 1 random player)               default 2
//   btd_pyramid_rocket_dmg    rocket damage (scaled by wave)                                  default 40
//   btd_pyramid_rocket_radius rocket blast radius                                             default 130
//   btd_pyramid_rocket_speed  rocket speed, units per second                                  default 1000
//   btd_pyramid_ship_interval seconds between ship launches (0 = none)                        default 20
//   btd_pyramid_ship_count    ships per launch                                                default 2
//   btd_pyramid_ship_max      most launched ships alive at once                               default 6
//   btd_pyramid_zombie_interval seconds between zombie launches (0 = none)                    default 15
//   btd_pyramid_zombie_count  zombies per launch (+1 per player, a third of them fly)         default 4
//   btd_pyramid_cyborg_interval seconds between cyborg drops (0 = none)                      default 25
//   btd_pyramid_cyborg_count  cyborgs per drop (+1 per 2 players)                              default 2
//   btd_pyramid_cyborg_max    most cyborgs alive at once                                       default 8
//   btd_pyramid_cyborg_health health for one player (absolute)                                 default 2500
//   btd_pyramid_cyborg_health_per_player  extra health per player beyond the first             default 200
//   btd_pyramid_cyborg_speed_mult  speed, times a normal zombie (btd_zomspeed)                 default 1.5
//   btd_pyramid_cyborg_dmg_mult    melee damage, times a normal zombie (btd_zomdmg)            default 2
//   btd_pyramid_abom_step     every this many percent of the boss's health lost an abomination drops   default 30
//   btd_pyramid_abom_health   health for one player (absolute)                                 default 7000
//   btd_pyramid_abom_health_per_player  extra health per player beyond the first               default 5000
//   btd_pyramid_abom_speed_mult speed, times a normal zombie                                   default 0.8
//   btd_pyramid_abom_dmg_mult melee damage when close, times a normal zombie                   default 4
//   btd_pyramid_abom_rocket_interval / _count / _dmg / _radius  rocket launcher arm            default 4 s / 2 / 45 / 120
//   btd_pyramid_abom_ray_interval / _dmg / _range  raygun arm (instant red ray)                default 2.5 s / 15 / 1800
//   btd_pyramid_enrage        health fraction in percent below which it speeds up             default 30
//
// Model: ONE constant, level.pyramid_model, set in init() below. Until the Meshy model is built into
// the mod it is the placeholder "zombie" model (like all other bosses). To drop the real model in,
// build btd_pyramid (see custom_bosses/README.md, section Eye of the Void), add it to mod.ff and set
// btd_pyramid_custom_model 1 (or change level.pyramid_model_custom above). tag_flash (optional) is the eye: rays
// come out of it. Without it the eye is 40 units under the origin.
//================================================================================================

#include btd_general\_dvardef;
#include btd_general\_sound_util;

init()
{
	level.pyramid_enable = createdvar("btd_pyramid_enable", 1, 0, 1, "int");
	level.pyramid_health = createdvar("btd_pyramid_health", 25000, 100, 10000000, "int");
	level.pyramid_health_pp = createdvar("btd_pyramid_health_per_player", 20000, 0, 10000000, "int");
	level.pyramid_speed = createdvar("btd_pyramid_speed", 4, 1, 30, "int");
	level.pyramid_height = createdvar("btd_pyramid_height", 900, 300, 3000, "int");
	level.pyramid_radius = createdvar("btd_pyramid_radius", 1100, 200, 3000, "int");
	level.pyramid_ray_cd = createdvar("btd_pyramid_ray_cooldown", 6, 1, 60, "int");
	level.pyramid_ray_charge = createdvar("btd_pyramid_ray_charge", 1.2, 0.2, 5, "float");
	level.pyramid_ray_time = createdvar("btd_pyramid_ray_time", 2, 0.3, 10, "float");
	level.pyramid_ray_dmg = createdvar("btd_pyramid_ray_dmg", 6, 0, 200, "int");
	level.pyramid_ray_track = createdvar("btd_pyramid_ray_track", 6, 1, 30, "int");
	level.pyramid_ray_max = createdvar("btd_pyramid_ray_max", 2, 1, 4, "int");
	level.pyramid_rocket = createdvar("btd_pyramid_rocket", 2, 0.5, 30, "float");
	level.pyramid_rocket_dmg = createdvar("btd_pyramid_rocket_dmg", 40, 1, 1000, "int");
	level.pyramid_rocket_radius = createdvar("btd_pyramid_rocket_radius", 130, 30, 600, "int");
	level.pyramid_rocket_speed = createdvar("btd_pyramid_rocket_speed", 1000, 200, 3000, "int");
	level.pyramid_ship_interval = createdvar("btd_pyramid_ship_interval", 20, 0, 300, "int");
	level.pyramid_ship_count = createdvar("btd_pyramid_ship_count", 2, 1, 6, "int");
	level.pyramid_ship_max = createdvar("btd_pyramid_ship_max", 6, 1, 12, "int");
	level.pyramid_zombie_interval = createdvar("btd_pyramid_zombie_interval", 15, 0, 300, "int");
	level.pyramid_zombie_count = createdvar("btd_pyramid_zombie_count", 4, 1, 30, "int");
	level.pyramid_cyborg_interval = createdvar("btd_pyramid_cyborg_interval", 25, 0, 300, "int");
	level.pyramid_cyborg_count = createdvar("btd_pyramid_cyborg_count", 2, 1, 10, "int");
	level.pyramid_cyborg_max = createdvar("btd_pyramid_cyborg_max", 8, 1, 30, "int");
	level.pyramid_cyborg_health = createdvar("btd_pyramid_cyborg_health", 2500, 10, 1000000, "int");
	level.pyramid_cyborg_health_pp = createdvar("btd_pyramid_cyborg_health_per_player", 200, 0, 1000000, "int");
	level.pyramid_cyborg_speed_mult = createdvar("btd_pyramid_cyborg_speed_mult", 1.5, 0.5, 6, "float");
	level.pyramid_cyborg_dmg_mult = createdvar("btd_pyramid_cyborg_dmg_mult", 2, 0.5, 20, "float");
	level.pyramid_abom_step = createdvar("btd_pyramid_abom_step", 30, 5, 100, "int");
	level.pyramid_abom_health = createdvar("btd_pyramid_abom_health", 7000, 10, 1000000, "int");
	level.pyramid_abom_health_pp = createdvar("btd_pyramid_abom_health_per_player", 5000, 0, 1000000, "int");
	level.pyramid_abom_speed_mult = createdvar("btd_pyramid_abom_speed_mult", 0.8, 0.3, 4, "float");
	level.pyramid_abom_dmg_mult = createdvar("btd_pyramid_abom_dmg_mult", 4, 0.5, 50, "float");
	level.pyramid_abom_rocket_interval = createdvar("btd_pyramid_abom_rocket_interval", 4, 1, 60, "float");
	level.pyramid_abom_rocket_count = createdvar("btd_pyramid_abom_rocket_count", 2, 1, 6, "int");
	level.pyramid_abom_rocket_dmg = createdvar("btd_pyramid_abom_rocket_dmg", 45, 1, 1000, "int");
	level.pyramid_abom_rocket_radius = createdvar("btd_pyramid_abom_rocket_radius", 120, 30, 600, "int");
	level.pyramid_abom_ray_interval = createdvar("btd_pyramid_abom_ray_interval", 2.5, 0.5, 60, "float");
	level.pyramid_abom_ray_dmg = createdvar("btd_pyramid_abom_ray_dmg", 15, 1, 500, "int");
	level.pyramid_abom_ray_range = createdvar("btd_pyramid_abom_ray_range", 1800, 300, 4000, "int");
	level.pyramid_enrage = createdvar("btd_pyramid_enrage", 30, 0, 100, "int");

	// ---- the model: the only place that names it ----
	level.pyramid_model_placeholder = "zombie";
	level.pyramid_model_custom = "btd_pyramid";
	level.pyramid_model = level.pyramid_model_placeholder;
	// demonic cyborg (ground enemy dropped by the ship): the only place that names its model. It must be a copy of the
	// zombie model (same tag_l_arm_1.. / tag_r_leg_11 parts, PeZBOT and the zombie animation run on it).
	level.pyramid_cyborg_model_placeholder = "zombie";
	level.pyramid_cyborg_model_custom = "btd_cyborg";
	level.pyramid_cyborg_model = level.pyramid_cyborg_model_placeholder;
	// abomination cyborg (bigger, tougher hi-tech zombie that drops at every btd_pyramid_abom_step % of the boss's health lost): one arm
	// with rocket launchers, the other a raygun. Same rig rules as the cyborg (tag_walk_1..12).
	level.pyramid_abom_model_placeholder = "zombie";
	level.pyramid_abom_model_custom = "btd_abomination";
	level.pyramid_abom_model = level.pyramid_abom_model_placeholder;
	level.pyramid_custom = createdvar("btd_pyramid_custom_model", 0, 0, 1, "int");	// separate from btd_custom_bosses: a server without the model in mod.ff crashes on precache
	level.pyramid_cyborg_custom = createdvar("btd_pyramid_cyborg_custom_model", 0, 0, 1, "int");	// 1 = btd_cyborg must be in mod.ff
	if(level.pyramid_custom)
		level.pyramid_model = level.pyramid_model_custom;
	level.pyramid_abom_custom = createdvar("btd_pyramid_abom_custom_model", 0, 0, 1, "int");	// 1 = btd_abomination must be in mod.ff
	if(level.pyramid_cyborg_custom)
		level.pyramid_cyborg_model = level.pyramid_cyborg_model_custom;
	if(level.pyramid_abom_custom)
		level.pyramid_abom_model = level.pyramid_abom_model_custom;
	precacheModel(level.pyramid_cyborg_model);
	precacheModel(level.pyramid_abom_model);
}

// called from _boss.gsc define_bosses(); returns the boss definition or undefined when switched off
add_def()
{
	if(!level.pyramid_enable)
		return undefined;

	b = btd_zombies\_boss::add_boss("Eye of the Void", level.pyramid_model, level.pyramid_health, 0, 0, 0, 1);
	b.hp_pp = level.pyramid_health_pp;
	b.walkparts = [];
	b.flying = true;
	b.eyeheight = 0;
	b.snd = "eye";
	b.enrage = level.pyramid_enrage / 100.0;
	return b;
}

eye_origin()
{
	if(level.pyramid_custom)
		return self getTagOrigin("tag_flash");
	return self.origin + (0,0,-40);
}

think()
{
	self endon("death");
	level.alien_gone = false;	// the shared small ship code reads it
	self.orbit = randomInt(360);
	self.bob = 0;
	self.rayaim = self.origin;
	self.nextrocket = gettime() + 3000;
	self.nextray = gettime() + 4000;
	self.nextship = gettime() + 6000;
	self.nextzombie = gettime() + 4000;
	self.nextcyborg = gettime() + 10000;
	self.aboms = 0;
	self.shipslot = 0;
	self.beams = 0;

	self thread retire_on_death();
	self thread eye_glow();
	self thread fly();

	while(1)
	{
		wait 0.1;
		if(!isDefined(self.enraged))
			self.enraged = false;
		if(!self.enraged && self.def.enrage > 0 && self.health < self.maxhealth * self.def.enrage)
		{
			self.enraged = true;
			iPrintlnBold("^1" + self.def.name + " ^7is enraged!");
			self btd_zombies\_boss::boss_snd("enrage");
			earthquake(1.0, 2.0, self.origin, 2000);
		}
		rage = 1.0;
		if(self.enraged)
			rage = 0.6;
		now = gettime();

		players = btd_zombies\_boss::playing_players();
		if(!players.size)
			continue;

		// one rocket every btd_pyramid_rocket seconds at one random player
		if(now >= self.nextrocket)
		{
			self.nextrocket = now + int(level.pyramid_rocket * 1000 * rage);
			target = players[randomInt(players.size)];
			self thread fire_at(target);
		}

		// red ray from the eye at a random player it can see
		if(now >= self.nextray && self.beams < level.pyramid_ray_max && level.eye_beams < level.eye_maxbeams + level.pyramid_ray_max)
		{
			target = players[randomInt(players.size)];
			if(sightTracePassed(self eye_origin(), target getEye(), false, self))
			{
				self.nextray = now + int(level.pyramid_ray_cd * 1000 * rage);
				self thread fire_ray(target);
			}
			else
				self.nextray = now + 500;
		}

		if(level.pyramid_ship_interval > 0 && now >= self.nextship)
		{
			self.nextship = now + int(level.pyramid_ship_interval * 1000 * rage);
			self launch_ships();
		}

		if(level.pyramid_zombie_interval > 0 && now >= self.nextzombie)
		{
			self.nextzombie = now + int(level.pyramid_zombie_interval * 1000 * rage);
			self launch_zombies(players.size);
		}

		// every btd_pyramid_abom_step percent of health lost: an abomination cyborg (at 70, 40 and 10 percent with the default 30)
		lost = 100.0 - (self.health * 100.0 / self.maxhealth);
		while(self.aboms * level.pyramid_abom_step + level.pyramid_abom_step <= lost && (self.aboms + 1) * level.pyramid_abom_step < 100)
		{
			self.aboms++;
			iPrintlnBold("^1" + self.def.name + " ^7drops an ^1ABOMINATION^7!");
			self btd_zombies\_boss::boss_snd("cyborgs");
			self thread drop_ground(true);
		}

		if(level.pyramid_cyborg_interval > 0 && now >= self.nextcyborg)
		{
			self.nextcyborg = now + int(level.pyramid_cyborg_interval * 1000 * rage);
			self thread drop_cyborgs(players.size);
		}
	}
}

// slowly circles at hover height over the nearest player, always facing him
fly()
{
	self endon("death");
	wait 0.1;
	while(1)
	{
		wait 0.05;
		target = btd_zombies\_alienship::nearest_player(self.origin);
		if(!isDefined(target))
			continue;
		self.orbit += 0.2;
		goal = target.origin + anglesToForward((0, self.orbit, 0)) * level.pyramid_radius + (0,0,level.pyramid_height);
		self.bob += 3;	// degrees, a full sway every 6 seconds
		self.angles = (sin(self.bob) * 3, vectorToAngles(target.origin - self.origin)[1], sin(self.bob * 0.5) * 4);	// slow hover sway
		speed = level.pyramid_speed;
		if(self.enraged)
			speed = int(speed * 1.5);
		self btd_zombies\_alienship::step_to(goal + (0, 0, sin(self.bob) * 12), speed);	// hover bob
	}
}

// red glow in the eye so the placeholder can be seen and the eye is easy to aim at
eye_glow()
{
	self endon("death");
	while(1)
	{
		wait 0.4;
		btd_lobby\_common::fx_pulse(level.eye_fx_dot, self eye_origin());
	}
}

fire_at(target)
{
	if(!isDefined(target) || target.sessionstate != "playing")
		return;
	start = self eye_origin();
	self btd_zombies\_boss::boss_snd("rocket");
	thread btd_zombies\_boss::fire_rocket(self, start, target.origin + (0,0,30), level.pyramid_rocket_speed, level.pyramid_rocket_radius, level.pyramid_rocket_dmg * self.dmgscale);
}

// ---- rays ----
fire_ray(target)
{
	self.beams++;
	level.eye_beams++;
	b = spawnstruct();
	b.segs = [];
	b.removed = false;
	self thread watch_ray(b);

	self.rayaim = target getEye();
	self.rayend = false;
	self btd_zombies\_boss::boss_snd("ray");

	endtime = gettime() + int(level.pyramid_ray_charge * 1000);
	nextglow = 0;
	while(gettime() < endtime)
	{
		wait 0.05;
		btd_zombies\_alienship::aim_at(target, level.pyramid_ray_track * 2);
		if(gettime() >= nextglow)
		{
			nextglow = gettime() + 250;
			btd_lobby\_common::fx_pulse(level.eye_fx_dot, self eye_origin());
		}
	}

	endtime = gettime() + int(level.pyramid_ray_time * 1000);
	nextdmg = 0;
	tick = 0;
	while(gettime() < endtime)
	{
		wait 0.05;
		tick++;
		btd_zombies\_alienship::aim_at(target, level.pyramid_ray_track);

		start = self eye_origin();
		dir = vectorNormalize(self.rayaim - start);
		trace = bulletTrace(start, start + dir * 3500, false, self);
		end = trace["position"];
		if(tick % 2 == 0 || b.segs.size == 0)
			btd_zombies\_eyebrain::draw_ray(b, start, end, tick, 24);

		if(level.pyramid_ray_dmg > 0 && gettime() >= nextdmg)
		{
			nextdmg = gettime() + 100;
			self ray_damage(start, end);
		}
	}

	self notify("ray_end");
	self.beams--;
	btd_zombies\_eyebrain::remove_ray(b);
}

watch_ray(b)
{
	self endon("ray_end");
	self waittill("death");
	btd_zombies\_eyebrain::remove_ray(b);
}

ray_damage(start, end)
{
	v = end - start;
	vv = btd_zombies\_eyebrain::dot(v, v);
	if(vv < 1)
		return;

	dmg = int(level.pyramid_ray_dmg * self.dmgscale);
	if(dmg < 1)
		dmg = 1;

	players = btd_zombies\_boss::playing_players();
	for(i = 0; i < players.size; i++)
	{
		p = players[i];
		pos = p.origin + (0,0,40);
		t = btd_zombies\_eyebrain::dot(pos - start, v) / vv;
		if(t < 0)
			t = 0;
		if(t > 1)
			t = 1;
		if(distance(start + v * t, pos) > 40)
			continue;
		p thread [[level.callbackPlayerDamage]](self, self, dmg, 0, "MOD_EXPLOSIVE", "", pos, vectorNormalize(v), "none", 0);
	}
}

// ---- launched ships and zombies ----
count_ships()
{
	return btd_zombies\_alienship::count_ships();
}

launch_ships()
{
	self btd_zombies\_boss::boss_snd("ships");
	for(i = 0; i < level.pyramid_ship_count; i++)
	{
		if(count_ships() >= level.pyramid_ship_max)
			return;
		if(level.maxzombies && level.zombies.size >= level.maxzombies)
			return;
		s = btd_zombies\_alienship::spawn_ship(false, self.origin);
		if(isDefined(s))
		{
			s.slot = self.shipslot;
			s.slots = level.pyramid_ship_max;
			self.shipslot++;
		}
		wait 0.5;
	}
}

launch_zombies(numplayers)
{
	count = level.pyramid_zombie_count + numplayers;
	free = 9999;
	if(level.maxzombies)
		free = level.maxzombies - level.zombies.size - 2;	// keep room for ships
	if(count > free)
		count = free;
	if(count < 1)
		return;

	self btd_zombies\_boss::boss_snd("summon");
	flyers = int(count / 3);
	for(i = 0; i < count; i++)
	{
		if(i < flyers)
		{
			z = btd_zombies\_flyer::spawnflyer();
			if(isDefined(z))
				z.origin = self.origin + (0,0,-150);	// drops out of the pyramid
		}
		else
		{
			z = k3\_zombie::spawnzombie();
			if(isDefined(z))
			{
				z.pers["isBot"] = true;
				z.bIsBot = true;
				z thread svr\PeZBOT::Connected();
			}
		}
		wait 0.3;
	}
}

// ---- demonic cyborgs ----
count_cyborgs()
{
	n = 0;
	for(i = 0; i < level.zombies.size; i++)
	{
		if(isDefined(level.zombies[i]) && isDefined(level.zombies[i].iscyborg))
			n++;
	}
	return n;
}

// cyborgs fall out of the ship on the ground below it, then walk (PeZBOT) and attack the players on foot
drop_cyborgs(numplayers)
{
	self endon("death");
	count = level.pyramid_cyborg_count + int(numplayers / 2);
	room = level.pyramid_cyborg_max - count_cyborgs();
	if(count > room)
		count = room;
	for(i = 0; i < count; i++)
	{
		self btd_zombies\_boss::boss_snd("cyborgs");
		self drop_ground(false);
		wait 1.2;
	}
}

// one ground enemy falls out of the ship: cyborg (abom false) or abomination (abom true)
drop_ground(abom)
{
	if(level.maxzombies && level.zombies.size >= level.maxzombies - 2)
		return;

	model = level.pyramid_cyborg_model;
	basehp = level.pyramid_cyborg_health;
	perplayer = level.pyramid_cyborg_health_pp;
	if(abom)
	{
		model = level.pyramid_abom_model;
		basehp = level.pyramid_abom_health;
		perplayer = level.pyramid_abom_health_pp;
	}
	// absolute health: base for one player + perplayer for every player beyond the first
	numplayers = btd_zombies\_boss::playing_players().size;
	if(numplayers < 1)
		numplayers = 1;
	health = basehp + perplayer * (numplayers - 1);
	custom = abom && level.pyramid_abom_custom || !abom && level.pyramid_cyborg_custom;

	// a model other than "zombie" has no zombie limb parts, spawnzombie then skips the limb animation (we do it below)
	if(custom)
		z = k3\_zombie::spawnzombie(health, model);
	else
		z = k3\_zombie::spawnzombie(health);
	if(!isDefined(z))
		return;
	if(!custom)
		z setModel(model);

	if(abom)
	{
		z.name = "^1An Abomination";
		z.isabom = true;
		z.movespeed = int(level.zomspeed * level.pyramid_abom_speed_mult);
		z.meleedmg = int(level.zomdmg * level.pyramid_abom_dmg_mult);
		z thread abom_ranged();
	}
	else
	{
		z.name = "^1A Demonic Cyborg";
		z.iscyborg = true;
		z.movespeed = int(level.zomspeed * level.pyramid_cyborg_speed_mult);	// 1.5 times a normal zombie
		z.meleedmg = int(level.zomdmg * level.pyramid_cyborg_dmg_mult);		// 2 times a normal zombie, melee only
	}
	if(z.movespeed < 1)
		z.movespeed = 1;
	if(custom)
	{
		if(!abom)
			z thread cyborg_walk();	// legs + both arms, 10 poses
		else
			z thread btd_zombies\_boss::cycle_parts("tag_walk_", 12);
		if(abom)
		{
			z init_parts("tag_rocket_", 6);
			z init_parts("tag_ray_", 6);
		}
		else
		{
			z thread cyborg_melee_init();
			z thread cyborg_melee_anim();
		}
	}

	// start under the ship, fall to the ground, only then PeZBOT takes over
	start = self.origin + (randomIntRange(-150, 150), randomIntRange(-150, 150), -200);
	ground = bulletTrace(start, start + (0,0,-6000), false, z);
	land = ground["position"] + (0,0,4);
	z.origin = start;
	z.pers["isBot"] = true;
	z.bIsBot = true;
	z thread ground_land(land);
}

ground_land(land)
{
	self endon("death");
	dist = distance(self.origin, land);
	t = dist / 1200;
	if(t < 0.2)
		t = 0.2;
	self moveTo(land, t, 0, t * 0.3);
	wait t;
	playfx(level.boss_fx_explosion, land);
	earthquake(0.4, 0.6, land, 400);
	thread playsoundatlocation(level.boss_snd_explosion, land, 2);
	thread playsoundatlocation("btd_boss_eye_land", land, 3);
	self thread svr\PeZBOT::Connected();
}

// ---- flipbook animation of the custom models (poses are parts shown one after another, see custom_bosses/README.md)
init_parts(prefix, frames)
{
	self endon("death");
	wait 0.1;
	self showPart(prefix + 1);
	for(f = 2; f <= frames; f++)
		self hidePart(prefix + f);
}

// plays a pose sequence once (forward, then back to pose 1)
anim_once(prefix, frames)
{
	self endon("death");
	if(!isDefined(self.animplaying))
		self.animplaying = [];
	if(isDefined(self.animplaying[prefix]))
		return;
	self.animplaying[prefix] = true;
	for(f = 2; f <= frames; f++)
	{
		self hidePart(prefix + (f - 1));
		self showPart(prefix + f);
		wait 0.05;
	}
	self hidePart(prefix + frames);
	self showPart(prefix + 1);
	self.animplaying[prefix] = undefined;
}

// cyborg walk: tag_walk_ (legs and the right arm) and tag_armwalk_ (blade arm) go through 10 poses together, 0.1 s each.
// While the blade arm slashes (self.meleeing) its walk pose is hidden and tag_melee_ is shown instead.
cyborg_walk()
{
	self endon("death");
	wait 0.1;
	for(i = 2; i <= 10; i++)
	{
		self hidePart("tag_walk_" + i);
		self hidePart("tag_armwalk_" + i);
	}
	self showPart("tag_walk_1");
	self showPart("tag_armwalk_1");

	shown = 1;
	while(1)
	{
		wait 0.15;	// was 0.1: many cyborgs flipping parts every frame is a lot of entity updates
		if(isDefined(self.animactive) && !self.animactive)
			continue;
		next = shown + 1;
		if(next > 10)
			next = 1;
		self hidePart("tag_walk_" + shown);
		self showPart("tag_walk_" + next);
		if(!isDefined(self.meleeing))
		{
			self hidePart("tag_armwalk_" + shown);
			self showPart("tag_armwalk_" + next);
		}
		shown = next;
		self.walkpose = shown;
	}
}

cyborg_melee_init()
{
	self endon("death");
	wait 0.1;
	for(f = 1; f <= 8; f++)
		self hidePart("tag_melee_" + f);
}

// the cyborg swings its blade arm when a player is within reach
cyborg_melee_anim()
{
	self endon("death");
	wait 1;
	while(1)
	{
		wait 0.2;
		p = btd_zombies\_alienship::nearest_player(self.origin);
		if(!isDefined(p))
			continue;
		if(distance((self.origin[0], self.origin[1], 0), (p.origin[0], p.origin[1], 0)) < 150)
		{
			shown = 1;
			if(isDefined(self.walkpose))
				shown = self.walkpose;
			self.meleeing = true;
			self hidePart("tag_armwalk_" + shown);
			for(f = 1; f <= 8; f++)
			{
				self showPart("tag_melee_" + f);
				wait 0.05;
				self hidePart("tag_melee_" + f);
			}
			// back to the walk pose the walk loop is on now
			now = 1;
			if(isDefined(self.walkpose))
				now = self.walkpose;
			self.meleeing = undefined;
			self showPart("tag_armwalk_" + now);
			wait 0.5;
		}
	}
}

// where a weapon shot starts: the muzzle tag of the real model, or a guess for the placeholder (right = side, -1 left)
abom_muzzle(tag, side)
{
	if(level.pyramid_abom_custom)
		return self getTagOrigin(tag);
	return self.origin + (0,0,60) + anglesToRight(self.angles) * (14 * side);
}

// abomination: a rocket launcher arm and a raygun arm, shoots while it walks, melee when it gets close (PeZBOT)
abom_ranged()
{
	self endon("death");
	wait 3;	// still falling
	self.nextrocket = gettime() + 2000;
	self.nextray = gettime() + 1000;
	while(1)
	{
		wait 0.1;
		target = btd_zombies\_alienship::nearest_player(self.origin);
		if(!isDefined(target))
			continue;
		eye = self.origin + (0,0,60);
		if(!sightTracePassed(eye, target getEye(), false, self))
			continue;
		d = distance(self.origin, target.origin);
		now = gettime();

		if(now >= self.nextray && d < level.pyramid_abom_ray_range)
		{
			self.nextray = now + int(level.pyramid_abom_ray_interval * 1000);
			self thread abom_ray(target);
		}
		if(now >= self.nextrocket && d > 200)
		{
			self.nextrocket = now + int(level.pyramid_abom_rocket_interval * 1000);
			self thread abom_rockets(target);
		}
	}
}

// raygun: short red charge, then an instant red ray that hurts the player if it still has him in sight (no entities, only effects)
abom_ray(target)
{
	self endon("death");
	for(i = 0; i < 6; i++)
	{
		btd_lobby\_common::fx_pulse(level.eye_fx_dot, self abom_muzzle("tag_ray", -1));
		wait 0.1;
	}
	if(!isDefined(target) || target.sessionstate != "playing")
		return;
	start = self abom_muzzle("tag_ray", -1);
	if(level.pyramid_abom_custom)
		self thread anim_once("tag_ray_", 6);
	end = target getEye();
	trace = bulletTrace(start, end, false, self);
	dir = vectorNormalize(trace["position"] - start);
	n = int(distance(start, trace["position"]) / 48);
	for(i = 0; i <= n; i++)
		btd_lobby\_common::fx_pulse(level.eye_fx_dot, start + dir * (i * 48));
	self playSound(level.boss_snd_gun);
	if(trace["fraction"] > 0.97)
		target thread [[level.callbackPlayerDamage]](self, self, int(level.pyramid_abom_ray_dmg), 0, "MOD_EXPLOSIVE", "", target.origin, dir, "none", 0);
}

// rocket launcher arm: a short salvo at the player
abom_rockets(target)
{
	self endon("death");
	for(i = 0; i < level.pyramid_abom_rocket_count; i++)
	{
		if(!isDefined(target) || target.sessionstate != "playing")
			return;
		start = self abom_muzzle("tag_rocket", 1) + (0,0,i * 6);
		if(level.pyramid_abom_custom)
			self thread anim_once("tag_rocket_", 6);
		thread btd_zombies\_boss::fire_rocket(self, start, target.origin + (0,0,30), 900, level.pyramid_abom_rocket_radius, level.pyramid_abom_rocket_dmg);
		wait 0.35;
	}
}

// when the boss dies, every ship it launched flies away so the wave can end
retire_on_death()
{
	self waittill("death");
	level.alien_gone = true;
	zombies = level.zombies;
	for(i = 0; i < zombies.size; i++)
	{
		if(isDefined(zombies[i]) && isDefined(zombies[i].isalien))
			zombies[i] thread btd_zombies\_alienship::leave();
	}
}
