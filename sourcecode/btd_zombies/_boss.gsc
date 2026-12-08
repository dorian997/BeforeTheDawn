//================================================================================================
// File Name  : _boss.gsc
// File Info  : Boss waves. After every btd_boss_interval normal waves a boss wave comes: one boss
//              plus a few normal zombies. Bosses get stronger the later the wave and the more
//              players there are. Boss name and health bar are shown at the top of the screen.
//
//              The bosses move with PeZBOT like normal zombies (svr\PeZBOT.gsc reads
//              self.movespeed, self.meleedmg, self.meleerange, self.meleecd and self.bossbusy).
//              Everything else (health, special attacks, HUD) is in this file.
//
// Dvars (btd_settings.cfg):
//   btd_boss_interval  normal waves before each boss wave (0 = no boss waves)        default 3
//   btd_boss_health    boss health in percent of the values below                    default 100
//   btd_boss_dmg       boss damage in percent of the values below                    default 100
//   btd_boss_cooldown  special attack cooldowns in percent (lower = more often)      default 100
//   btd_boss_escort    normal zombies that come with the boss (+2 per player)        default 10
//
// Placeholder models: every boss uses the normal "zombie" model until the real models are in.
// To add a real model: precache it below (def.model), put the xmodel in the mod, and fill in
// def.walkparts / add_anim() with the part names of its flipbook frames (see add_boss()).
//================================================================================================

#include btd_general\_dvardef;
#include btd_general\_sound_util;

init()
{
	level.bosses = [];
	level.bosswavecount = 0;
	level.isbosswave = false;

	level.boss_interval = createdvar("btd_boss_interval", 3, 0, 50, "int");
	level.boss_health_pct = createdvar("btd_boss_health", 100, 10, 1000, "int");
	level.boss_dmg_pct = createdvar("btd_boss_dmg", 100, 10, 1000, "int");
	level.boss_cd_pct = createdvar("btd_boss_cooldown", 100, 25, 400, "int");
	level.boss_escort = createdvar("btd_boss_escort", 10, 0, 50, "int");
	level.boss_custom = createdvar("btd_custom_bosses", 0, 0, 1, "int");	// 0 = zombie model for every boss

	// Effects and models that the stock game already loads for airstrikes and artillery.
	level.boss_fx_explosion = loadfx("explosions/artilleryExp_dirt_brown");
	level.boss_fx_slam = loadfx("explosions/clusterbomb");
	level.boss_fx_trail = loadfx("fire/jet_afterburner");
	level.boss_rocket_model = "projectile_cbu97_clusterbomb";
	precacheModel(level.boss_rocket_model);

	// Sound aliases. Missing aliases only print a warning, so these can be swapped any time.
	level.boss_snd_roar = "zombie_moan";
	level.boss_snd_attack = "zom_attack";
	level.boss_snd_explosion = "artillery_impact";
	level.boss_snd_gun = "weap_m249saw_fire_npc";
	level.boss_snd_rocket = "weap_rpg_fire_npc";

	btd_zombies\_pyramid::init();
	define_bosses();

	for(i = 0; i < level.boss_defs.size; i++)
		precacheModel(level.boss_defs[i].model);

	setDvar("btd_spawnboss", "0");
	thread admin_spawn_watch();
}

// Admin command: rcon set btd_spawnboss <1-6 or name>  spawns that boss right now, during any wave.
// Names: butcher reaper warlord brood behemoth eye (any part of the boss name works). The dvar goes back to 0.
admin_spawn_watch()
{
	while(1)
	{
		wait 1;
		value = getDvar("btd_spawnboss");
		if(value == "" || value == "0")
			continue;
		setDvar("btd_spawnboss", "0");

		if(!isDefined(level.status) || level.status != "play")
		{
			iPrintLn("btd_spawnboss: only works while a wave is running");
			continue;
		}

		index = -1;
		num = int(value);
		if(num >= 1 && num <= level.boss_defs.size)
			index = num - 1;
		else
		{
			value = toLower(value);
			for(i = 0; i < level.boss_defs.size; i++)
			{
				if(isSubStr(toLower(level.boss_defs[i].name), value))
				{
					index = i;
					break;
				}
			}
		}
		if(index < 0)
		{
			iPrintLn("btd_spawnboss: unknown boss, use 1-" + level.boss_defs.size + " or a name (butcher reaper warlord brood behemoth eye)");
			continue;
		}

		wave = level.currentwave;
		if(!isDefined(wave) || wave < 1)
			wave = 1;
		def = level.boss_defs[index];
		iPrintlnBold("^1" + def.name + " ^7has arrived!");
		spawn_boss(def, wave, 0);
	}
}

//================================================================================================
// Boss definitions. The order is the order they come in: boss wave 1 = boss 1 and so on.
// After the fifth they start over, each round one step stronger.
//
//   health      base health for one player (+ hp_pp per extra player, then scaled by wave and btd_boss_health)
//   speed       units per frame (normal zombies use btd_zomspeed, default 8)
//   meleedmg    damage per melee hit (scaled by wave and btd_boss_dmg)
//   meleerange  distance from which it hits
//   meleecd     seconds between melee hits (normal zombies hit every frame for btd_zomdmg)
//================================================================================================
define_bosses()
{
	level.boss_defs = [];

	// 1. Butcher: big melee brute that slams the ground when players get close.
	model = "zombie";
	if(level.boss_custom)
		model = "btd_butcher";
	b = add_boss("Butcher", model, 6000, 7, 35, 70, 1.2);
	b.hp_pp = 6000;
	b.hp_dvar = "btd_butcher_health";
	if(level.boss_custom)
	{
		b.meleerange = 140;	// 3 times the size of a player
		b.speed = 8;
		b.width = 300;		// room it takes in the model viewer
		b.eyeheight = 190;
	}
	add_ability(b, "slam", 8);
	b.slam_radius = 300;
	b.slam_dmg = 45;
	if(level.boss_custom)
	{
		// custom_bosses/: the walk is 12 poses of both legs together, in a loop; axe = melee, saw hitting the ground = slam
		b.walkparts = [];
		add_walkpart(b, "tag_walk_", 12, true);
		add_anim(b, "melee", "tag_axe_", 8);
		add_anim(b, "slam", "tag_saw_", 8);
	}

	// 2. Reaper: machine gun on one arm, blade on the other. Shoots from range, slashes up close.
	model = "zombie";
	if(level.boss_custom)
		model = "btd_reaper";
	b = add_boss("Reaper", model, 9000, 6, 45, 80, 1.4);
	b.hp_pp = 9000;
	b.hp_dvar = "btd_reaper_health";
	if(level.boss_custom)
	{
		b.meleerange = 180;	// 4 times the size of a player
		b.speed = 8;
		b.width = 400;		// room it takes in the model viewer
		b.eyeheight = 230;
	}
	add_ability(b, "gun", 4);
	b.gun_minrange = 250;
	b.gun_maxrange = 1800;
	b.gun_shots = 10;
	b.gun_dmg = 6;
	b.gun_spread = 0.035;	// about 2 degrees
	if(level.boss_custom)
	{
		// custom_bosses/: the walk is 12 poses of all four legs together, in a loop; the arms play once per attack
		b.walkparts = [];
		add_walkpart(b, "tag_walk_", 12, true);
		add_anim(b, "gun", "tag_gun_", 4);
		add_anim(b, "melee", "tag_sword_", 10);
		b.gun_tag = "tag_flash";
	}

	// 3. Warlord: shoulder rocket launcher, fires one rocket at every player at once.
	model = "zombie";
	if(level.boss_custom)
		model = "btd_warlord";
	b = add_boss("Warlord", model, 11000, 5, 40, 75, 1.4);
	b.hp_pp = 11000;
	b.hp_dvar = "btd_warlord_health";
	if(level.boss_custom)
	{
		b.meleerange = 130;	// 3 times the size of a player
		b.speed = 6;
		b.width = 300;		// room it takes in the model viewer
		b.eyeheight = 190;
	}
	add_ability(b, "rockets", 15);
	b.rocket_range = 3500;
	b.rocket_radius = 200;
	b.rocket_dmg = 70;
	b.rocket_speed = 1100;
	if(level.boss_custom)
	{
		// custom_bosses/: the walk is 12 poses of both legs together, in a loop; claw = melee, raising the cannon = rockets
		b.walkparts = [];
		add_walkpart(b, "tag_walk_", 12, true);
		add_anim(b, "melee", "tag_claw_", 8);
		add_anim(b, "rockets", "tag_cannon_", 8);
		b.rocket_tag = "tag_flash";	// end of the barrel when it is raised
		b.rocket_delay = 0.2;		// the barrel is up and fires 0.2 s after the animation starts
	}

	// 4. Brood Mother: floats, keeps her distance and calls in new zombies around her.
	model = "zombie";
	if(level.boss_custom)
		model = "btd_brood";
	b = add_boss("Brood Mother", model, 13000, 6, 40, 75, 1.2);
	b.hp_pp = 13000;
	b.hp_dvar = "btd_brood_health";
	if(level.boss_custom)
	{
		b.meleerange = 90;
		b.speed = 6;
		b.width = 260;		// room it takes in the model viewer
		b.eyeheight = 170;	// she floats: the model hangs 100 units above her origin
		b.keepdist = 650;	// moves away from players that come closer than this
	}
	add_ability(b, "summon", 18);
	b.summon_count = 3;	// + 1 per player
	b.eyes = true;		// an Eye Brain with a red ray for every 10 % of her health lost (_eyebrain.gsc)
	b.servants = true;	// releases a Brain Servant for every btd_servant_step damage taken (_servant.gsc)
	if(level.boss_custom)
	{
		// custom_bosses/: the tentacles sway in a loop of 8 poses, 6 more for the summoning
		b.walkparts = [];
		add_walkpart(b, "tag_walk_", 8, true);
		add_anim(b, "summon", "tag_summon_", 6);
	}

	// 5. Behemoth: the final boss. Huge and slow, punches the ground (shockwave you can jump over), fires plasma
	// bolts, calls in zombies and goes into a rage under 30 % health. No fire effects: demonic technology.
	model = "zombie";
	if(level.boss_custom)
		model = "btd_behemoth";
	b = add_boss("Behemoth", model, 16000, 6, 60, 90, 1.5);
	b.hp_pp = 14000;
	b.hp_dvar = "btd_behemoth_health";
	if(level.boss_custom)
	{
		b.meleerange = 260;	// 5 times the size of a player
		b.speed = 4;
		b.width = 500;		// room it takes in the model viewer
		b.eyeheight = 330;
	}
	add_ability(b, "slam", 9);
	add_ability(b, "plasma", 6);
	add_ability(b, "summon", 20);
	b.slam_radius = 450;
	b.slam_dmg = 60;
	b.slam_delay = 0.3;		// the fist hits the ground after this many seconds
	b.shockwave = true;		// the damage travels outwards as rings, jumping over one avoids it
	b.plasma_range = 2500;
	b.plasma_shots = 3;
	b.plasma_dmg = 35;
	b.plasma_radius = 110;
	b.plasma_speed = 900;
	b.plasma_delay = 0.2;
	b.summon_count = 4;	// + 1 per player
	b.enrage = 0.3;			// below this fraction of health: faster, harder hits, shorter cooldowns
	if(level.boss_custom)
	{
		// custom_bosses/: the walk is 10 poses of both legs in a loop, the arms play once per attack
		b.walkparts = [];
		add_walkpart(b, "tag_walk_", 10, true);
		add_anim(b, "melee", "tag_punch_", 8);
		add_anim(b, "slam", "tag_punch_", 8);
		add_anim(b, "plasma", "tag_plasma_", 6);
		add_anim(b, "summon", "tag_summon_", 6);
		b.plasma_tag = "tag_flash";	// in front of the raised arms
	}

	// 6. Eye of the Void: the final final boss, a flying pyramid ship with a giant eye (_pyramid.gsc).
	// Rays, rockets every 2 s at a random player, launches ships and zombies. Own AI, no PeZBOT.
	btd_zombies\_pyramid::add_def();
}

add_boss(name, model, health, speed, meleedmg, meleerange, meleecd)
{
	b = spawnStruct();
	b.name = name;
	b.model = model;
	b.health = health;
	b.hp_pp = 0;		// health added per player beyond the first (set by define_bosses / _pyramid.gsc)
	b.hp_dvar = "";
	b.speed = speed;
	b.meleedmg = meleedmg;
	b.meleerange = meleerange;
	b.meleecd = meleecd;
	b.abilities = [];
	b.anims = [];

	// Walk cycle: parts shown one after another, like the normal zombie. For a new model
	// list its own parts here (prefix, number of frames).
	b.walkparts = [];
	add_walkpart(b, "tag_l_arm_", 12, false);
	add_walkpart(b, "tag_r_arm_", 12, false);
	add_walkpart(b, "tag_l_leg_", 11, false);
	add_walkpart(b, "tag_r_leg_", 11, false);

	level.boss_defs[level.boss_defs.size] = b;
	return b;
}

add_ability(b, type, cooldown)
{
	a = spawnStruct();
	a.type = type;
	a.cooldown = cooldown;
	b.abilities[b.abilities.size] = a;
}

// cycle false: the zombie limb swing (frames go there and back); true: poses go round in a loop
add_walkpart(b, prefix, frames, cycle)
{
	p = spawnStruct();
	p.prefix = prefix;
	p.frames = frames;
	p.cycle = cycle;
	b.walkparts[b.walkparts.size] = p;
}

// Attack animation: parts prefix1 .. prefixN are shown one after another when the attack
// happens (gun, melee, rockets, slam, charge, summon), then it goes back to frame 1.
add_anim(b, name, prefix, frames)
{
	p = spawnStruct();
	p.prefix = prefix;
	p.frames = frames;
	b.anims[name] = p;
}

//================================================================================================
// Wave flow, called from btd_gametypes\survival\_survival_logic.gsc
//================================================================================================
is_boss_wave_after(normalwave)
{
	if(level.boss_interval <= 0)
		return false;
	return (normalwave % level.boss_interval) == 0;
}

run_boss_wave(normalwave)
{
	level.bosswavecount++;
	index = (level.bosswavecount - 1) % level.boss_defs.size;
	cheat = getDvarInt("btd_cheat_boss");	// test cheat: always this boss (1 to 6)
	if(cheat >= 1 && cheat <= level.boss_defs.size)
		index = cheat - 1;
	cycle = int((level.bosswavecount - 1) / level.boss_defs.size);
	def = level.boss_defs[index];

	// break before the boss, same as between normal waves
	level.status = "grace";
	level.canjoin = "yes";
	players = getentarray("player","classname");
	for(i=0;i<players.size;i++)
	{
		if(players[i].team == "allies" && players[i].sessionstate == "spectator")
			players[i] thread maps\mp\gametypes\_globallogic::spawnPlayer();
		wait 0.1;
	}
	iPrintlnBold("^1BOSS WAVE ^7in " + level.grace_time + " seconds!");
	wait level.grace_time;

	// wait for someone to fight it
	while(1)
	{
		playing = false;
		players = getentarray("player","classname");
		for(i=0;i<players.size;i++)
		{
			if(players[i].sessionstate == "playing")
				playing = true;
		}
		if(playing)
			break;
		wait 5;
	}

	level.status = "play";
	level.canjoin = "no";
	level.isbosswave = true;

	btd_gametypes\survival\_survival_spawns::init();

	players = getentarray("player","classname");
	escorts = level.boss_escort;
	if(escorts > 0)
		escorts += players.size * 2;
	if(level.maxzombies && escorts > level.maxzombies - 1)
		escorts = level.maxzombies - 1;

	level.totalzomsinwave = escorts;
	level.wavetospawn = escorts;
	level.tempzombies = [];
	for(z=0;z<escorts;z++)
	{
		level.tempzombies[z] = spawnStruct();
		level.tempzombies[z].health = level.zommaxhealth;
	}

	iPrintlnBold("^1" + def.name + " ^7has arrived!");
	level notify("wave_start");

	boss = spawn_boss(def, normalwave, cycle);

	for(i=0;i<escorts;i++)
	{
		wait 1;
		ent = k3\_zombie::spawnzombie();
		if(level.wavetospawn > 0)
			level.wavetospawn--;
		if(isDefined(level.tempzombies[i + 1]))
			level.tempzombies[i + 1] = undefined;
		ent.pers["isBot"] = true;
		ent.bIsBot = true;
		ent thread svr\PeZBOT::Connected();
	}

	while(level.bosses.size > 0 || level.zombies.size > 0 || level.buggedzom)
		wait 0.5;

	level.isbosswave = false;
	level notify("wave_end");
	level.status = "grace";
	if(level.ammo_drops == 1)
		level notify("ammo_notify");
	if(level.trade_drop == 1)
		level notify("trade_notify");
	wait 2;
	iPrintlnBold("^1" + def.name + " ^2has been defeated!");
}

//================================================================================================
// Spawning
//================================================================================================
spawn_boss(def, normalwave, cycle)
{
	players = getentarray("player","classname");
	numplayers = 0;
	for(i=0;i<players.size;i++)
	{
		if(players[i].sessionstate == "playing" || players[i].sessionstate == "spectator")
			numplayers++;
	}
	if(numplayers < 1)
		numplayers = 1;

	// stronger the later the wave, the more players and every round through the five
	// base health + hp_pp for every player beyond the first (both tunable, see btd_settings.cfg), then the percent / wave / cycle multipliers
	basehp = def.health;
	perplayer = def.hp_pp;
	if(def.hp_dvar != "")
	{
		basehp = createdvar(def.hp_dvar, def.health, 1, 10000000, "int");
		perplayer = createdvar(def.hp_dvar + "_per_player", def.hp_pp, 0, 10000000, "int");
	}
	health = (basehp + perplayer * (numplayers - 1)) * level.boss_health_pct / 100.0;
	health = health * (1.0 + (normalwave - 1) * 0.15);
	health = health * (1.0 + cycle);
	health = int(health);
	if(health < 1)
		health = 1;

	dmgscale = (level.boss_dmg_pct / 100.0) * (1.0 + (normalwave - 1) * 0.05) * (1.0 + cycle * 0.25);

	spawnpoint = random_spawn_origin();
	if(isDefined(def.flying))
		spawnpoint = spawnpoint + (0,0,level.pyramid_height);
	boss = spawn("script_model", spawnpoint);
	boss setModel(def.model);
	boss.angles = (0,0,0);
	boss.targetname = "zom";
	boss.name = "^1" + def.name;
	boss.isboss = true;
	boss.def = def;
	boss.dmgscale = dmgscale;
	boss.currentsurface = "default";
	boss.wasbugged = false;
	boss.attacksoundplaying = false;
	boss.timesreset = 0;
	boss.bossbusy = false;
	boss.enraged = false;
	boss.animactive = true;

	// read by svr\PeZBOT.gsc
	boss.movespeed = def.speed;
	boss.meleedmg = int(def.meleedmg * dmgscale);
	boss.meleerange = def.meleerange;
	boss.meleecd = def.meleecd;
	boss.nextmelee = 0;

	level.bosses[level.bosses.size] = boss;

	if(isDefined(def.flying))
	{
		// flying boss: own AI in _pyramid.gsc, no PeZBOT, no walk parts
		boss thread boss_damage(health);
		boss thread btd_zombies\_pyramid::think();
		boss thread boss_sounds();
		thread boss_hud(boss);
		return boss;
	}

	boss thread boss_parts();
	boss thread boss_damage(health);
	boss thread boss_think();
	if(isDefined(def.keepdist))
		boss thread boss_keepdist();
	boss thread boss_undermap();
	boss thread boss_sounds();
	boss thread boss_footsteps();
	boss thread boss_melee_anim();
	thread boss_hud(boss);

	boss.pers["isBot"] = true;
	boss.bIsBot = true;
	boss thread svr\PeZBOT::Connected();

	return boss;
}

random_spawn_origin()
{
	if(isDefined(level.zomspawns) && level.zomspawns.size)
		return level.zomspawns[randomInt(level.zomspawns.size)].origin;

	// fall back to a player's position, should not happen
	players = getentarray("player","classname");
	for(i=0;i<players.size;i++)
	{
		if(players[i].sessionstate == "playing")
			return players[i].origin;
	}
	return (0,0,0);
}

//================================================================================================
// Health and death
//================================================================================================
boss_damage(health)
{
	self endon("death_dmg");
	wait 0.05;

	self.health = health;
	self.maxhealth = health;
	self setCanDamage(1);
	oldhealth = self.health;
	self.attackers = [];
	attacker = undefined;

	while(1)
	{
		self waittill("damage", iDamage, attacker, vDir, vPoint, sMeansOfDeath, modelName, tagName, partName, iDFlags);
		if(self.health == oldhealth)
			self.health = self.health - iDamage;

		if(isPlayer(attacker))
		{
			if(maps\mp\gametypes\_class::isPrimaryDamage(sMeansOfDeath) && isDefined(partName) && partName == "tag_head")
			{
				extradmg = iDamage * (100 + level.zom_headshot) / 100;
				extradmg = int(extradmg - iDamage);
				self.health = self.health - extradmg;
			}

			newattacker = true;
			for(i=0;i<self.attackers.size;i++)
			{
				if(isDefined(self.attackers[i]) && self.attackers[i] == attacker)
					newattacker = false;
			}
			if(newattacker)
				self.attackers[self.attackers.size] = attacker;

			attacker thread maps\mp\gametypes\_damagefeedback::updateDamageFeedback(false);

			extradmg = iDamage;
			if(attacker maps\mp\gametypes\_class::cac_hasSpecialty("specialty_bulletdamage") && maps\mp\gametypes\_class::isPrimaryDamage(sMeansOfDeath))
				extradmg = iDamage * (100 + level.cac_bulletdamage_data) / 100;
			else if(attacker maps\mp\gametypes\_class::cac_hasSpecialty("specialty_explosivedamage") && maps\mp\gametypes\_class::isExplosiveDamage(sMeansOfDeath))
				extradmg = iDamage * (100 + level.cac_explosivedamage_data) / 100;
			extradmg = int(extradmg - iDamage);
			self.health = self.health - extradmg;
			self.health = self.health - attacker btd_lobby\_abilities::bonus_damage(self, iDamage, sMeansOfDeath, partName);	// class abilities
		}

		if(isDefined(self.def.eyes) && self.health > 0)
			btd_zombies\_eyebrain::boss_hit(self);
		if(isDefined(self.def.servants) && self.health > 0)
			btd_zombies\_servant::boss_hit(self, oldhealth - self.health);

		oldhealth = self.health;
		if(randomInt(100) < 30)
			self playSound("zom_pain");
		if(self.health <= 0)
			break;
	}

	self.health = 0;
	self notify("death");
	self notify("disconnect");	// ends the PeZBOT threads, same as normal zombies

	if(isPlayer(attacker))
	{
		iPrintln(attacker.name + " ^7killed ^1" + self.def.name + "^7!");
		boss_reward(attacker, 25, 500);
		attacker btd_lobby\_stats::on_boss_kill();
	}

	for(i=0;i<self.attackers.size;i++)
	{
		if(!isPlayer(self.attackers[i]))
			continue;
		if(isPlayer(attacker) && self.attackers[i] == attacker)
			continue;
		boss_reward(self.attackers[i], 10, 200);
	}

	origin = self.origin + (0,0,10);
	playfx(level.fx_gib, origin);
	playfx(level.boss_fx_explosion, origin);
	earthquake(0.5, 1.5, origin, 800);
	thread playsoundatlocation("gib", origin, 3);
	self delete();

	remove_dead_bosses();
}

// killmult: how many zombie kills worth of currency and server XP, rankxp: rank XP
boss_reward(player, killmult, rankxp)
{
	player thread maps\mp\gametypes\_rank::giveRankXP("kill", rankxp);
	if(isDefined(level.btd_currency_per_kill))
		player btd_lobby\_progress::earn_kill_currency(killmult);
	if(isDefined(level.btd_xp_kill))
		player btd_lobby\_progress::add_xp(level.btd_xp_kill * killmult);
	player.score += rankxp;
	player.pers["score"] = player.score;
	player.kills++;
	player.pers["kills"] = player.kills;
}

remove_dead_bosses()
{
	bosses = level.bosses;
	level.bosses = [];
	for(i=0;i<bosses.size;i++)
	{
		if(isDefined(bosses[i]))
			level.bosses[level.bosses.size] = bosses[i];
	}
}

// Bosses never die from falling under the map or getting stuck: they are put back on a spawn.
boss_undermap()
{
	self endon("death");
	while(1)
	{
		wait 0.5;
		if(isDefined(level.spawnMins) && self.origin[2] < level.spawnMins[2] - 200)
			self teleport_boss();
	}
}

teleport_boss()
{
	self.origin = random_spawn_origin();
	self.timesreset = 0;
	self.buggyBotCounter = 0;
	self svr\PeZBOT::BotReset();
}

boss_sounds()
{
	self endon("death");
	while(1)
	{
		wait 4 + randomInt(4);
		self playSound(level.boss_snd_roar);
	}
}

boss_footsteps()
{
	self endon("death");
	while(1)
	{
		wait 0.5 + randomFloat(0.2);
		if(!self.bossbusy)
			self playSound("step_run_" + self.currentsurface);
	}
}

//================================================================================================
// Animations (flipbook parts, same idea as the normal zombie)
//================================================================================================
boss_parts()
{
	self endon("death");
	wait 0.05;

	def = self.def;
	for(i=0;i<def.walkparts.size;i++)
		self thread start_walkpart(def.walkparts[i]);

	// attack animations start on frame 1
	keys = getArrayKeys(def.anims);
	for(i=0;i<keys.size;i++)
	{
		a = def.anims[keys[i]];
		self showPart(a.prefix + 1);
		for(f=2;f<=a.frames;f++)
			self hidePart(a.prefix + f);
	}
}

start_walkpart(p)
{
	if(p.cycle)
		self thread cycle_parts(p.prefix, p.frames);
	else
		self thread k3\_zombie::moveparts(p.prefix, p.frames);
}

// shows pose 1, 2, 3 .. frames, 1, 2 .. one after another, 0.08 s each
cycle_parts(tag, frames)
{
	self endon("death");
	wait 0.05;

	for(i=2;i<=frames;i++)
		self hidePart(tag + i);
	self showPart(tag + 1);

	shown = 1;
	while(1)
	{
		wait 0.1;
		if(isDefined(self.animactive) && !self.animactive)
			continue;

		next = shown + 1;
		if(next > frames)
			next = 1;
		self hidePart(tag + shown);
		self showPart(tag + next);
		shown = next;
	}
}

// plays an attack animation once (forward, then back to frame 1), does nothing if the
// boss has no animation with that name
play_anim(name)
{
	self endon("death");
	if(!isDefined(self.def.anims[name]))
		return;

	a = self.def.anims[name];
	if(isDefined(self.animplaying) && isDefined(self.animplaying[a.prefix]))
		return;
	self.animplaying[a.prefix] = true;

	for(f=2;f<=a.frames;f++)
	{
		self hidePart(a.prefix + (f - 1));
		self showPart(a.prefix + f);
		wait 0.05;
	}
	self hidePart(a.prefix + a.frames);
	self showPart(a.prefix + 1);

	self.animplaying[a.prefix] = undefined;
}

boss_melee_anim()
{
	self endon("death");
	while(1)
	{
		self waittill("boss_melee");
		self thread play_anim("melee");
	}
}

//================================================================================================
// Special attacks
//================================================================================================
boss_think()
{
	self endon("death");
	wait 2;

	// first use of every attack comes after half its cooldown
	self.nextability = [];
	for(i=0;i<self.def.abilities.size;i++)
		self.nextability[i] = gettime() + int(self ability_cooldown(self.def.abilities[i]) * 500);

	while(1)
	{
		wait 0.25;
		if(self.bossbusy)
			continue;

		if(isDefined(self.def.enrage) && !self.enraged && self.health < self.maxhealth * self.def.enrage)
		{
			self enrage();
			continue;
		}

		for(i=0;i<self.def.abilities.size;i++)
		{
			if(gettime() < self.nextability[i])
				continue;

			a = self.def.abilities[i];
			used = false;
			switch(a.type)
			{
				case "slam":	used = self ability_slam(); break;
				case "gun":		used = self ability_gun(); break;
				case "rockets":	used = self ability_rockets(); break;
				case "summon":	used = self ability_summon(); break;
				case "plasma":	used = self ability_plasma(); break;
				case "charge":	used = self ability_charge(); break;
			}

			if(used)
			{
				self.nextability[i] = gettime() + int(self ability_cooldown(a) * 1000);
				break;
			}
		}
	}
}

// Brood Mother: backs away from players that get too close, over free ground only
boss_keepdist()
{
	self endon("death");
	wait 3;
	while(1)
	{
		wait 0.1;
		if(self.bossbusy)
			continue;
		p = nearest_player();
		if(!isDefined(p) || dist2d(p.origin, self.origin) > self.def.keepdist * 0.8)
			continue;

		self set_busy(true);
		blocked = 0;
		for(i=0;i<80;i++)
		{
			p = nearest_player();
			if(!isDefined(p) || dist2d(p.origin, self.origin) > self.def.keepdist)
				break;
			dir = vectorNormalize((self.origin[0] - p.origin[0], self.origin[1] - p.origin[1], 0));
			next = self.origin + dir * self.def.speed;
			wall = bulletTrace(self.origin + (0,0,40), next + (0,0,40), false, self);
			ground = bulletTrace(next + (0,0,40), next - (0,0,80), false, self);
			if(wall["fraction"] < 1 || ground["fraction"] >= 1)
			{
				blocked++;
				if(blocked >= 5)
					break;
			}
			else
				self.origin = ground["position"];
			self face_towards(p.origin);
			wait 0.05;
		}
		self set_busy(false);
	}
}

dist2d(a, b)
{
	return distance((a[0], a[1], 0), (b[0], b[1], 0));
}

nearest_player()
{
	best = undefined;
	bestdist = 99999999;
	players = playing_players();
	for(i=0;i<players.size;i++)
	{
		d = dist2d(players[i].origin, self.origin);
		if(d < bestdist)
		{
			bestdist = d;
			best = players[i];
		}
	}
	return best;
}

// below the enrage limit: roars, then moves faster, hits harder and uses its attacks more often
enrage()
{
	self.enraged = true;
	self set_busy(true);
	iPrintlnBold("^1" + self.def.name + " ^7is enraged!");
	self playSound(level.boss_snd_roar);
	earthquake(1.0, 2.0, self.origin, 1500);
	wait 1.5;
	self.movespeed = int(self.def.speed * 1.6);
	self.meleedmg = int(self.meleedmg * 1.4);
	self.dmgscale = self.dmgscale * 1.3;
	self.meleecd = self.meleecd * 0.7;
	self set_busy(false);
}

ability_cooldown(a)
{
	cd = a.cooldown * level.boss_cd_pct / 100.0;
	if(isDefined(self.enraged) && self.enraged)
		cd = cd * 0.6;
	return cd;
}

// stops PeZBOT moving and attacking until set_busy(false)
set_busy(busy)
{
	self.bossbusy = busy;
	if(busy)
		self notify("BotMovementComplete");
	else
		self svr\PeZBOT::BotReset();
}

playing_players()
{
	list = [];
	players = level.players;
	for(i=0;i<players.size;i++)
	{
		if(isDefined(players[i]) && isDefined(players[i].sessionstate) && players[i].sessionstate == "playing")
			list[list.size] = players[i];
	}
	return list;
}

eye_pos()
{
	if(isDefined(self.def.eyeheight))
		return self.origin + (0,0,self.def.eyeheight);
	return self.origin + (0,0,60);
}

can_see_player(player)
{
	return sightTracePassed(self eye_pos(), player getEye(), false, self);
}

hurt_player(player, damage, mod)
{
	damage = int(damage);
	if(damage < 1)
		damage = 1;
	dir = VectorNormalize(player.origin - self.origin);
	player thread [[level.callbackPlayerDamage]](self, self, damage, 0, mod, "", player.origin, dir, "none", 0);
}

face_towards(pos)
{
	angles = vectorToAngles(pos - self.origin);
	self.angles = (0, angles[1], 0);
}

tag_or_offset(tag, offset)
{
	if(isDefined(tag))
		return self getTagOrigin(tag);
	return self.origin + offset;
}

// Butcher / Behemoth: hits the ground, damages every player around
ability_slam()
{
	players = playing_players();
	close = false;
	for(i=0;i<players.size;i++)
	{
		if(distance(players[i].origin, self.origin) < self.def.slam_radius * 0.8)
			close = true;
	}
	if(!close)
		return false;

	self set_busy(true);
	self playSound(level.boss_snd_roar);
	self thread play_anim("slam");
	delay = 0.6;
	if(isDefined(self.def.slam_delay))
		delay = self.def.slam_delay;
	wait delay;

	origin = self.origin;
	playfx(level.boss_fx_slam, origin);
	earthquake(0.8, 1.2, origin, self.def.slam_radius * 2);
	thread playsoundatlocation(level.boss_snd_explosion, origin, 3);

	radius = self.def.slam_radius;
	if(isDefined(self.def.shockwave) && self.def.shockwave)
	{
		self shockwave(origin, radius, self.def.slam_dmg * self.dmgscale);
		self set_busy(false);
		return true;
	}
	players = playing_players();
	for(i=0;i<players.size;i++)
	{
		d = distance(players[i].origin, origin);
		if(d > radius)
			continue;
		if(!sightTracePassed(origin + (0,0,30), players[i] getEye(), false, self))
			continue;
		dmg = self.def.slam_dmg * self.dmgscale * (1.0 - (d / radius) * 0.6);
		self hurt_player(players[i], dmg, "MOD_EXPLOSIVE");
	}

	wait 0.4;
	self set_busy(false);
	return true;
}

// Rings that run outwards from the fist. A player standing on the ground when a ring passes is hurt once, one in the
// air (jumping) is not.
shockwave(origin, radius, damage)
{
	hit = [];
	rings = 6;
	for(r=1;r<=rings;r++)
	{
		ringr = radius * r / rings;
		for(a=0;a<8;a++)
			playfx(level.boss_fx_explosion, origin + anglesToForward((0, a * 45 + r * 15, 0)) * ringr);
		thread playsoundatlocation(level.boss_snd_explosion, origin + anglesToForward((0, r * 60, 0)) * ringr, 2);
		players = playing_players();
		for(i=0;i<players.size;i++)
		{
			if(isDefined(hit[players[i] getEntityNumber()]))
				continue;
			d = dist2d(players[i].origin, origin);
			if(d > ringr + 60 || d < ringr - 120)
				continue;
			if(players[i].origin[2] > origin[2] + 35)
				continue;
			hit[players[i] getEntityNumber()] = true;
			self hurt_player(players[i], damage * (1.0 - (ringr / radius) * 0.5), "MOD_EXPLOSIVE");
		}
		wait 0.12;
	}
	wait 0.3;
}

// Reaper: stands and fires a burst at the nearest player it can see
ability_gun()
{
	target = undefined;
	best = 999999999;
	players = playing_players();
	for(i=0;i<players.size;i++)
	{
		d = distance(players[i].origin, self.origin);
		if(d < self.def.gun_minrange || d > self.def.gun_maxrange)
			continue;
		if(d >= best)
			continue;
		if(!self can_see_player(players[i]))
			continue;
		best = d;
		target = players[i];
	}
	if(!isDefined(target))
		return false;

	self set_busy(true);
	self.bFaceNearestEnemy = false;

	for(s=0;s<self.def.gun_shots;s++)
	{
		if(!isDefined(target) || target.sessionstate != "playing")
			break;

		self face_towards(target.origin);
		start = self tag_or_offset(self.def.gun_tag, (0,0,55) + anglesToRight(self.angles) * 20);
		aim = target getEye() - (0,0,10);
		dist = distance(start, aim);
		spread = dist * self.def.gun_spread;
		aim = aim + (randomFloatRange(spread * -1, spread), randomFloatRange(spread * -1, spread), randomFloatRange(spread * -1, spread));
		end = start + VectorNormalize(aim - start) * (dist + 200);

		self playSound(level.boss_snd_gun);
		self thread play_anim("gun");

		trace = bulletTrace(start, end, true, self);
		if(isDefined(trace["entity"]) && isPlayer(trace["entity"]) && trace["entity"].sessionstate == "playing")
			self hurt_player(trace["entity"], self.def.gun_dmg * self.dmgscale, "MOD_RIFLE_BULLET");

		wait 0.1;
	}

	self.bFaceNearestEnemy = true;
	wait 0.3;
	self set_busy(false);
	return true;
}

// Warlord / Behemoth: one rocket at every player in range at the same time
ability_rockets()
{
	targets = [];
	players = playing_players();
	for(i=0;i<players.size;i++)
	{
		if(distance(players[i].origin, self.origin) > self.def.rocket_range)
			continue;
		if(!self can_see_player(players[i]))
			continue;
		targets[targets.size] = players[i];
	}
	if(!targets.size)
		return false;

	self set_busy(true);
	self playSound(level.boss_snd_roar);
	self thread play_anim("rockets");
	delay = 0.5;
	if(isDefined(self.def.rocket_delay))
		delay = self.def.rocket_delay;
	wait delay;

	for(i=0;i<targets.size;i++)
	{
		if(!isDefined(targets[i]) || targets[i].sessionstate != "playing")
			continue;
		start = self tag_or_offset(self.def.rocket_tag, (0,0,85) + anglesToRight(self.angles) * -15 + (0,0,i * 4));
		thread fire_rocket(self, start, targets[i].origin + (0,0,30), self.def.rocket_speed, self.def.rocket_radius, self.def.rocket_dmg * self.dmgscale);
		wait 0.05;
	}

	wait 0.5;
	self set_busy(false);
	return true;
}

fire_rocket(boss, start, target, speed, radius, damage)
{
	trace = bulletTrace(start, target + VectorNormalize(target - start) * 2000, false, boss);
	impact = trace["position"];
	dist = distance(start, impact);
	if(dist < 10)
		dist = 10;
	time = dist / speed;
	if(time < 0.1)
		time = 0.1;

	dir = VectorNormalize(impact - start);
	rocket = spawn("script_model", start);
	rocket setModel(level.boss_rocket_model);
	rocket.angles = vectorToAngles(dir);
	rocket playSound(level.boss_snd_rocket);
	rocket moveTo(impact, time);
	rocket thread rocket_trail(dir);

	wait time;

	rocket notify("exploded");
	rocket delete();

	playfx(level.boss_fx_explosion, impact);
	earthquake(0.6, 1, impact, radius * 3);
	thread playsoundatlocation(level.boss_snd_explosion, impact, 3);

	players = playing_players();
	for(i=0;i<players.size;i++)
	{
		d = distance(players[i].origin, impact);
		if(d > radius)
			continue;
		if(!sightTracePassed(impact + (0,0,20), players[i] getEye(), false, undefined))
			continue;
		dmg = int(damage * (1.0 - (d / radius) * 0.75));
		if(dmg < 1)
			dmg = 1;
		dmgdir = VectorNormalize(players[i].origin - impact);
		if(isDefined(boss))
			players[i] thread [[level.callbackPlayerDamage]](boss, boss, dmg, 0, "MOD_EXPLOSIVE", "", players[i].origin, dmgdir, "none", 0);
		else
			players[i] thread [[level.callbackPlayerDamage]](players[i], players[i], dmg, 0, "MOD_EXPLOSIVE", "", players[i].origin, dmgdir, "none", 0);
	}
}

rocket_trail(dir)
{
	self endon("exploded");
	self endon("death");
	while(isDefined(self))
	{
		btd_lobby\_common::fx_pulse(level.boss_fx_trail, self.origin, dir * -1);
		wait 0.1;
	}
}

// Behemoth: a volley of slow plasma bolts at the nearest player it can see
ability_plasma()
{
	target = undefined;
	best = 99999999;
	players = playing_players();
	for(i=0;i<players.size;i++)
	{
		d = distance(players[i].origin, self.origin);
		if(d > self.def.plasma_range || d >= best)
			continue;
		if(!self can_see_player(players[i]))
			continue;
		best = d;
		target = players[i];
	}
	if(!isDefined(target))
		return false;

	self set_busy(true);
	self thread play_anim("plasma");
	self face_towards(target.origin);
	wait self.def.plasma_delay;

	for(i=0;i<self.def.plasma_shots;i++)
	{
		if(!isDefined(target) || target.sessionstate != "playing")
			break;
		self face_towards(target.origin);
		start = self tag_or_offset(self.def.plasma_tag, (0,0,220) + anglesToForward(self.angles) * 120);
		self playSound(level.boss_snd_rocket);
		thread fire_plasma(self, start, target.origin + (0,0,40), self.def.plasma_speed, self.def.plasma_radius, self.def.plasma_dmg * self.dmgscale);
		wait 0.3;
	}

	wait 0.4;
	self set_busy(false);
	return true;
}

// like fire_rocket, but without the fire trail
fire_plasma(boss, start, target, speed, radius, damage)
{
	trace = bulletTrace(start, target + VectorNormalize(target - start) * 2000, false, boss);
	impact = trace["position"];
	time = distance(start, impact) / speed;
	if(time < 0.1)
		time = 0.1;

	bolt = spawn("script_model", start);
	bolt setModel(level.boss_rocket_model);
	bolt.angles = vectorToAngles(impact - start);
	bolt moveTo(impact, time);
	wait time;
	bolt delete();

	playfx(level.boss_fx_explosion, impact);
	earthquake(0.4, 0.8, impact, radius * 3);
	players = playing_players();
	for(i=0;i<players.size;i++)
	{
		d = distance(players[i].origin, impact);
		if(d > radius)
			continue;
		if(!sightTracePassed(impact + (0,0,20), players[i] getEye(), false, undefined))
			continue;
		dmg = int(damage * (1.0 - (d / radius) * 0.5));
		if(dmg < 1)
			dmg = 1;
		dmgdir = VectorNormalize(players[i].origin - impact);
		if(isDefined(boss))
			players[i] thread [[level.callbackPlayerDamage]](boss, boss, dmg, 0, "MOD_EXPLOSIVE", "", players[i].origin, dmgdir, "none", 0);
	}
}

// Brood Mother: new zombies come out around her
ability_summon()
{
	free = level.maxzombies - level.zombies.size;
	if(level.maxzombies && free < 2)
		return false;

	count = self.def.summon_count + playing_players().size;
	if(level.maxzombies && count > free)
		count = free;

	self set_busy(true);
	self playSound(level.boss_snd_roar);
	self thread play_anim("summon");
	wait 0.8;

	for(i=0;i<count;i++)
	{
		angle = (360 / count) * i;
		offset = anglesToForward((0, angle, 0)) * 90;
		pos = self.origin + offset;
		trace = bulletTrace(self.origin + (0,0,40), pos + (0,0,40), false, self);
		if(trace["fraction"] < 1)
			pos = self.origin;

		zom = k3\_zombie::spawnzombie();
		zom.origin = pos;
		zom.pers["isBot"] = true;
		zom.bIsBot = true;
		zom thread svr\PeZBOT::Connected();
		playfx(level.fx_gib, pos + (0,0,10));
		wait 0.1;
	}

	wait 0.3;
	self set_busy(false);
	return true;
}

// Behemoth: winds up, then charges in a straight line and hurts everyone it runs into
ability_charge()
{
	target = undefined;
	players = playing_players();
	for(i=0;i<players.size;i++)
	{
		d = distance(players[i].origin, self.origin);
		if(d < self.def.charge_minrange || d > self.def.charge_maxrange)
			continue;
		if(!self can_see_player(players[i]))
			continue;
		target = players[i];
		break;
	}
	if(!isDefined(target))
		return false;

	self set_busy(true);
	self.bFaceNearestEnemy = false;
	self face_towards(target.origin);
	self playSound(level.boss_snd_roar);
	self thread play_anim("charge");
	wait 0.8;

	if(isDefined(target) && target.sessionstate == "playing")
		self face_towards(target.origin);

	dir = anglesToForward(self.angles);
	maxdist = self.def.charge_maxrange + 200;
	travelled = 0;
	hit = [];

	while(travelled < maxdist)
	{
		next = self.origin + dir * self.def.charge_speed;
		trace = bulletTrace(self.origin + (0,0,40), next + (0,0,40), false, self);
		if(trace["fraction"] < 1)
		{
			earthquake(0.6, 0.8, self.origin, 500);
			break;
		}
		self.origin = next;
		travelled += self.def.charge_speed;

		players = playing_players();
		for(i=0;i<players.size;i++)
		{
			already = false;
			for(h=0;h<hit.size;h++)
			{
				if(hit[h] == players[i])
					already = true;
			}
			if(already)
				continue;
			if(distance(players[i].origin, self.origin) < 70)
			{
				hit[hit.size] = players[i];
				earthquake(0.8, 1, players[i].origin, 200);
				self hurt_player(players[i], self.def.charge_dmg * self.dmgscale, "MOD_MELEE");
			}
		}
		wait 0.05;
	}

	self.bFaceNearestEnemy = true;
	wait 0.5;
	self set_busy(false);
	return true;
}

//================================================================================================
// HUD: boss name and health bar at the top of the screen, under the wave bar
//================================================================================================
boss_hud(boss)
{
	barwidth = 300;
	bary = 52;

	name = newHudElem();
	name.alignX = "center";
	name.alignY = "middle";
	name.horzAlign = "fullscreen";
	name.vertAlign = "fullscreen";
	name.x = 320;
	name.y = bary - 10;
	name.alpha = 1;
	name.sort = 5;
	name.fontscale = 1.6;
	name.hideWhenInMenu = true;
	name setText("^1BOSS: ^7" + boss.def.name);

	back = newHudElem();
	back.alignX = "center";
	back.alignY = "top";
	back.horzAlign = "fullscreen";
	back.vertAlign = "fullscreen";
	back.x = 320;
	back.y = bary - 1;
	back.alpha = 0.6;
	back.sort = 5;
	back.color = (0,0,0);
	back.hideWhenInMenu = true;
	back setShader("white", barwidth + 4, 12);

	bar = newHudElem();
	bar.alignX = "left";
	bar.alignY = "top";
	bar.horzAlign = "fullscreen";
	bar.vertAlign = "fullscreen";
	bar.x = 320 - (barwidth / 2);
	bar.y = bary + 1;
	bar.alpha = 1;
	bar.sort = 6;
	bar.color = (0.8,0,0);
	bar.hideWhenInMenu = true;
	bar setShader("white", barwidth, 8);

	oldwidth = barwidth;
	while(isDefined(boss) && (!isDefined(boss.maxhealth) || boss.health > 0))
	{
		if(isDefined(boss.maxhealth) && boss.maxhealth > 0)
		{
			width = int(boss.health / boss.maxhealth * barwidth);
			if(width < 1)
				width = 1;
			if(width != oldwidth)
				bar scaleOverTime(0.1, width, 8);
			oldwidth = width;
		}
		wait 0.1;
	}

	bar scaleOverTime(0.2, 1, 8);
	wait 0.2;
	name fadeOverTime(1);
	name.alpha = 0;
	bar.alpha = 0;
	back fadeOverTime(1);
	back.alpha = 0;
	wait 1;
	name destroy();
	bar destroy();
	back destroy();
}
