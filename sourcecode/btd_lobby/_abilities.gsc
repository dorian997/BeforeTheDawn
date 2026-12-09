//================================================================================================
// File Name  : _abilities.gsc
// File Info  : Class abilities. Every class (btd_lobby\_classes.gsc) has passives that are always
//              on and actives used with a key. Each ability unlocks at its own level, so a new
//              player can pick any class and grows into it.
//
// Keys: actives are sent with "openscriptmenu btd_ability active1" (and active2). The first time a
//       player spawns on a lobby or game server the btd_ability menu binds them to 5 and 6
//       (btd_ability_autobind 0 turns that off). Players can rebind by hand:
//          /bind <key> openscriptmenu btd_ability active1
//
// HUD: one line per active, bottom left: "[5] Turret: READY" or the seconds left.
//
// Actives work in matches only; the safe zone has no zombies, so there they just say so.
// Zombie damage from abilities is sent as a "damage" notify with the owner as attacker, so the
// owner gets the kill, XP and currency like for a normal kill.
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

// Called from btd_menus\buy_menu\_shop::init (every server, before the first wait).
setup()
{
	level.btd_ability_autobind = createdvar("btd_ability_autobind", 1, 0, 1, "int");
	btd_lobby\_training::setup();	// permanent stat upgrades (menu btd_training)
	btd_lobby\_prestige_items::setup();	// prestige 2-10 items (menu btd_prestige, key 9)
	btd_lobby\_hoverboard::setup();	// prestige item, opened from the Abilities menu and key 8
	btd_lobby\_universal::setup();	// universal abilities (all classes), bought at the bench, keys H J K L

	game["menu_btd_ability"] = "btd_ability";
	precacheMenu(game["menu_btd_ability"]);
	game["menu_btd_abilities"] = "btd_abilities";	// the Abilities menu (in-game menu, key 5)
	precacheMenu(game["menu_btd_abilities"]);

	// Sentry turrets from Meshy (custom_weapons), three models by Engineer level. Each is two
	// models so only the gun turns: <name>_base (tripod, origin on the ground) and <name>_gun
	// (origin on the swivel, barrel to +x). Height and muzzle come from
	// tools/weapons/meshy_sentry_to_xmodel.py (BASE_HEIGHT and "muzzle from the gun origin").
	// They live in mod.ff like the custom weapons, so a server with btd_custom_weapons 0 (old
	// mod.ff) uses a SAW on an ammo crate for every tier.
	// Turret damage and ward healing grow with the match difficulty (Easy, Normal, Hard, Nightmare,
	// Insane), in percent of the base values below. Turrets follow the boss health preset
	// (75 / 100 / 150 / 200 / 300) and wards the boss damage preset (75 / 100 / 125 / 175 / 250)
	// from _match_settings.gsc, so they keep up with the tougher zombies and the harder hits.
	level.btd_turret_diff_pct = [];
	level.btd_turret_diff_pct[0] = 75;
	level.btd_turret_diff_pct[1] = 100;
	level.btd_turret_diff_pct[2] = 150;
	level.btd_turret_diff_pct[3] = 200;
	level.btd_turret_diff_pct[4] = 300;
	level.btd_ward_diff_pct = [];
	level.btd_ward_diff_pct[0] = 75;
	level.btd_ward_diff_pct[1] = 100;
	level.btd_ward_diff_pct[2] = 125;
	level.btd_ward_diff_pct[3] = 175;
	level.btd_ward_diff_pct[4] = 250;
	level.btd_turret_tiers = [];
	custom = (getDvar("btd_custom_weapons") != "0");
	//         unlock  models                   height  muzzle (fwd, up)  damage  life  shot gap  range  name
	add_turret(10, "btd_sentry",  custom, 16.4, 25.5, 14.3, 10, 30, 0.15, 1200, "Sentry Turret");
	add_turret(30, "btd_sentry2", custom, 23.0, 15.8, 11.2, 18, 40, 0.12, 1400, "Sentry Turret Mk II");
	add_turret(70, "btd_sentry3", custom, 22.8, 25.0, 15.2, 28, 50, 0.09, 1600, "Heavy Sentry");
	level.btd_crate_model = "com_bomb_objective";	// placeholder for the barricade, mine and tesla coil
	level.btd_ammo_model = level.btd_crate_model;	// Engineer ammo drop, Medic medkit: Meshy models in mod.ff
	level.btd_med_model = level.btd_crate_model;
	if(custom)
	{
		level.btd_ammo_model = "btd_ammocrate";
		level.btd_med_model = "btd_medcrate";
	}
	if(!btd_lobby\_common::is_lobby())
	{
		precacheModel(level.btd_crate_model);
		precacheModel(level.btd_ammo_model);
		precacheModel(level.btd_med_model);
	}

	// Medic healing wards, three Meshy models by Medic level (one piece each, nothing turns). They
	// live in mod.ff like the custom weapons, so a server with btd_custom_weapons 0 (old mod.ff)
	// uses an ammo crate for every tier. A weaker ward lasts longer: 2 min, 1.5 min, 1 min.
	level.btd_ward_tiers = [];
	wards = (getDvar("btd_custom_weapons") != "0");
	//        unlock  model        radius  heal/s  life  name
	add_ward(10, "btd_ward1", wards, 250, 4, 120, "Healing Ward");
	add_ward(30, "btd_ward2", wards, 350, 8, 90, "Healing Ward Mk II");
	add_ward(70, "btd_ward3", wards, 450, 15, 60, "Healing Beacon");

	level.btd_fx_muzzle = loadfx("muzzleflashes/saw_flash_wv");
	level.btd_fx_blast = loadfx("explosions/artilleryExp_dirt_brown");
	level.btd_fx_shock = loadfx("misc/ui_pickup_available");
	level.btd_fx_blink = loadfx("misc/light_c4_blink");
	if(!btd_lobby\_common::is_lobby())
		level.btd_fx_flame = loadfx("fire/jet_afterburner");	// stock effect, the flamethrower

	precacheString(&"READY");

	define_abilities();
	setup_icons();
}

// HUD icons of the actives (tools/ability_icons): shown bottom right, in the row of the
// nightvision icon, instead of the text lines. Matches only (like the models above): every
// precached shader takes one of the map's shader slots, and abilities do nothing in the safe zone.
// btd_ability_icons 0 turns them off (text lines as before).
setup_icons()
{
	level.btd_ability_icons = false;
	createdvar("btd_ability_icons", 1, 0, 1, "int");
	// Where the first icon sits (screen right/bottom, 640x480 units from the edges) and its size.
	// Slot 2 goes to the left of slot 1. Read again twice a second: change them in the console.
	createdvar("btd_ability_icon_x", -190, -640, 0, "int");
	createdvar("btd_ability_icon_y", -50, -480, 0, "int");
	createdvar("btd_ability_icon_size", 32, 8, 96, "int");
	if(btd_lobby\_common::is_lobby() || getDvarInt("btd_ability_icons") == 0)
		return;

	level.btd_ability_icons = true;
	// universal abilities (_universal.gsc): shader btd_ab_ua_<id>
	if(level.btd_ua)
	{
		for(i = 0; i < level.btd_ua_items.size; i++)
			precacheShader("btd_ab_ua_" + level.btd_ua_items[i].id);
	}
	// every class's actives; the shader is "btd_ab_" + ability id
	classes = getArrayKeys(level.btd_abilities);
	for(c = 0; c < classes.size; c++)
	{
		list = level.btd_abilities[classes[c]];
		for(i = 0; i < list.size; i++)
		{
			if(list[i].type == "active")
				precacheShader("btd_ab_" + list[i].id);
		}
	}
}

//================================================================================================
// Ability table. type "passive" or "active"; slot 1 or 2 for actives (key 5 or 6); unlock level;
// cooldown in seconds for actives. label is the HUD text (must be a literal for precacheString).
//================================================================================================

define_abilities()
{
	level.btd_abilities = [];

	add("soldier", "marksman", "Marksman", "passive", 0, 1, 0, "+10% damage with assault rifles");
	add("soldier", "rally", "Rally", "active", 1, 5, 60, "Heals you and allies nearby, +20% damage for 10 s");
	add("soldier", "conditioning", "Conditioning", "passive", 0, 15, 0, "+20 max health");
	add("soldier", "fragbarrage", "Frag Barrage", "active", 2, 20, 90, "6 grenades where you aim: 150 damage each, 5 m");
	add("soldier", "suppress", "Suppressing Fire", "active", 2, 40, 120, "Zombies in front of you (12 m) slowed 50% for 5 s");
	add("soldier", "adrenaline", "Adrenaline Rush", "active", 2, 60, 180, "Immortal and faster reloads for 4 s");

	add("medic", "regen", "Regeneration", "passive", 0, 1, 0, "Heal 2 health per second");
	add("medic", "medkit", "Medpack Crate", "active", 1, 5, 40, "Drops a crate with 8 medpacks (carry 2, key 7 heals)");
	// Each ward and turret tier is a spell of its own: own unlock level, own cooldown, own stats
	// (add_ward / add_turret below, in the same order). Key 6 / key 5 default to the strongest one
	// the player has unlocked; the Abilities menu can bind any other to a key.
	add("medic", "ward1", "Healing Ward", "active", 2, 10, 240, "Ward that heals everyone near it: 4 health per second, 6 m, stays 2 min (more on harder difficulties)");
	add("medic", "ward2", "Healing Ward Mk II", "active", 2, 30, 300, "Bigger ward: 8 health per second, 9 m, stays 1.5 min");
	add("medic", "ward3", "Healing Beacon", "active", 2, 70, 480, "Largest ward: 15 health per second, 11 m, stays 1 min");
	add("medic", "fieldcare", "Field Care", "passive", 0, 15, 0, "Allies near you heal 2 health per second");
	add("medic", "revivepulse", "Revive Pulse", "active", 2, 20, 100, "Heals allies within 10 m by 60");
	add("medic", "antidote", "Antidote Aura", "active", 2, 40, 150, "Allies within 8 m take 30% less damage for 10 s");
	add("medic", "overheal", "Overheal", "active", 2, 60, 200, "+50 shield for allies within 10 m, 20 s");

	add("scout", "lightfeet", "Light Feet", "passive", 0, 1, 0, "Move 12% faster");
	add("scout", "sprint", "Sprint", "active", 1, 5, 35, "Move 50% faster for 6 s");
	add("scout", "scavenger", "Scavenger", "passive", 0, 15, 0, "+20% currency per kill");
	add("scout", "smokebomb", "Smoke Bomb", "active", 2, 20, 90, "Zombies within 6 m lose their target for 8 s");
	add("scout", "dash", "Grappling Dash", "active", 2, 40, 45, "Dash forward 12 m");
	add("scout", "surge", "Currency Surge", "active", 2, 60, 150, "+50% currency per kill for 15 s");

	add("assassin", "coldsteel", "Cold Steel", "passive", 0, 1, 0, "+30% damage with pistols and the knife");
	add("assassin", "vanish", "Vanish", "active", 1, 5, 45, "Zombies lose you for 5 s");
	add("assassin", "shadow", "Shadow", "passive", 0, 15, 0, "Zombies go for other players first");
	add("assassin", "shadowstrike", "Shadow Strike", "active", 2, 20, 60, "Teleport behind a zombie, knife does x3 for 4 s");
	add("assassin", "poison", "Poison Blades", "active", 2, 40, 120, "Knife hits poison: 25 damage per second, 8 s");
	add("assassin", "deathmark", "Death Mark", "active", 2, 60, 150, "Marked zombie explodes on death: 300 damage, 6 m");

	add("sniper", "deadeye", "Deadeye", "passive", 0, 1, 0, "+50% headshot damage with sniper rifles");
	add("sniper", "mark", "Marked Target", "active", 1, 5, 30, "The zombie you aim at takes double damage for 10 s");
	add("sniper", "heavyrounds", "Heavy Rounds", "passive", 0, 15, 0, "+25% damage with sniper rifles");
	add("sniper", "ghillie", "Ghillie Cloak", "active", 2, 20, 120, "Zombies ignore you while you stand still, 15 s");
	add("sniper", "pierce", "Piercing Round", "active", 2, 40, 60, "Your next shot pierces up to 5 zombies");
	add("sniper", "spotter", "Spotter Drone", "active", 2, 60, 180, "Marks zombies within 40 m: +20% damage, 12 s");

	add("engineer", "thrifty", "Thrifty", "passive", 0, 1, 0, "Upgrades at the bench cost 20% less");
	add("engineer", "turret1", "Sentry Turret", "active", 1, 10, 240, "Turret that shoots zombies: 10 damage, 30 s (more on harder difficulties)");
	add("engineer", "turret2", "Sentry Turret Mk II", "active", 1, 30, 300, "Stronger turret: 18 damage, faster, 40 s");
	add("engineer", "turret3", "Heavy Sentry", "active", 1, 70, 480, "Heavy turret with miniguns: 28 damage, fastest, 50 s");
	add("engineer", "ammodrop", "Ammo Drop", "active", 2, 5, 45, "Drops an ammo crate that refills everyone");
	add("engineer", "overclock", "Overclock", "passive", 0, 15, 0, "Turret deals 50% more damage and lasts 15 s longer");
	add("engineer", "barricade", "Barricade Wall", "active", 2, 20, 120, "Wall with 500 HP that holds zombies, 45 s");
	add("engineer", "tesla", "Tesla Coil", "active", 2, 40, 240, "Coil: 40 damage per second within 8 m, 40 s");
	add("engineer", "emp", "EMP Pulse", "active", 2, 60, 180, "Stuns zombies within 10 m for 4 s");

	add("demolisher", "blastexpert", "Blast Expert", "passive", 0, 1, 0, "+40% explosive damage");
	add("demolisher", "airstrike", "Airstrike", "active", 1, 5, 60, "Three blasts where you aim");
	add("demolisher", "resupply", "Resupply", "passive", 0, 15, 0, "Grenades refill every 45 s");
	add("demolisher", "mine", "Cluster Mine", "active", 2, 20, 90, "Mine: 400 damage within 5 m when a zombie steps near");
	add("demolisher", "carpet", "Carpet Bomb", "active", 2, 40, 180, "8 blasts in a 30 m line, 200 damage each");
	add("demolisher", "slam", "Shockwave Slam", "active", 2, 60, 150, "Knocks zombies back within 8 m, 150 damage");

	add("tank", "thickskin", "Thick Skin", "passive", 0, 1, 0, "+50% max health");
	add("tank", "taunt", "Taunt", "active", 1, 5, 45, "Zombies go for you and you take 60% less damage for 8 s");
	add("tank", "plating", "Plating", "passive", 0, 15, 0, "Take 20% less damage");
	add("tank", "groundslam", "Ground Slam", "active", 2, 20, 90, "Stuns zombies within 7 m for 3 s, 100 damage");
	add("tank", "fortress", "Fortress Mode", "active", 2, 40, 180, "You can't move, 70% less damage, 8 s");
	add("tank", "reflect", "Reflect Shield", "active", 2, 60, 200, "Returns 40% of the damage you take, 6 s");

	add("gunner", "heavyhands", "Heavy Hands", "passive", 0, 1, 0, "+15% damage with machine guns");
	add("gunner", "overdrive", "Overdrive", "active", 1, 5, 50, "Double damage for 8 s");
	add("gunner", "beltfeed", "Belt Feed", "passive", 0, 15, 0, "Machine gun ammo refills every 30 s");
	add("gunner", "belt", "Ammo Belt", "active", 2, 20, 120, "Endless magazine for 6 s");
	add("gunner", "supzone", "Suppression Zone", "active", 2, 40, 150, "8 m zone where zombies are 40% slower, 10 s");
	add("gunner", "minigun", "Minigun Burst", "active", 2, 60, 240, "Faster fire, endless ammo, double damage, 10 s");

	add("shock", "static", "Static", "passive", 0, 1, 0, "Your bullets slow zombies for 2 s");
	add("shock", "lightning", "Shock Burst", "active", 1, 5, 35, "Shocks up to 6 zombies around you");
	add("shock", "conductor", "Conductor", "passive", 0, 15, 0, "+15% damage to slowed zombies");
	add("shock", "chain", "Chain Lightning", "active", 2, 20, 60, "Jumps between 6 zombies, 120 damage each");
	add("shock", "stungren", "Stun Grenade", "active", 2, 40, 120, "Stuns zombies within 8 m of where you aim, 4 s");
	add("shock", "storm", "Storm Field", "active", 2, 60, 200, "6 m field around you: 30 damage per second, 12 s");

	// HUD labels: only one per key. Every precached string takes one of the 512 config strings of
	// the map (G_FindConfigstringIndex overflow), so the line shows the key and the cooldown, and
	// the ability bound to each key is printed at spawn and when the key is changed.
	level.btd_ability_labels = [];
	label("key", 1, &"[5] ");
	label("key", 2, &"[6] ");
	label("turret", 0, &"Turret: ");
	label("ward", 0, &"Ward: ");
	label("medpack", 0, &"Medpacks [7]: ");
	label("hover", 0, &"Hoverboard: ");
}

add_turret(unlock, model, custom, height, fwd, up, dmg, life, gap, range, name)
{
	t = spawnStruct();
	t.unlock = unlock;
	t.name = name;
	if(custom)
	{
		t.base_model = model + "_base";
		t.gun_model = model + "_gun";
		t.height = height;
		t.muzzle = (fwd, 0, up);
	}
	else
	{
		t.base_model = "com_bomb_objective";
		t.gun_model = "weapon_saw";
		t.height = 32;
		t.muzzle = (30, 0, 8);
	}
	t.dmg = dmg;
	t.life = life;
	t.gap = gap;
	t.range = range;
	if(!btd_lobby\_common::is_lobby())	// abilities only work in matches: save config strings in the safe zone
	{
		precacheModel(t.base_model);
		precacheModel(t.gun_model);
	}
	level.btd_turret_tiers[level.btd_turret_tiers.size] = t;
}

add_ward(unlock, model, custom, radius, heal, life, name)
{
	w = spawnStruct();
	w.unlock = unlock;
	w.name = name;
	w.model = "com_bomb_objective";
	if(custom)
		w.model = model;
	w.radius = radius;
	w.heal = heal;
	w.life = life;
	if(!btd_lobby\_common::is_lobby())
		precacheModel(w.model);
	level.btd_ward_tiers[level.btd_ward_tiers.size] = w;
}

add(class_id, id, name, type, slot, unlock, cooldown, desc)
{
	a = spawnStruct();
	a.class = class_id;
	a.id = id;
	a.name = name;
	a.type = type;
	a.slot = slot;
	a.unlock = unlock;
	a.cooldown = cooldown;
	a.desc = desc;
	if(!isDefined(level.btd_abilities[class_id]))
		level.btd_abilities[class_id] = [];
	level.btd_abilities[class_id][level.btd_abilities[class_id].size] = a;
}

label(id, slot, str)
{
	precacheString(str);
	level.btd_ability_labels[id + slot] = str;
}

// The abilities of a class, in table order (empty array for none).
class_abilities(class_id)
{
	if(!isDefined(class_id) || !isDefined(level.btd_abilities[class_id]))
		return [];
	return level.btd_abilities[class_id];
}

// True if the player's class has this ability and the player's level has unlocked it.
has(id)
{
	list = class_abilities(self btd_lobby\_classes::get_class());
	for(i = 0; i < list.size; i++)
	{
		if(list[i].id == id)
			return (self cached_level() >= list[i].unlock);
	}
	return false;
}

// get_level() walks the XP table, and has() runs on every zombie hit: keep it for 2 seconds.
cached_level()
{
	now = getTime();
	if(!isDefined(self.btd_lvl_time) || now - self.btd_lvl_time > 2000)
	{
		self.btd_lvl = self btd_lobby\_progress::get_level();
		self.btd_lvl_time = now;
	}
	return self.btd_lvl;
}

// The class's active abilities in table order (the Abilities menu lists them like this).
class_actives()
{
	actives = [];
	list = class_abilities(self btd_lobby\_classes::get_class());
	for(i = 0; i < list.size; i++)
	{
		if(list[i].type == "active")
			actives[actives.size] = list[i];
	}
	return actives;
}

// The ability a key (1 = key 5, 2 = key 6) uses: the one picked in the Abilities menu, else the
// strongest unlocked active of that slot, else the first one of the slot (shown as locked).
bound(slot)
{
	actives = self class_actives();

	if(isDefined(self.btd_bind) && isDefined(self.btd_bind[slot]))
	{
		for(i = 0; i < actives.size; i++)
		{
			if(actives[i].id == self.btd_bind[slot])
				return actives[i];
		}
	}

	best = undefined;
	for(i = 0; i < actives.size; i++)
	{
		if(actives[i].slot != slot)
			continue;
		if(!isDefined(best) || (self has(actives[i].id) && actives[i].unlock > best.unlock) || !self has(best.id))
			best = actives[i];
	}
	return best;
}

// Milliseconds left on an ability's cooldown (each ability has its own).
cd_left_ms(id)
{
	if(!isDefined(self.btd_cd[id]))
		return 0;
	left = self.btd_cd[id] - getTime();
	if(left < 0)
		return 0;
	return left;
}

cd_left(id)
{
	return int((self cd_left_ms(id) + 999) / 1000);
}

// One line per ability for the class menu, e.g. "Lv 5  Rally (key 5): heals ...".
describe(class_id, lvl)
{
	lines = [];
	list = class_abilities(class_id);
	for(i = 0; i < list.size; i++)
	{
		a = list[i];
		text = a.name;
		if(a.type == "active")
			text = text + " [" + (a.slot + 4) + "]";
		text = text + ": " + a.desc;
		if(lvl < a.unlock)
			text = "^1Lv " + a.unlock + " ^7" + text;
		else
			text = "^2Lv " + a.unlock + " ^7" + text;
		lines[lines.size] = text;
	}
	return lines;
}

//================================================================================================
// Per player (lobby and game servers): binds, HUD, passives, key presses
//================================================================================================

// Threaded from _lobby.gsc and _game.gsc when the player connects.
player_init()
{
	self endon("disconnect");

	self.btd_cd = [];	// ability id -> time (ms) it is ready again
	self.btd_bind = [];	// key slot -> ability id picked in the menu
	self.btd_medpacks = 0;	// carried medpacks, up to 2
	self create_hud();
	self thread btd_lobby\_prestige_items::player_init();
	self thread btd_lobby\_training::player_init();
	self thread btd_lobby\_universal::player_init();
	self thread menu_loop();
	self thread hud_loop();

	while(1)
	{
		self waittill("spawned_player");
		wait 0.05;	// after _class.gsc, the saved loadout and the Armor upgrade
		if(!isDefined(self.btd_binds_done) && level.btd_ability_autobind)
		{
			self.btd_binds_done = true;
			self openMenu(game["menu_btd_ability"]);	// the menu binds 5 and 6, then closes
		}
		self thread on_spawn();
		self thread announce_keys();
		self thread flame_watch();
		self thread tracer_watch();
	}
}

// The HUD shows only the key and the cooldown, so say what the keys do.
announce_keys()
{
	self endon("disconnect");
	self endon("death");
	wait 2;
	for(slot = 1; slot <= 2; slot++)
	{
		b = self bound(slot);
		if(isDefined(b) && self has(b.id))
			self iPrintLn("Key " + (slot + 4) + ": ^3" + b.name);
	}
}

menu_loop()
{
	self endon("disconnect");

	while(1)
	{
		self waittill("menuresponse", menu, response);
		if(menu == game["menu_btd_abilities"])
		{
			if(response == "pitems")
			{
				self btd_lobby\_prestige_items::open_menu();
				continue;
			}
			if(response == "hover")
			{
				self closeMenu();
				self btd_lobby\_hoverboard::toggle();
				continue;
			}
			// Clicked in the Abilities menu: close it first so the player sees where things are placed.
			if(response.size == 4 && getSubStr(response, 0, 3) == "use")
			{
				actives = self class_actives();
				n = int(getSubStr(response, 3));
				if(n >= 1 && n <= actives.size && n <= 7)
				{
					self closeMenu();
					self use_ability(actives[n - 1]);
				}
			}
			else if(response == "bind1" || response == "bind2")
			{
				self cycle_bind(int(getSubStr(response, 4)));
				self update_menu_dvars();
				self openMenu(game["menu_btd_abilities"]);
			}
			continue;
		}
		if(menu != game["menu_btd_ability"])
			continue;
		if(response == "active1")
			self use_active(1);
		else if(response == "active2")
			self use_active(2);
		else if(response == "active3")
			self use_medpack();
		else if(response == "active4")
			self btd_lobby\_hoverboard::toggle();
		else if(response == "active5")
			self btd_lobby\_prestige_items::open_key();
		else if(response.size > 3 && getSubStr(response, 0, 3) == "ua_")
			self btd_lobby\_universal::key(getSubStr(response, 3));	// universal abilities, keys H J K L
	}
}

//================================================================================================
// Abilities menu: in-game menu (V key menu, item 5, next to the Admin menu). Shows the class
// abilities with their unlock level, and the actives with READY or the seconds left. Clicking an
// active uses it, the same as keys 5 and 6. Text comes from ui_btd_abm_* client dvars.
//================================================================================================

open_menu()
{
	if(!self btd_lobby\_progress::has_levels())
	{
		self iPrintLnBold("This server has no classes, so there are no abilities");
		return;
	}
	if(self get_class_id() == "" && !self btd_lobby\_hoverboard::owned() && self btd_lobby\_progress::get_prestige() < 2)
	{
		self iPrintLnBold("Pick a class at the upgrade bench in the safe zone first");
		return;
	}

	self update_menu_dvars();
	self closeMenu();
	self openMenu(game["menu_btd_abilities"]);
}

get_class_id()
{
	return self btd_lobby\_classes::get_class();
}

update_menu_dvars()
{
	lvl = self btd_lobby\_progress::get_level();
	class_id = self get_class_id();

	info = "Level " + self btd_lobby\_progress::get_display_level() + "    Class: " + btd_lobby\_classes::class_name(class_id);
	if(btd_lobby\_common::is_lobby())
		info = info + "    ^3(actives work in matches)";
	self setClientDvar("ui_btd_abm_info", info);

	// Buttons: one per active ability of the class (up to 7), empty when there are fewer.
	actives = self class_actives();
	for(n = 1; n <= 7; n++)
	{
		text = "";
		if(n <= actives.size)
		{
			a = actives[n - 1];
			if(lvl < a.unlock)
				text = "^1" + a.name + "  (Level " + a.unlock + ")";
			else
			{
				left = self cd_left(a.id);
				if(left > 0)
					text = "^3" + a.name + "  " + format_time(left);
				else
					text = a.name + "  ^2READY";
			}
		}
		self setClientDvar("ui_btd_abm_btn" + n, text);
	}

	// Hoverboard (prestige item): button 8 of the menu, empty when not bought.
	self setClientDvar("ui_btd_abm_hover", self btd_lobby\_hoverboard::menu_text());

	// Which ability sits on key 5 and key 6 (click to change).
	for(slot = 1; slot <= 2; slot++)
	{
		text = "";
		b = self bound(slot);
		if(isDefined(b))
			text = "Key " + (slot + 4) + ": " + b.name + "  ^5(change)";
		self setClientDvar("ui_btd_abm_key" + slot, text);
	}

	// Every ability of the class with the level it unlocks at.
	lines = describe(class_id, lvl);
	for(i = 0; i < 9; i++)
	{
		text = "";
		if(i < lines.size)
			text = lines[i];
		self setClientDvar("ui_btd_abm_ab" + i, text);
	}
}

// "4 min", "45 s" for the menu.
format_time(seconds)
{
	if(seconds >= 60)
		return int((seconds + 59) / 60) + " min";
	return seconds + " s";
}

// Abilities menu: a key button moves the key to the next unlocked active of the class.
cycle_bind(slot)
{
	actives = self class_actives();
	unlocked = [];
	for(i = 0; i < actives.size; i++)
	{
		if(self has(actives[i].id))
			unlocked[unlocked.size] = actives[i];
	}
	if(unlocked.size == 0)
		return;

	current = self bound(slot);
	pick = 0;
	for(i = 0; i < unlocked.size; i++)
	{
		if(isDefined(current) && unlocked[i].id == current.id)
			pick = (i + 1) % unlocked.size;
	}
	self.btd_bind[slot] = unlocked[pick].id;
	self iPrintLn("Key " + (slot + 4) + " now uses ^3" + unlocked[pick].name);
}

on_spawn()
{
	self endon("disconnect");
	self endon("death");
	self notify("btd_abilities_spawn");
	self endon("btd_abilities_spawn");

	self.btd_invisible = undefined;
	self.btd_taunt = undefined;
	self.btd_rally_until = 0;
	self.btd_overdrive_until = 0;
	self.btd_taunt_until = 0;
	self.btd_cloak = undefined;
	self.btd_fortress = undefined;
	self.btd_immortal_until = 0;
	self.btd_antidote_until = 0;
	self.btd_shield = 0;
	self.btd_shield_until = 0;
	self.btd_reflect_until = 0;
	self.btd_surge_until = 0;
	self.btd_strike_until = 0;
	self.btd_poison_until = 0;
	self.btd_pierce_until = 0;
	self.btd_belt_until = 0;
	self.btd_minigun_until = 0;

	// Health passives on top of the Armor upgrade.
	hp = self.maxhealth;
	if(self has("conditioning"))
		hp += 20;
	if(self has("thickskin"))
		hp = int(hp * 1.5);
	if(hp != self.maxhealth)
	{
		self.maxhealth = hp;
		self.health = hp;
	}

	self update_speed();

	last_grenades = getTime();
	last_belt = getTime();
	while(1)
	{
		wait 1;
		if(self.sessionstate != "playing")
			continue;

		if(self has("regen") && self.health < self.maxhealth)
			self heal(2);

		if(self has("fieldcare"))
		{
			players = level.players;
			for(i = 0; i < players.size; i++)
			{
				p = players[i];
				if(p != self && isAlive(p) && p.sessionstate == "playing" && p.health < p.maxhealth && distance(p.origin, self.origin) < 300)
					p heal(2);
			}
		}

		if(self has("resupply") && getTime() - last_grenades > 45000)
		{
			last_grenades = getTime();
			if(self hasWeapon("frag_grenade_mp"))
				self giveMaxAmmo("frag_grenade_mp");
		}

		if(self has("beltfeed") && getTime() - last_belt > 30000)
		{
			last_belt = getTime();
			w = btd_menus\buy_menu\_shop::find_weapon(self getCurrentWeapon());
			if(isDefined(w) && w.category == "lmg")
				self btd_general\_hardcore::give_ammo(w.weapon);
		}
	}
}

heal(amount)
{
	if(btd_general\_hardcore::no_healing())	// hardcore: nobody heals
		return;
	hp = self.health + amount;
	if(hp > self.maxhealth)
		hp = self.maxhealth;
	self.health = hp;
}

update_speed()
{
	scale = 1.0;
	if(self has("lightfeet"))
		scale = 1.12;
	scale = scale * self btd_lobby\_training::speed_mult();	// Training: Fleet Foot
	if(isDefined(self.btd_sprinting))
		scale = 1.5;
	if(isDefined(self.btd_fortress))
		scale = 0;
	scale = scale * self btd_lobby\_universal::speed_mult();	// Adrenaline, Fortify
	if(isDefined(self.btd_infected))
		scale = scale * level.infect_slow / 100.0;	// Brain Servant infection (btd_zombies\_servant.gsc)
	self setMoveSpeedScale(scale);
}

//================================================================================================
// HUD
//================================================================================================

create_hud()
{
	self.btd_ability_hud = [];
	self.btd_ability_hud_id = [];
	for(slot = 1; slot <= 2; slot++)
	{
		h = newClientHudElem(self);
		h.x = 40;
		h.y = 384 + 18 * slot;	// under the level line
		h.alignX = "left";
		h.alignY = "middle";
		h.horzAlign = "left";
		h.vertAlign = "top";
		h.fontscale = 1.4;
		h.archived = false;
		h.alpha = 0;
		self.btd_ability_hud[slot] = h;
		self.btd_ability_hud_id[slot] = "";
	}

	// Icons (matches only, see setup_icons): the picture, the seconds left on it, and the key.
	self.btd_icon_hud = [];
	self.btd_icon_time = [];
	self.btd_icon_key = [];
	self.btd_icon_id = [];
	self.btd_icon_size = [];
	if(level.btd_ability_icons)
	{
		for(slot = 1; slot <= 2; slot++)
		{
			i = newClientHudElem(self);
			i.horzAlign = "right";
			i.vertAlign = "bottom";
			i.alignX = "center";
			i.alignY = "middle";
			i.archived = false;
			i.alpha = 0;
			self.btd_icon_hud[slot] = i;
			self.btd_icon_id[slot] = "";
			self.btd_icon_size[slot] = 0;

			t = newClientHudElem(self);
			t.horzAlign = "right";
			t.vertAlign = "bottom";
			t.alignX = "center";
			t.alignY = "middle";
			t.fontscale = 1.6;
			t.archived = false;
			t.alpha = 0;
			t.color = (1, 0.5, 0.5);
			self.btd_icon_time[slot] = t;

			k = newClientHudElem(self);
			k.horzAlign = "right";
			k.vertAlign = "bottom";
			k.alignX = "right";
			k.alignY = "bottom";
			k.fontscale = 1.4;
			k.archived = false;
			k.alpha = 0;
			k setValue(slot + 4);	// key 5 / key 6
			self.btd_icon_key[slot] = k;
		}
	}

	// Medpacks carried (key 7).
	h = newClientHudElem(self);
	h.x = 40;
	h.y = 438;
	h.alignX = "left";
	h.alignY = "middle";
	h.horzAlign = "left";
	h.vertAlign = "top";
	h.fontscale = 1.4;
	h.archived = false;
	h.alpha = 0;
	h.color = (0.4, 1, 0.4);
	h.label = level.btd_ability_labels["medpack0"];
	self.btd_medpack_hud = h;

	// Timers of the turret and the ward: how long they stay.
	self.btd_timer_hud = [];
	for(n = 0; n < 2; n++)
	{
		h = newClientHudElem(self);
		h.x = 150;
		h.y = 438 + 18 * n;
		h.alignX = "left";
		h.alignY = "middle";
		h.horzAlign = "left";
		h.vertAlign = "top";
		h.fontscale = 1.4;
		h.archived = false;
		h.alpha = 0;
		h.color = (1, 0.9, 0.4);
		if(n == 0)
			h.label = level.btd_ability_labels["turret0"];
		else
			h.label = level.btd_ability_labels["ward0"];
		self.btd_timer_hud[n] = h;
	}
}

// Seconds left on the player's own turret (n 0) or on the ward that helps them: their own or one
// they stand in (n 1). 0 = nothing to show.
timer_left(n)
{
	now = getTime();
	ent = undefined;
	if(n == 0)
	{
		// up to three turrets (one per type): show the one that goes first
		if(isDefined(self.btd_turrets))
		{
			for(i = 0; i < 3; i++)
			{
				t = self.btd_turrets[i];
				if(isDefined(t) && isDefined(t.end_time) && t.end_time > now && (!isDefined(ent) || t.end_time < ent.end_time))
					ent = t;
			}
		}
	}
	else
	{
		ent = self.btd_ward;
		if(!isDefined(ent) && isDefined(level.btd_wards))
		{
			for(i = 0; i < level.btd_wards.size; i++)
			{
				w = level.btd_wards[i];
				if(isDefined(w) && isDefined(w.end_time) && distance(w.origin, self.origin) < w.radius)
					ent = w;
			}
		}
	}
	if(!isDefined(ent) || !isDefined(ent.end_time) || ent.end_time <= now)
		return 0;
	return int((ent.end_time - now + 999) / 1000);
}

icon_off(slot)
{
	self.btd_icon_hud[slot].alpha = 0;
	self.btd_icon_time[slot].alpha = 0;
	self.btd_icon_key[slot].alpha = 0;
}

// The icon of the ability on key slot: bright when ready, dark with the seconds on it while it
// cools down. Position comes from the btd_ability_icon_* dvars (slot 2 is left of slot 1).
icon_show(slot, a)
{
	size = getDvarInt("btd_ability_icon_size");
	x = getDvarInt("btd_ability_icon_x") - (slot - 1) * (size + 6);
	y = getDvarInt("btd_ability_icon_y");

	i = self.btd_icon_hud[slot];
	if(self.btd_icon_id[slot] != a.id || self.btd_icon_size[slot] != size)
	{
		self.btd_icon_id[slot] = a.id;
		self.btd_icon_size[slot] = size;
		i setShader("btd_ab_" + a.id, size, size);
	}
	i.x = x;
	i.y = y;

	t = self.btd_icon_time[slot];
	t.x = x;
	t.y = y;

	k = self.btd_icon_key[slot];
	k.x = x + size / 2;
	k.y = y + size / 2;
	k.alpha = 0.9;

	left = self cd_left(a.id);
	if(left > 0)
	{
		i.color = (0.35, 0.35, 0.35);
		i.alpha = 0.75;
		t setValue(left);
		t.alpha = 1;
	}
	else
	{
		i.color = (0.55, 1, 0.55);
		i.alpha = 1;
		t.alpha = 0;
	}
}

hud_loop()
{
	self endon("disconnect");

	while(1)
	{
		for(slot = 1; slot <= 2; slot++)
		{
			h = self.btd_ability_hud[slot];
			a = self bound(slot);
			if(!isDefined(a) || !self has(a.id) || self.sessionstate != "playing" || !isDefined(level.btd_ability_labels["key" + slot]) || emp_on())
			{
				h.alpha = 0;
				if(level.btd_ability_icons)
					self icon_off(slot);
				continue;
			}

			if(level.btd_ability_icons)
			{
				h.alpha = 0;	// the icon replaces the text line
				self icon_show(slot, a);
				continue;
			}

			if(self.btd_ability_hud_id[slot] != "key")
			{
				self.btd_ability_hud_id[slot] = "key";
				h.label = level.btd_ability_labels["key" + slot];
			}

			left = self cd_left(a.id);
			if(left > 0)
			{
				h.color = (1, 0.4, 0.4);
				h setValue(left);
			}
			else
			{
				h.color = (0.4, 1, 0.4);
				h setText(&"READY");
			}
			h.alpha = 1;
		}

		if(self medpacks() > 0 && self.sessionstate == "playing")
		{
			self.btd_medpack_hud setValue(self medpacks());
			self.btd_medpack_hud.alpha = 1;
		}
		else
			self.btd_medpack_hud.alpha = 0;

		for(n = 0; n < 2; n++)
		{
			left = self timer_left(n);
			if(left > 0 && self.sessionstate == "playing")
			{
				self.btd_timer_hud[n] setValue(left);
				self.btd_timer_hud[n].alpha = 1;
			}
			else
				self.btd_timer_hud[n].alpha = 0;
		}
		wait 0.5;
	}
}

//================================================================================================
// Actives
//================================================================================================

// A key press (slot 1 = key 5, 2 = key 6): uses the ability bound to that key.
use_active(slot)
{
	if(!isAlive(self) || self.sessionstate != "playing")
		return;

	a = self bound(slot);
	if(!isDefined(a))
	{
		if(self btd_lobby\_classes::get_class() == "")
			self iPrintLn("Pick a class at the upgrade bench in the safe zone to get abilities");
		return;
	}
	self use_ability(a);
}

use_ability(a)
{
	if(!isAlive(self) || self.sessionstate != "playing")
		return;

	if(!self has(a.id))
	{
		self iPrintLn("^3" + a.name + " ^7unlocks at level ^3" + a.unlock);
		return;
	}

	if(btd_lobby\_common::is_lobby())
	{
		self iPrintLn("^3" + a.name + " ^7works in matches");
		return;
	}

	if(emp_on())
	{
		self iPrintLn("^5EMP Storm: ^7abilities are offline");
		return;
	}

	left = self cd_left(a.id);
	if(left > 0)
	{
		self iPrintLn("^3" + a.name + " ^7is ready in " + format_time(left));
		return;
	}

	if(!self do_active(a.id))
		return;	// couldn't be used here (e.g. no room for the turret); no cooldown

	self.btd_cd[a.id] = getTime() + a.cooldown * 1000;
}

// true during the EMP Storm event (btd_zombies\_ev_emp.gsc): abilities, turrets and tesla coils are off
emp_on()
{
	return (isDefined(level.emp_active) && level.emp_active);
}

// Returns false when the ability could not be used.
do_active(id)
{
	if(id == "rally")
		return self rally();
	if(id == "medkit")
		return self medkit();
	if(id == "sprint")
		return self sprint();
	if(id == "vanish")
		return self vanish();
	if(id == "mark")
		return self mark_target();
	if(id == "turret1")
		return self place_turret(0);
	if(id == "turret2")
		return self place_turret(1);
	if(id == "turret3")
		return self place_turret(2);
	if(id == "ward1")
		return self place_ward(0);
	if(id == "ward2")
		return self place_ward(1);
	if(id == "ward3")
		return self place_ward(2);
	if(id == "ammodrop")
		return self drop_ammo();
	if(id == "airstrike")
		return self airstrike();
	if(id == "taunt")
		return self taunt();
	if(id == "overdrive")
		return self overdrive();
	if(id == "lightning")
		return self lightning();
	if(id == "fragbarrage")
		return self frag_barrage();
	if(id == "suppress")
		return self suppressing_fire();
	if(id == "adrenaline")
		return self adrenaline_rush();
	if(id == "revivepulse")
		return self revive_pulse();
	if(id == "antidote")
		return self antidote_aura();
	if(id == "overheal")
		return self overheal();
	if(id == "smokebomb")
		return self smoke_bomb();
	if(id == "dash")
		return self grappling_dash();
	if(id == "surge")
		return self currency_surge();
	if(id == "shadowstrike")
		return self shadow_strike();
	if(id == "poison")
		return self poison_blades();
	if(id == "deathmark")
		return self death_mark();
	if(id == "ghillie")
		return self ghillie_cloak();
	if(id == "pierce")
		return self piercing_round();
	if(id == "spotter")
		return self spotter_drone();
	if(id == "barricade")
		return self barricade_wall();
	if(id == "tesla")
		return self tesla_coil();
	if(id == "emp")
		return self emp_pulse();
	if(id == "mine")
		return self cluster_mine();
	if(id == "carpet")
		return self carpet_bomb();
	if(id == "slam")
		return self shockwave_slam();
	if(id == "groundslam")
		return self ground_slam();
	if(id == "fortress")
		return self fortress_mode();
	if(id == "reflect")
		return self reflect_shield();
	if(id == "belt")
		return self ammo_belt();
	if(id == "supzone")
		return self suppression_zone();
	if(id == "minigun")
		return self minigun_burst();
	if(id == "chain")
		return self chain_lightning();
	if(id == "stungren")
		return self stun_grenade();
	if(id == "storm")
		return self storm_field();
	return false;
}

players_near(origin, radius)
{
	list = [];
	players = level.players;
	for(i = 0; i < players.size; i++)
	{
		p = players[i];
		if(isDefined(p) && isAlive(p) && p.sessionstate == "playing" && distance(p.origin, origin) < radius)
			list[list.size] = p;
	}
	return list;
}

rally()
{
	list = players_near(self.origin, 400);
	for(i = 0; i < list.size; i++)
	{
		if(!btd_general\_hardcore::no_healing())
			list[i].health = list[i].maxhealth;
		list[i].btd_rally_until = getTime() + 10000;
		list[i] iPrintLnBold("^2Rally! ^7+20% damage for 10 s");
	}
	return true;
}

// Medpack Crate (id medkit): drops a crate with 8 medpacks. Nobody is healed; players walk up and
// take medpacks (up to 2 carried), then use them with key 7.
medkit()
{
	if(btd_general\_hardcore::no_healing())
	{
		self iPrintLn("^1Hardcore: no medpacks in this match");
		return false;
	}
	spot = self place_spot(40);
	if(!isDefined(spot))
		spot = self.origin;
	crate = spawn("script_model", spot + (0, 0, 2));
	crate.angles = (0, self.angles[1], 0);
	crate setModel(level.btd_med_model);
	crate thread medpack_crate(self, 8, 45);
	self iPrintLn("^2Medpack crate dropped: ^78 medpacks to take for 45 s");
	return true;
}

medpack_crate(owner, stock, life)
{
	end = getTime() + life * 1000;
	while(getTime() < end && stock > 0)
	{
		players = players_near(self.origin, 70);
		for(i = 0; i < players.size && stock > 0; i++)
		{
			p = players[i];
			if(p medpacks() >= 2)
				continue;
			p give_medpacks(1);
			stock--;
			p playLocalSound("weap_pickup");
			p iPrintLn("^2Took a medpack ^7(" + p medpacks() + "/2), key 7 to use it");
		}
		wait 0.25;
	}
	self delete();
}

medpacks()
{
	if(!isDefined(self.btd_medpacks))
		return 0;
	return self.btd_medpacks;
}

give_medpacks(n)
{
	self.btd_medpacks = self medpacks() + n;
	if(self.btd_medpacks > 2)
		self.btd_medpacks = 2;
}

// Key 7: use a medpack, healing to full.
use_medpack()
{
	if(btd_general\_hardcore::no_healing())
	{
		self iPrintLn("^1Hardcore: no medpacks in this match");
		return;
	}
	if(!isAlive(self) || self.sessionstate != "playing")
		return;
	if(btd_lobby\_common::is_lobby())
	{
		self iPrintLn("Medpacks work in matches");
		return;
	}
	if(self medpacks() <= 0)
	{
		self iPrintLn("You have no medpacks");
		return;
	}
	if(self.health >= self.maxhealth)
	{
		self iPrintLn("Your health is already full");
		return;
	}
	if(isDefined(self.btd_medpack_next) && self.btd_medpack_next > getTime())
		return;
	self.btd_medpack_next = getTime() + 2000;
	self.btd_medpacks--;
	self.health = self.maxhealth;
	self playLocalSound("weap_pickup");
	btd_lobby\_common::fx_pulse(level.btd_fx_shock, self.origin + (0, 0, 30));
	self iPrintLn("^2Medpack used ^7(" + self.btd_medpacks + " left)");
}

sprint()
{
	self thread sprint_timer();
	return true;
}

sprint_timer()
{
	self endon("disconnect");
	self.btd_sprinting = true;
	self update_speed();
	self iPrintLn("^2Sprint!");
	wait 6;
	self.btd_sprinting = undefined;
	if(isAlive(self))
		self update_speed();
}

vanish()
{
	self thread vanish_timer();
	return true;
}

vanish_timer()
{
	self endon("disconnect");
	self.btd_invisible = true;
	self iPrintLnBold("^5Vanished: ^7zombies lose you for 5 s");
	wait 5;
	self.btd_invisible = undefined;
	self iPrintLn("^5You are visible again");
}

mark_target()
{
	start = self getEye();
	angles = self getPlayerAngles();
	trace = bulletTrace(start, start + anglesToForward(angles) * 6000, true, self);
	zom = trace["entity"];
	if(!isDefined(zom) || !isDefined(zom.targetname) || zom.targetname != "zom")
	{
		self iPrintLn("Aim at a zombie to mark it");
		return false;
	}
	zom.btd_marked_until = getTime() + 10000;
	self iPrintLn("^1Target marked: ^7double damage for 10 s");
	return true;
}

taunt()
{
	self thread taunt_timer();
	return true;
}

taunt_timer()
{
	self endon("disconnect");
	self.btd_taunt = true;
	self.btd_taunt_until = getTime() + 8000;
	self iPrintLnBold("^3Taunt! ^7Zombies come for you, 60% less damage");
	wait 8;
	self.btd_taunt = undefined;
}

overdrive()
{
	self.btd_overdrive_until = getTime() + 8000;
	self iPrintLnBold("^1Overdrive! ^7Double damage for 8 s");
	return true;
}

//================================================================================================
// Zombie helpers
//================================================================================================

// Damages a zombie (or boss) like a hit from the owner: kill, XP and currency go to the owner.
damage_zombie(zom, amount, owner, mod)
{
	if(!isDefined(zom) || !isDefined(zom.health) || zom.health <= 0)
		return;
	zom notify("damage", int(amount), owner, (0, 0, 1), zom.origin, mod, "", "", "", 0);
}

zombies_near(origin, radius, check_sight)
{
	list = [];
	if(!isDefined(level.zombies))
		return list;
	for(i = 0; i < level.zombies.size; i++)
	{
		z = level.zombies[i];
		if(!isDefined(z) || !isDefined(z.health) || z.health <= 0)
			continue;
		if(distance(z.origin, origin) > radius)
			continue;
		if(check_sight && !sightTracePassed(origin, z.origin + (0, 0, 40), false, z))
			continue;
		list[list.size] = z;
	}
	return list;
}

// Where the player is looking, on the ground (for airstrike and placing things).
aim_point(range)
{
	start = self getEye();
	trace = bulletTrace(start, start + anglesToForward(self getPlayerAngles()) * range, false, self);
	return trace["position"];
}

//================================================================================================
// Engineer: turret and ammo drop
//================================================================================================

place_turret(tier)
{
	// In front of the feet, on the ground, like a claymore.
	forward = anglesToForward((0, self.angles[1], 0));
	spot = self.origin + forward * 50;
	trace = bulletTrace(spot + (0, 0, 40), spot - (0, 0, 100), false, self);
	if(trace["fraction"] >= 1)
	{
		self iPrintLn("No room for the turret here");
		return false;
	}
	if(!sightTracePassed(self.origin + (0, 0, 30), trace["position"] + (0, 0, 30), false, self))
	{
		self iPrintLn("No room for the turret here");
		return false;
	}

	// one turret of each type at a time (up to 3); placing the same type again replaces it
	if(!isDefined(self.btd_turrets))
		self.btd_turrets = [];
	if(isDefined(self.btd_turrets[tier]))
		self.btd_turrets[tier] notify("btd_turret_done");

	// The tripod stays where it is put; only the gun on top turns (turret_think).
	ground = trace["position"];
	base = spawn("script_model", ground);
	base.angles = (0, self.angles[1], 0);

	t = level.btd_turret_tiers[tier];
	base setModel(t.base_model);

	gun = spawn("script_model", ground + (0, 0, t.height));
	gun.angles = (0, self.angles[1], 0);
	gun setModel(t.gun_model);
	gun.base = base;
	gun.owner = self;
	gun.tier = tier;
	self.btd_turrets[tier] = gun;

	life = t.life;
	dmg = int(t.dmg * level.btd_turret_diff_pct[btd_lobby\_common::difficulty_tier()] / 100.0);
	if(dmg < 1)
		dmg = 1;
	if(self has("overclock"))
	{
		life += 15;
		dmg = int(dmg * 1.5);
	}

	gun.end_time = getTime() + life * 1000;	// the HUD timer
	gun thread turret_think(self, dmg, t);
	gun thread turret_lifetime(life);
	gun thread struct_register(300, 70, "btd_turret_done", "Your turret was destroyed by zombies");
	self playLocalSound("mouse_click");
	self iPrintLn("^2" + t.name + " placed ^7for " + life + " s");
	return true;
}

turret_lifetime(life)
{
	self endon("btd_turret_done");
	wait life;
	self notify("btd_turret_done");
}

turret_think(owner, dmg, t)
{
	self thread turret_cleanup(owner);
	self endon("btd_turret_done");

	target = undefined;
	shots = 0;
	while(1)
	{
		wait t.gap;
		if(!isDefined(owner))
		{
			self notify("btd_turret_done");
			return;
		}
		if(emp_on())
			continue;

		eye = self.origin + (0, 0, t.muzzle[2]);	// self is the gun, on the swivel
		if(!isDefined(target) || !isDefined(target.health) || target.health <= 0 || distance(target.origin, eye) > t.range
			|| !sightTracePassed(eye, target.origin + (0, 0, 40), false, target))
		{
			target = undefined;
			best = t.range;
			list = zombies_near(eye, t.range, false);
			for(i = 0; i < list.size; i++)
			{
				d = distance(list[i].origin, eye);
				if(d < best && sightTracePassed(eye, list[i].origin + (0, 0, 40), false, list[i]))
				{
					best = d;
					target = list[i];
				}
			}
		}

		if(!isDefined(target))
			continue;

		dir = vectorNormalize(target.origin + (0, 0, 40) - eye);
		aim = vectorToAngles(dir);
		pitch = clamp_angle(aim[0]);
		if(pitch > 25)
			pitch = 25;
		if(pitch < -25)
			pitch = -25;
		// Full 360: take the short way from the current yaw (rotateTo would spin 350 -> 10 the long way).
		yaw = self.angles[1] + clamp_angle(aim[1] - self.angles[1]);
		self rotateTo((pitch, yaw, 0), 0.1);	// only the gun turns, the tripod stays
		playFx(level.btd_fx_muzzle, eye + anglesToForward((0, aim[1], 0)) * t.muzzle[0], dir);
		shots++;
		if(shots % 2 == 0)
			self playSound("weap_m249saw_fire_npc");
		damage_zombie(target, dmg, owner, "MOD_BTD_TURRET");
	}
}

turret_cleanup(owner)
{
	self waittill("btd_turret_done");
	if(isDefined(owner) && isDefined(owner.btd_turrets) && isDefined(owner.btd_turrets[self.tier]) && owner.btd_turrets[self.tier] == self)
	{
		owner.btd_turrets[self.tier] = undefined;
		owner iPrintLn("Your turret is gone");
	}
	if(isDefined(self.base))
		self.base delete();
	self delete();
}

//================================================================================================
// Medic: healing ward
//================================================================================================

place_ward(tier)
{
	forward = anglesToForward((0, self.angles[1], 0));
	spot = self.origin + forward * 50;
	trace = bulletTrace(spot + (0, 0, 40), spot - (0, 0, 100), false, self);
	if(trace["fraction"] >= 1 || !sightTracePassed(self.origin + (0, 0, 30), trace["position"] + (0, 0, 30), false, self))
	{
		self iPrintLn("No room for the ward here");
		return false;
	}

	if(isDefined(self.btd_ward))
		self.btd_ward notify("btd_ward_done");	// one ward per medic

	t = level.btd_ward_tiers[tier];
	ward = spawn("script_model", trace["position"]);
	ward.angles = (0, self.angles[1], 0);
	ward setModel(t.model);
	self.btd_ward = ward;
	ward.end_time = getTime() + t.life * 1000;	// the HUD timer
	ward.radius = t.radius;
	ward.owner = self;
	if(!isDefined(level.btd_wards))
		level.btd_wards = [];
	level.btd_wards[level.btd_wards.size] = ward;
	heal = int(t.heal * level.btd_ward_diff_pct[btd_lobby\_common::difficulty_tier()] / 100.0);
	if(heal < 1)
		heal = 1;
	ward.heal = heal;
	ward thread ward_think(self, t);
	ward thread struct_register(200, 70, "btd_ward_done", "Your ward was destroyed by zombies");
	self playLocalSound("mouse_click");
	self iPrintLn("^2" + t.name + " placed ^7for " + t.life + " s, heals " + heal + " health per second within " + int(t.radius / 40) + " m");
	return true;
}

ward_think(owner, t)
{
	self endon("btd_ward_done");
	self thread ward_lifetime(t.life);
	self thread ward_cleanup(owner);

	while(1)
	{
		wait 1;
		btd_lobby\_common::fx_pulse(level.btd_fx_shock, self.origin + (0, 0, 10));
		list = players_near(self.origin, t.radius);
		for(i = 0; i < list.size; i++)
			list[i] heal(self.heal);
	}
}

ward_lifetime(life)
{
	self endon("btd_ward_done");
	wait life;
	self notify("btd_ward_done");
}

ward_cleanup(owner)
{
	self waittill("btd_ward_done");
	if(isDefined(owner) && isDefined(owner.btd_ward) && owner.btd_ward == self)
	{
		owner.btd_ward = undefined;
		owner iPrintLn("Your ward is gone");
	}
	self delete();
}

drop_ammo()
{
	forward = anglesToForward((0, self.angles[1], 0));
	spot = self.origin + forward * 40;
	trace = bulletTrace(spot + (0, 0, 40), spot - (0, 0, 100), false, self);
	ground = self.origin;
	if(trace["fraction"] < 1)
		ground = trace["position"];

	crate = spawn("script_model", ground + (0, 0, 2));
	crate.angles = (0, self.angles[1], 0);
	crate setModel(level.btd_ammo_model);
	crate thread ammo_crate(self, 30);
	self iPrintLn("^2Ammo dropped: ^7everyone can refill once for 30 s");
	return true;
}

ammo_crate(owner, life)
{
	used = [];
	end = getTime() + life * 1000;
	while(getTime() < end)
	{
		players = players_near(self.origin, 70);
		for(i = 0; i < players.size; i++)
		{
			p = players[i];
			id = p getEntityNumber();
			if(isDefined(used[id]) && used[id] == p)
				continue;
			used[id] = p;

			weapons = p getWeaponsList();
			for(j = 0; j < weapons.size; j++)
				p btd_general\_hardcore::give_ammo(weapons[j]);
			p playLocalSound("weap_pickup");
			if(isDefined(owner) && p != owner)
				p iPrintLn("^2Ammo refilled ^7from " + owner.name + "'s crate");
			else
				p iPrintLn("^2Ammo refilled");
		}
		wait 0.25;
	}
	self delete();
}

//================================================================================================
// Demolisher and Shock
//================================================================================================

airstrike()
{
	target = self aim_point(3000);
	if(distance(target, self.origin) < 150)
	{
		self iPrintLn("Too close, aim further away");
		return false;
	}
	self thread airstrike_blasts(target);
	self iPrintLnBold("^1Airstrike incoming!");
	return true;
}

airstrike_blasts(center)
{
	self endon("disconnect");
	wait 1;
	for(n = 0; n < 3; n++)
	{
		spot = center + (randomIntRange(-150, 150), randomIntRange(-150, 150), 0);
		playFx(level.btd_fx_blast, spot);
		thread playsound_at(spot, "artillery_impact");
		earthquake(0.5, 1, spot, 800);
		list = zombies_near(spot, 260, false);
		for(i = 0; i < list.size; i++)
			damage_zombie(list[i], 300, self, "MOD_EXPLOSIVE");
		wait 0.4;
	}
}

playsound_at(origin, alias)
{
	ent = spawn("script_origin", origin);
	ent playSound(alias);
	wait 3;
	ent delete();
}

lightning()
{
	list = zombies_near(self.origin + (0, 0, 40), 700, true);
	if(!list.size)
	{
		self iPrintLn("No zombies in range");
		return false;
	}
	count = 0;
	for(i = 0; i < list.size && count < 6; i++)
	{
		btd_lobby\_common::fx_pulse(level.btd_fx_shock, list[i].origin + (0, 0, 40));
		list[i] slow_zombie(3);
		damage_zombie(list[i], 250, self, "MOD_BTD_SHOCK");
		count++;
	}
	earthquake(0.3, 0.5, self.origin, 400);
	self iPrintLn("^5Chain Lightning ^7hit " + count + " zombie(s)");
	return true;
}

// Slows a zombie to half speed for a few seconds (PeZBOT reads zom.movespeed for each step).
slow_zombie(seconds)
{
	self slow_by(seconds, 0.5);
}

// factor 1 = normal speed, 0.5 = half; the strongest slow in force wins.
slow_by(seconds, factor)
{
	if(!isDefined(self.btd_slow_until) || self.btd_slow_until < getTime())
	{
		self.btd_slow_factor = factor;
		self thread slow_timer();
	}
	else if(factor < self.btd_slow_factor)
		self.btd_slow_factor = factor;

	stamp = getTime() + int(seconds * 1000);
	if(!isDefined(self.btd_slow_until) || stamp > self.btd_slow_until)
		self.btd_slow_until = stamp;
}

slow_timer()
{
	self endon("death");
	old = self.movespeed;
	base = level.zomspeed;
	if(isDefined(old))
		base = old;
	while(isDefined(self.btd_slow_until) && self.btd_slow_until > getTime())
	{
		self.movespeed = base * self.btd_slow_factor;
		wait 0.2;
	}
	self.movespeed = old;
	self.btd_slow_factor = 1;
}

// Stun: the zombie hardly moves, loses its target and its hits do nothing (incoming_damage).
stun_zombie(seconds)
{
	self slow_by(seconds, 0.02);
	self.btd_stun_until = getTime() + int(seconds * 1000);
	self.btd_blind_until = self.btd_stun_until;
	btd_lobby\_common::fx_pulse(level.btd_fx_shock, self.origin + (0, 0, 60));
}

//================================================================================================
// Level 20 / 40 / 60 abilities. Visuals use stock effects only (explosion, the pickup glow and the
// blinking light), drawn as rings and lines for auras and lightning.
//================================================================================================

// True while a "until" time stamp (ms) is still in the future.
running(stamp)
{
	return (isDefined(stamp) && stamp > getTime());
}

blast(spot, radius, dmg, owner, mod)
{
	playFx(level.btd_fx_blast, spot);
	thread playsound_at(spot, "artillery_impact");
	earthquake(0.4, 0.8, spot, 600);
	list = zombies_near(spot, radius, false);
	for(i = 0; i < list.size; i++)
		damage_zombie(list[i], dmg, owner, mod);
}

// A ring of glows on the ground, for auras and fields.
fx_ring(center, radius, count)
{
	for(i = 0; i < count; i++)
	{
		a = i * 360 / count;
		btd_lobby\_common::fx_pulse(level.btd_fx_shock, center + (cos(a) * radius, sin(a) * radius, 8));
	}
}

// A line of glows between two points: the lightning.
fx_line(pa, pb)
{
	n = int(distance(pa, pb) / 60);
	if(n < 1)
		n = 1;
	if(n > 12)
		n = 12;
	for(i = 0; i <= n; i++)
		btd_lobby\_common::fx_pulse(level.btd_fx_shock, pa + (pb - pa) * (i / n));
}

// Ring around the player that follows them for a number of seconds.
aura(seconds, radius)
{
	self endon("disconnect");
	self endon("death");
	for(t = 0; t < seconds; t++)
	{
		fx_ring(self.origin, radius, 12);
		wait 1;
	}
}

// The zombie the player aims at, or undefined.
aim_zombie(range)
{
	start = self getEye();
	trace = bulletTrace(start, start + anglesToForward(self getPlayerAngles()) * range, true, self);
	zom = trace["entity"];
	if(isDefined(zom) && isDefined(zom.targetname) && zom.targetname == "zom" && isDefined(zom.health) && zom.health > 0)
		return zom;
	return undefined;
}

// Ground in front of the player for placed things; undefined if there is no room.
place_spot(dist)
{
	forward = anglesToForward((0, self.angles[1], 0));
	spot = self.origin + forward * dist;
	trace = bulletTrace(spot + (0, 0, 40), spot - (0, 0, 100), false, self);
	if(trace["fraction"] >= 1)
		return undefined;
	if(!sightTracePassed(self.origin + (0, 0, 30), trace["position"] + (0, 0, 30), false, self))
		return undefined;
	return trace["position"];
}

//---------------------------------------------------------------------------- Soldier

frag_barrage()
{
	target = self aim_point(2500);
	if(distance(target, self.origin) < 150)
	{
		self iPrintLn("Too close, aim further away");
		return false;
	}
	self thread frag_blasts(target);
	self iPrintLnBold("^1Frag Barrage!");
	return true;
}

frag_blasts(center)
{
	self endon("disconnect");
	wait 0.6;
	for(n = 0; n < 6; n++)
	{
		spot = center + (randomIntRange(-140, 140), randomIntRange(-140, 140), 0);
		blast(spot, 200, 150, self, "MOD_EXPLOSIVE");
		wait 0.25;
	}
}

suppressing_fire()
{
	forward = vectorNormalize(anglesToForward(self getPlayerAngles()) * (1, 1, 0));
	list = zombies_near(self.origin, 480, false);
	hit = 0;
	for(i = 0; i < list.size; i++)
	{
		dir = vectorNormalize((list[i].origin - self.origin) * (1, 1, 0));
		if(vectorDot(dir, forward) > 0.5)	// 60 degrees to each side
		{
			list[i] slow_by(5, 0.5);
			btd_lobby\_common::fx_pulse(level.btd_fx_shock, list[i].origin + (0, 0, 40));
			hit++;
		}
	}
	if(!hit)
	{
		self iPrintLn("No zombies in front of you");
		return false;
	}
	self iPrintLn("^3Suppressing Fire: ^7" + hit + " zombie(s) slowed");
	return true;
}

adrenaline_rush()
{
	self thread adrenaline_timer();
	return true;
}

adrenaline_timer()
{
	self endon("disconnect");
	self endon("death");
	self.btd_immortal_until = getTime() + 4000;
	had = self hasPerk("specialty_fastreload");
	if(!had)
		self setPerk("specialty_fastreload");
	self iPrintLnBold("^1Adrenaline Rush! ^7Immortal for 4 s");
	self thread aura(4, 40);
	wait 4;
	if(!had)
		self unsetPerk("specialty_fastreload");
}

//---------------------------------------------------------------------------- Medic

revive_pulse()
{
	list = players_near(self.origin, 400);
	for(i = 0; i < list.size; i++)
	{
		list[i] heal(60);
		btd_lobby\_common::fx_pulse(level.btd_fx_shock, list[i].origin + (0, 0, 40));
		if(list[i] != self)
			list[i] iPrintLn("^2" + self.name + " ^7pulsed you with +60 health");
	}
	fx_ring(self.origin, 400, 24);
	self iPrintLn("^2Revive Pulse: ^7healed " + list.size + " player(s)");
	return true;
}

antidote_aura()
{
	list = players_near(self.origin, 320);
	for(i = 0; i < list.size; i++)
	{
		list[i].btd_antidote_until = getTime() + 10000;
		list[i] thread aura(10, 40);
		if(list[i] != self)
			list[i] iPrintLn("^2" + self.name + " ^7protects you: 30% less damage for 10 s");
	}
	self iPrintLnBold("^2Antidote Aura! ^7Allies take 30% less damage for 10 s");
	return true;
}

overheal()
{
	list = players_near(self.origin, 400);
	for(i = 0; i < list.size; i++)
	{
		list[i].btd_shield = 50;
		list[i].btd_shield_until = getTime() + 20000;
		list[i] thread aura(20, 50);
		if(list[i] != self)
			list[i] iPrintLn("^2" + self.name + " ^7gave you a 50 point shield for 20 s");
	}
	self iPrintLnBold("^2Overheal! ^7+50 shield for allies for 20 s");
	return true;
}

//---------------------------------------------------------------------------- Scout

smoke_bomb()
{
	self thread smoke_think(self.origin);
	self iPrintLnBold("^7Smoke Bomb! Zombies lose their target");
	return true;
}

smoke_think(center)
{
	for(t = 0; t < 16; t++)	// 8 s
	{
		if(t % 2 == 0)
		{
			fx_ring(center, 240, 14);
			btd_lobby\_common::fx_pulse(level.btd_fx_blink, center + (0, 0, 20));
		}
		list = zombies_near(center, 240, false);
		for(i = 0; i < list.size; i++)
			list[i].btd_blind_until = getTime() + 1000;
		wait 0.5;
	}
}

grappling_dash()
{
	view = self getPlayerAngles();
	forward = anglesToForward((0, view[1], 0));
	moved = 0;
	for(i = 0; i < 8; i++)	// 8 x 60 = 12 m
	{
		pos = self.origin;
		ahead = pos + forward * 60;
		wall = bulletTrace(pos + (0, 0, 30), ahead + (0, 0, 30), false, self);
		if(wall["fraction"] < 1)
			break;
		ground = bulletTrace(ahead + (0, 0, 40), ahead - (0, 0, 80), false, self);
		if(ground["fraction"] >= 1)
			break;
		self setOrigin(ground["position"]);
		btd_lobby\_common::fx_pulse(level.btd_fx_shock, pos + (0, 0, 20));
		moved++;
		wait 0.03;
	}
	if(!moved)
	{
		self iPrintLn("No room to dash");
		return false;
	}
	return true;
}

currency_surge()
{
	self.btd_surge_until = getTime() + 15000;
	self thread aura(15, 40);
	self iPrintLnBold("^3Currency Surge! ^7+50% currency per kill for 15 s");
	return true;
}

//---------------------------------------------------------------------------- Assassin

shadow_strike()
{
	zom = self aim_zombie(1500);
	if(!isDefined(zom))
	{
		list = zombies_near(self.origin + (0, 0, 40), 600, true);
		best = 99999;
		for(i = 0; i < list.size; i++)
		{
			d = distance(list[i].origin, self.origin);
			if(d < best)
			{
				best = d;
				zom = list[i];
			}
		}
	}
	if(!isDefined(zom))
	{
		self iPrintLn("No zombie in range");
		return false;
	}

	behind = zom.origin - anglesToForward((0, zom.angles[1], 0)) * 60;
	ground = bulletTrace(behind + (0, 0, 40), behind - (0, 0, 80), false, self);
	if(ground["fraction"] < 1)
		behind = ground["position"];
	btd_lobby\_common::fx_pulse(level.btd_fx_shock, self.origin + (0, 0, 30));
	self setOrigin(behind);
	face = vectorToAngles(zom.origin - behind);
	self setPlayerAngles((0, face[1], 0));
	btd_lobby\_common::fx_pulse(level.btd_fx_shock, behind + (0, 0, 30));

	self.btd_strike_until = getTime() + 4000;
	damage_zombie(zom, 100, self, "MOD_MELEE");	// x3 with the strike running
	self iPrintLnBold("^5Shadow Strike! ^7Knife does triple damage for 4 s");
	return true;
}

poison_blades()
{
	self.btd_poison_until = getTime() + 8000;
	self thread aura(8, 40);
	self iPrintLnBold("^2Poison Blades! ^7Knife hits poison for 8 s");
	return true;
}

// Called from bonus_damage on the zombie: 25 damage per second for 5 s after a poisoned knife hit.
poison_zombie(owner)
{
	self.btd_poison_end = getTime() + 5000;
	if(isDefined(self.btd_poisoned))
		return;
	self.btd_poisoned = true;
	self endon("death");
	while(getTime() < self.btd_poison_end)
	{
		wait 1;
		if(!isDefined(owner))
			break;
		btd_lobby\_common::fx_pulse(level.btd_fx_blink, self.origin + (0, 0, 50));
		damage_zombie(self, 25, owner, "MOD_BTD_POISON");
	}
	self.btd_poisoned = undefined;
}

death_mark()
{
	zom = self aim_zombie(2500);
	if(!isDefined(zom))
	{
		self iPrintLn("Aim at a zombie to mark it");
		return false;
	}
	zom thread deathmark_watch(self);
	zom thread deathmark_think();
	self iPrintLn("^1Death Mark: ^7the zombie explodes when it dies");
	return true;
}

deathmark_think()
{
	self endon("death");
	end = getTime() + 15000;
	while(getTime() < end)
	{
		self.btd_last_origin = self.origin;
		btd_lobby\_common::fx_pulse(level.btd_fx_blink, self.origin + (0, 0, 70));
		wait 0.5;
	}
	self notify("btd_mark_gone");
}

deathmark_watch(owner)
{
	self endon("btd_mark_gone");
	self.btd_last_origin = self.origin;
	self waittill("death");
	if(isDefined(owner) && isDefined(self.btd_last_origin))
		blast(self.btd_last_origin, 240, 300, owner, "MOD_EXPLOSIVE");
}

//---------------------------------------------------------------------------- Sniper

ghillie_cloak()
{
	self thread ghillie_think();
	self iPrintLnBold("^2Ghillie Cloak! ^7Stand still and zombies ignore you");
	return true;
}

ghillie_think()
{
	self endon("disconnect");
	self endon("death");
	last = self.origin;
	for(t = 0; t < 60; t++)	// 15 s
	{
		if(distance(self.origin, last) > 8)
			self.btd_cloak = undefined;
		else
			self.btd_cloak = true;
		last = self.origin;
		wait 0.25;
	}
	self.btd_cloak = undefined;
	self iPrintLn("^5The cloak wears off");
}

piercing_round()
{
	self.btd_pierce_until = getTime() + 30000;
	self thread pierce_watch();
	self iPrintLnBold("^1Piercing Round! ^7Your next shot goes through 5 zombies");
	return true;
}

pierce_watch()
{
	self endon("disconnect");
	self endon("death");
	while(running(self.btd_pierce_until))
	{
		self waittill("weapon_fired");
		if(!running(self.btd_pierce_until))
			return;
		self.btd_pierce_until = 0;
		self pierce_shot();
		return;
	}
}

// The first zombie takes the normal bullet; the ones behind it get 250 each.
pierce_shot()
{
	fwd = anglesToForward(self getPlayerAngles());
	start = self getEye();
	pos = start;
	ignore = self;
	hits = 0;
	for(n = 0; n < 8 && hits < 5; n++)
	{
		trace = bulletTrace(pos, pos + fwd * 3000, true, ignore);
		ent = trace["entity"];
		if(!isDefined(ent) || !isDefined(ent.targetname) || ent.targetname != "zom")
			break;
		hits++;
		if(hits > 1)
			damage_zombie(ent, 250, self, "MOD_BTD_PIERCE");
		btd_lobby\_common::fx_pulse(level.btd_fx_shock, ent.origin + (0, 0, 50));
		ignore = ent;
		pos = trace["position"] + fwd * 5;
	}
	fx_line(start + fwd * 40, pos);
}

spotter_drone()
{
	list = zombies_near(self.origin, 1600, false);
	if(!list.size)
	{
		self iPrintLn("No zombies in range");
		return false;
	}
	for(i = 0; i < list.size; i++)
		list[i].btd_spot_until = getTime() + 12000;
	self thread spotter_fx();
	self iPrintLnBold("^3Spotter Drone: ^7" + list.size + " zombie(s) marked, +20% damage");
	return true;
}

spotter_fx()
{
	self endon("disconnect");
	for(t = 0; t < 12; t++)
	{
		list = zombies_near(self.origin, 2000, false);
		for(i = 0; i < list.size; i++)
		{
			if(running(list[i].btd_spot_until))
				btd_lobby\_common::fx_pulse(level.btd_fx_blink, list[i].origin + (0, 0, 80));
		}
		wait 1;
	}
}

//---------------------------------------------------------------------------- Zombies vs placed structures

// Turrets, wards and tesla coils can be chewed down: every zombie within `reach` units takes 30 HP per
// second off the structure. At 0 it gets the same done-notify as when its timer runs out, so each
// type's own cleanup deletes it (and clears the owner's slot).
struct_register(hp, reach, done_notify, msg)
{
	self endon(done_notify);
	self.btd_hp = hp;
	while(isDefined(self) && self.btd_hp > 0)
	{
		wait 0.5;
		near = zombies_near(self.origin, reach, false);
		self.btd_hp -= near.size * 15;	// 30 per second per zombie
	}
	if(isDefined(self.owner))
		self.owner iPrintLnBold("^1" + msg);
	btd_lobby\_common::fx_pulse(level.btd_fx_shock, self.origin + (0, 0, 20));
	self notify(done_notify);
}

//---------------------------------------------------------------------------- Engineer

barricade_wall()
{
	spot = self place_spot(110);
	if(!isDefined(spot))
	{
		self iPrintLn("No room for the wall here");
		return false;
	}
	if(isDefined(self.btd_barricade))
		self.btd_barricade.btd_done = true;

	yaw = self.angles[1];
	right = anglesToRight((0, yaw, 0));
	wall = spawnStruct();
	wall.parts = [];
	for(i = -1; i <= 1; i++)
	{
		part = spawn("script_model", spot + right * (i * 60) + (0, 0, 2));
		part.angles = (0, yaw, 0);
		part setModel(level.btd_crate_model);
		wall.parts[wall.parts.size] = part;
	}
	wall.center = spot;
	wall.fwd = anglesToForward((0, yaw, 0));
	wall.right = right;
	self.btd_barricade = wall;
	wall thread barricade_think(self);
	self iPrintLnBold("^2Barricade Wall! ^7500 HP, holds zombies for 45 s");
	return true;
}

// Zombies are moved by script (PeZBOT sets self.origin directly), so brush/model collision never stops them
// and they simply walked through the wall. The wall is therefore enforced here every server frame: a zombie
// that would end up inside the wall's slab (or on the far side of it) is put back on the side it came from.
// Zombies near it are also slowed and lose their target, and chewing on it costs the wall HP.
barricade_think(owner)
{
	hp = 500;
	end = getTime() + 45000;
	half_w = 100;	// 3 crates of 60 units, plus a little margin for the zombie's own width
	half_t = 32;	// slab thickness each side of the wall plane; must exceed one zombie step (btd_zomspeed max 10, bosses faster)
	tick = 0;
	while(getTime() < end && hp > 0 && !isDefined(self.btd_done))
	{
		list = zombies_near(self.center, 220, false);
		for(i = 0; i < list.size; i++)
		{
			z = list[i];
			rel = z.origin - self.center;
			d = vectorDot(rel, self.fwd);
			l = vectorDot(rel, self.right);
			if(abs(l) > half_w || abs(d) > 200)
			{
				z.btd_wall_side = undefined;	// not in front of the wall: forget which side it was on
				continue;
			}
			if(abs(d) > half_t)
			{
				// clearly on one side: remember it
				if(d > 0)
					z.btd_wall_side = 1;
				else
					z.btd_wall_side = -1;
			}
			else if(isDefined(z.btd_wall_side))
			{
				// inside the slab: push back out on the remembered side
				nd = z.btd_wall_side * half_t;
				z.origin = self.center + self.right * l + self.fwd * nd + (0, 0, z.origin[2] - self.center[2]);
			}
			else
			{
				// spawned or teleported into the slab: push out on the nearer side
				if(d >= 0)
					z.btd_wall_side = 1;
				else
					z.btd_wall_side = -1;
				nd = z.btd_wall_side * half_t;
				z.origin = self.center + self.right * l + self.fwd * nd + (0, 0, z.origin[2] - self.center[2]);
			}

			if(tick % 5 == 0 && distance(z.origin, self.center) < 130)
			{
				z slow_by(0.6, 0.25);
				z.btd_blind_until = getTime() + 600;
				hp -= 7.5;
			}
		}
		tick++;
		wait 0.05;
	}
	for(i = 0; i < self.parts.size; i++)
	{
		btd_lobby\_common::fx_pulse(level.btd_fx_shock, self.parts[i].origin + (0, 0, 20));
		self.parts[i] delete();
	}
	if(isDefined(owner) && isDefined(owner.btd_barricade) && owner.btd_barricade == self)
		owner.btd_barricade = undefined;
}

tesla_coil()
{
	spot = self place_spot(60);
	if(!isDefined(spot))
	{
		self iPrintLn("No room for the coil here");
		return false;
	}
	if(isDefined(self.btd_tesla))
		self.btd_tesla notify("btd_tesla_done");

	coil = spawn("script_model", spot + (0, 0, 2));
	coil.angles = (0, self.angles[1], 0);
	coil.owner = self;
	coil setModel(level.btd_crate_model);
	self.btd_tesla = coil;
	coil thread tesla_think(self);
	coil thread struct_register(250, 70, "btd_tesla_done", "Your tesla coil was destroyed by zombies");
	self iPrintLnBold("^5Tesla Coil placed! ^740 damage per second within 8 m for 40 s");
	return true;
}

tesla_think(owner)
{
	self endon("btd_tesla_done");
	self thread tesla_lifetime(owner);
	self thread tesla_cleanup(owner);
	top = self.origin + (0, 0, 60);
	while(1)
	{
		wait 1;
		if(emp_on())
			continue;
		btd_lobby\_common::fx_pulse(level.btd_fx_blink, top);
		list = zombies_near(top, 320, true);
		for(i = 0; i < list.size && i < 8; i++)
		{
			fx_line(top, list[i].origin + (0, 0, 40));
			list[i] slow_by(1.5, 0.6);
			damage_zombie(list[i], 40, owner, "MOD_BTD_SHOCK");
		}
	}
}

tesla_lifetime(owner)
{
	self endon("btd_tesla_done");
	wait 40;
	self notify("btd_tesla_done");
}

// Own cleanup thread: a notify from tesla_think's endon would otherwise leave the model behind.
tesla_cleanup(owner)
{
	self waittill("btd_tesla_done");
	if(isDefined(owner) && isDefined(owner.btd_tesla) && owner.btd_tesla == self)
		owner.btd_tesla = undefined;
	self delete();
}

emp_pulse()
{
	list = zombies_near(self.origin, 400, false);
	if(!list.size)
	{
		self iPrintLn("No zombies in range");
		return false;
	}
	for(i = 0; i < list.size; i++)
		list[i] stun_zombie(4);
	fx_ring(self.origin, 400, 24);
	fx_ring(self.origin, 200, 12);
	earthquake(0.4, 0.8, self.origin, 500);
	self iPrintLnBold("^5EMP Pulse! ^7" + list.size + " zombie(s) stunned for 4 s");
	return true;
}

//---------------------------------------------------------------------------- Demolisher

cluster_mine()
{
	spot = self place_spot(50);
	if(!isDefined(spot))
	{
		self iPrintLn("No room for the mine here");
		return false;
	}
	if(isDefined(self.btd_mine))
		self.btd_mine notify("btd_mine_done");

	mine = spawn("script_model", spot + (0, 0, 2));
	mine.angles = (0, self.angles[1], 0);
	mine setModel(level.btd_crate_model);
	self.btd_mine = mine;
	mine thread mine_think(self);
	self iPrintLnBold("^1Cluster Mine armed! ^7400 damage within 5 m");
	return true;
}

mine_think(owner)
{
	self thread mine_cleanup(owner);
	self endon("btd_mine_done");
	end = getTime() + 120000;
	n = 0;
	while(getTime() < end)
	{
		wait 0.2;
		n++;
		if(n % 5 == 0)
			btd_lobby\_common::fx_pulse(level.btd_fx_blink, self.origin + (0, 0, 20));
		near = zombies_near(self.origin, 120, false);
		if(near.size)
		{
			if(isDefined(owner))
				blast(self.origin, 200, 400, owner, "MOD_EXPLOSIVE");
			break;
		}
	}
	self notify("btd_mine_done");
}

mine_cleanup(owner)
{
	self waittill("btd_mine_done");
	if(isDefined(owner) && isDefined(owner.btd_mine) && owner.btd_mine == self)
		owner.btd_mine = undefined;
	self delete();
}

carpet_bomb()
{
	forward = anglesToForward((0, self.angles[1], 0));
	spots = [];
	for(i = 0; i < 8; i++)
	{
		pos = self.origin + forward * (200 + i * 150);
		ground = bulletTrace(pos + (0, 0, 200), pos - (0, 0, 300), false, self);
		if(ground["fraction"] < 1)
			pos = ground["position"];
		spots[spots.size] = pos;
	}
	self thread carpet_blasts(spots);
	self iPrintLnBold("^1Carpet Bomb incoming!");
	return true;
}

carpet_blasts(spots)
{
	self endon("disconnect");
	wait 1;
	for(i = 0; i < spots.size; i++)
	{
		blast(spots[i], 200, 200, self, "MOD_EXPLOSIVE");
		wait 0.375;
	}
}

shockwave_slam()
{
	list = zombies_near(self.origin, 320, false);
	if(!list.size)
	{
		self iPrintLn("No zombies in range");
		return false;
	}
	playFx(level.btd_fx_blast, self.origin);
	fx_ring(self.origin, 320, 24);
	earthquake(0.7, 1, self.origin, 600);
	for(i = 0; i < list.size; i++)
	{
		dir = vectorNormalize((list[i].origin - self.origin) * (1, 1, 0));
		damage_zombie(list[i], 150, self, "MOD_EXPLOSIVE");
		if(isDefined(list[i]) && list[i].health > 0)
		{
			list[i] stun_zombie(1.5);
			list[i] thread knock_zombie(dir);
		}
	}
	self iPrintLnBold("^1Shockwave Slam!");
	return true;
}

// Pushes a zombie 160 units away from the blast in four steps, stopping at walls.
knock_zombie(dir)
{
	self endon("death");
	for(i = 0; i < 4; i++)
	{
		p = self.origin + dir * 40;
		tr = bulletTrace(self.origin + (0, 0, 30), p + (0, 0, 30), false, self);
		if(tr["fraction"] < 1)
			break;
		self.origin = p;
		wait 0.05;
	}
}

//---------------------------------------------------------------------------- Tank

ground_slam()
{
	list = zombies_near(self.origin, 280, false);
	if(!list.size)
	{
		self iPrintLn("No zombies in range");
		return false;
	}
	playFx(level.btd_fx_blast, self.origin);
	fx_ring(self.origin, 280, 20);
	earthquake(0.7, 1, self.origin, 500);
	for(i = 0; i < list.size; i++)
	{
		list[i] stun_zombie(3);
		damage_zombie(list[i], 100, self, "MOD_BTD_SLAM");
	}
	self iPrintLnBold("^3Ground Slam! ^7" + list.size + " zombie(s) stunned");
	return true;
}

fortress_mode()
{
	self thread fortress_timer();
	return true;
}

fortress_timer()
{
	self endon("disconnect");
	self endon("death");
	self.btd_fortress = true;
	self update_speed();
	self thread aura(8, 60);
	self iPrintLnBold("^3Fortress Mode! ^7You can't move, 70% less damage for 8 s");
	wait 8;
	self.btd_fortress = undefined;
	self update_speed();
}

reflect_shield()
{
	self.btd_reflect_until = getTime() + 6000;
	self thread aura(6, 50);
	self iPrintLnBold("^3Reflect Shield! ^7Zombies take 40% of what they deal for 6 s");
	return true;
}

//---------------------------------------------------------------------------- Gunner

ammo_belt()
{
	self thread belt_think(6);
	self iPrintLnBold("^3Ammo Belt! ^7Endless magazine for 6 s");
	return true;
}

belt_think(seconds)
{
	self endon("disconnect");
	self endon("death");
	end = getTime() + int(seconds * 1000);
	while(getTime() < end)
	{
		w = self getCurrentWeapon();
		if(isDefined(w) && w != "none")
			self setWeaponAmmoClip(w, weaponClipSize(w));
		wait 0.1;
	}
}

suppression_zone()
{
	center = self aim_point(1500);
	self thread zone_think(center);
	self iPrintLnBold("^3Suppression Zone! ^7Zombies inside move 40% slower for 10 s");
	return true;
}

zone_think(center)
{
	for(t = 0; t < 20; t++)	// 10 s
	{
		if(t % 2 == 0)
			fx_ring(center, 320, 16);
		list = zombies_near(center, 320, false);
		for(i = 0; i < list.size; i++)
			list[i] slow_by(0.8, 0.6);
		wait 0.5;
	}
}

minigun_burst()
{
	self thread minigun_timer();
	return true;
}

minigun_timer()
{
	self endon("disconnect");
	self endon("death");
	self.btd_minigun_until = getTime() + 10000;
	had = self hasPerk("specialty_rof");
	if(!had)
		self setPerk("specialty_rof");
	self thread belt_think(10);
	self thread aura(10, 40);
	self iPrintLnBold("^1Minigun Burst! ^7Faster fire, endless ammo, double damage for 10 s");
	wait 10;
	if(!had)
		self unsetPerk("specialty_rof");
}

//---------------------------------------------------------------------------- Shock

chain_lightning()
{
	list = zombies_near(self.origin + (0, 0, 40), 800, true);
	cur = undefined;
	best = 99999;
	for(i = 0; i < list.size; i++)
	{
		d = distance(list[i].origin, self.origin);
		if(d < best)
		{
			best = d;
			cur = list[i];
		}
	}
	if(!isDefined(cur))
	{
		self iPrintLn("No zombies in range");
		return false;
	}

	hit = [];
	prev = self getEye();
	for(n = 0; n < 6 && isDefined(cur); n++)
	{
		tip = cur.origin + (0, 0, 40);
		fx_line(prev, tip);
		cur slow_by(2, 0.5);
		damage_zombie(cur, 120, self, "MOD_BTD_SHOCK");
		hit[hit.size] = cur;
		prev = tip;

		// next one: the nearest unhit zombie within 7 m of this one
		pick = undefined;
		best = 280;
		near = zombies_near(tip, 280, false);
		for(i = 0; i < near.size; i++)
		{
			seen = false;
			for(j = 0; j < hit.size; j++)
			{
				if(hit[j] == near[i])
					seen = true;
			}
			if(seen)
				continue;
			d = distance(near[i].origin + (0, 0, 40), tip);
			if(d < best)
			{
				best = d;
				pick = near[i];
			}
		}
		cur = pick;
	}
	earthquake(0.3, 0.5, self.origin, 400);
	self iPrintLn("^5Chain Lightning ^7hit " + hit.size + " zombie(s)");
	return true;
}

stun_grenade()
{
	target = self aim_point(1600);
	list = zombies_near(target, 320, false);
	fx_ring(target, 320, 20);
	playFx(level.btd_fx_blast, target);
	thread playsound_at(target, "artillery_impact");
	if(!list.size)
	{
		self iPrintLn("^5Stun Grenade ^7hit nothing");
		return true;
	}
	for(i = 0; i < list.size; i++)
		list[i] stun_zombie(4);
	self iPrintLn("^5Stun Grenade ^7stunned " + list.size + " zombie(s)");
	return true;
}

storm_field()
{
	self thread storm_think();
	self iPrintLnBold("^5Storm Field! ^730 damage per second within 6 m for 12 s");
	return true;
}

storm_think()
{
	self endon("disconnect");
	self endon("death");
	for(t = 0; t < 12; t++)
	{
		fx_ring(self.origin, 240, 14);
		list = zombies_near(self.origin + (0, 0, 40), 240, false);
		for(i = 0; i < list.size; i++)
		{
			fx_line(self.origin + (0, 0, 60), list[i].origin + (0, 0, 40));
			damage_zombie(list[i], 30, self, "MOD_BTD_SHOCK");
		}
		wait 1;
	}
}

//================================================================================================
// Steampunk Flamethrower (custom weapon flamethrower_mp). The weapon file's bullet does 3 damage;
// the real damage is the flame: every 0.1 s while firing, a cone 7.5 m ahead takes 30 damage and
// is set on fire (25 damage per second for 4 s). Stock effect fire/jet_afterburner at the muzzle.
//================================================================================================

flame_watch()
{
	self endon("disconnect");
	self endon("death");
	if(!isDefined(level.btd_fx_flame))
		return;
	next_tick = 0;
	while(1)
	{
		self waittill("weapon_fired");
		if(self getCurrentWeapon() != "flamethrower_mp")
			continue;
		now = getTime();
		if(now < next_tick)
			continue;
		next_tick = now + 100;
		self flame_burst();
	}
}

// Back to the stock tracer look (also when dying or leaving with a special weapon in hand).
tracer_reset()
{
	self endon("disconnect");
	self waittill("death");
	self tracer_apply(0.2, 160, 4, 7500);
}

tracer_apply(chance, length, width, speed)
{
	self setClientDvar("cg_tracerchance", chance);
	self setClientDvar("cg_tracerlength", length);
	self setClientDvar("cg_tracerwidth", width);
	self setClientDvar("cg_tracerspeed", speed);
}

// CoD4 has one tracer material, so a weapon can only change how often a tracer shows and its length, width and speed.
// Each weapon gets the look that suits it: heavy rounds are short and slow, energy bolts long and fast, snipers streak.
// The client draws tracers, so this is set on the player when the weapon in hand changes. Profiles: chance, length, width, speed.
tracer_profile(w)
{
	p = [];
	switch(w)
	{
		case "flamethrower_mp":			p = tracer_p(0, 160, 4, 7500); break;	// no bullets to see
		case "scrapcannon_mp":
		case "voltaicshotgun_mp":
		case "juggernautdoublebarrel_mp":
		case "breacherautoshotgun_mp":
		case "winchester1200_mp":
		case "winchester1200_grip_mp":
		case "winchester1200_reflex_mp":
		case "m1014_mp":
		case "m1014_grip_mp":
		case "m1014_reflex_mp":			p = tracer_p(0.06, 70, 3, 6000); break;	// pellets, not a streak per pellet
		case "nailgunpro_mp":
		case "rivetgun_mp":			p = tracer_p(0.5, 45, 3, 4000); break;	// short slow nails and rivets
		case "boltthrower_mp":
		case "crossbowpistol_mp":		p = tracer_p(1, 130, 5, 3000); break;	// every bolt is seen
		case "pneumaticcarbine_mp":		p = tracer_p(0.35, 90, 3, 5000); break;	// air-driven slugs
		case "gearrifle_mp":
		case "wrenchpistol_mp":			p = tracer_p(0.25, 120, 4, 6500); break;	// heavy mechanical rounds
		case "teslapistol_mp":
		case "stormpistol_mp":
		case "overloadrevolver_mp":
		case "ionsmg_mp":
		case "chainlightninggun_mp":
		case "capacitorrifle_mp":
		case "arccaster_mp":
		case "arcwelderrifle_mp":		p = tracer_p(0.6, 320, 3, 12000); break;	// energy bolts, long and fast
		case "stormbreakerrailgun_mp":		p = tracer_p(1, 700, 4, 20000); break;	// rail slug
		case "longshotamr_mp":
		case "hawkeyedmr_mp":
		case "m40a3_mp":
		case "m40a3_acog_mp":
		case "remington700_mp":
		case "remington700_acog_mp":
		case "barrett_mp":
		case "barrett_acog_mp":
		case "aw50_mp":
		case "aw50_acog_mp":
		case "dragunov_mp":
		case "dragunov_acog_mp":
		case "m21_mp":
		case "m21_acog_mp":			p = tracer_p(0.8, 450, 3, 16000); break;	// sniper streak
		case "gatlingminigun_mp":
		case "saw_mp":
		case "saw_grip_mp":
		case "saw_reflex_mp":
		case "saw_acog_mp":			p = tracer_p(0.25, 220, 4, 9000); break;	// heavy MG, many bullets
		default:				p = tracer_p(0.2, 160, 4, 7500); break;	// stock
	}
	return p;
}

tracer_p(chance, length, width, speed)
{
	p = [];
	p[0] = chance;
	p[1] = length;
	p[2] = width;
	p[3] = speed;
	return p;
}

tracer_watch()
{
	self endon("disconnect");
	self endon("death");
	self thread tracer_reset();
	last = "";
	while(1)
	{
		w = self getCurrentWeapon();
		if(w != last)
		{
			last = w;
			p = tracer_profile(w);
			self tracer_apply(p[0], p[1], p[2], p[3]);
		}
		wait 0.2;
	}
}

flame_burst()
{
	eye = self getEye();
	fwd = anglesToForward(self getPlayerAngles());
	btd_lobby\_common::fx_pulse(level.btd_fx_flame, eye + fwd * 45 - (0, 0, 8), fwd);

	list = zombies_near(eye, 300, false);
	for(i = 0; i < list.size; i++)
	{
		spot = list[i].origin + (0, 0, 40);
		if(vectorDot(vectorNormalize(spot - eye), fwd) < 0.8)
			continue;	// about 37 degrees to each side
		if(!sightTracePassed(eye, spot, false, list[i]))
			continue;
		damage_zombie(list[i], 30, self, "MOD_BTD_FIRE");
		list[i] thread burn_zombie(self);
	}
}

burn_zombie(owner)
{
	self.btd_burn_end = getTime() + 4000;
	if(isDefined(self.btd_burning))
		return;
	self.btd_burning = true;
	self endon("death");
	while(getTime() < self.btd_burn_end)
	{
		wait 0.5;
		if(!isDefined(owner))
			break;
		btd_lobby\_common::fx_pulse(level.btd_fx_flame, self.origin, (0, 0, 1));
		damage_zombie(self, 12, owner, "MOD_BTD_FIRE");
	}
	self.btd_burning = undefined;
}

//================================================================================================
// Hooks used by other files
//================================================================================================

// k3\_zombie.gsc and btd_zombies\_boss.gsc: extra damage on top of iDamage for a hit by a player.
bonus_damage(zom, iDamage, mod, partName)
{
	if(!isPlayer(self))
		return 0;

	pct = 0;
	now = getTime();
	if(isDefined(zom.btd_marked_until) && zom.btd_marked_until > now)
		pct += 100;

	if(isDefined(zom.btd_spot_until) && zom.btd_spot_until > now)
		pct += 20;	// Spotter Drone

	if(getSubStr(mod, 0, 8) == "MOD_BTD_")
		return int(iDamage * pct / 100);	// abilities: only the mark and spotter add to them

	if(isDefined(self.btd_rally_until) && self.btd_rally_until > now)
		pct += 20;
	if(isDefined(self.btd_overdrive_until) && self.btd_overdrive_until > now)
		pct += 100;
	if(isDefined(self.btd_minigun_until) && self.btd_minigun_until > now)
		pct += 100;

	pct += self btd_lobby\_training::hit_bonus_pct();	// Training: Firepower, Critical Strike

	slowed = (isDefined(zom.btd_slow_until) && zom.btd_slow_until > now);
	if(slowed && self has("conductor"))
		pct += 15;

	cat = "";
	w = btd_menus\buy_menu\_shop::find_weapon(self getCurrentWeapon());
	if(isDefined(w))
		cat = w.category;
	explosive = maps\mp\gametypes\_class::isExplosiveDamage(mod);
	headshot = (isDefined(partName) && partName == "tag_head");

	if(mod == "MOD_MELEE")
	{
		if(self has("coldsteel"))
			pct += 30;
		if(isDefined(self.btd_strike_until) && self.btd_strike_until > now)
			pct += 200;	// Shadow Strike: knife x3
		if(isDefined(self.btd_poison_until) && self.btd_poison_until > now)
			zom thread poison_zombie(self);	// Poison Blades
	}
	else if(explosive)
	{
		if(self has("blastexpert"))
			pct += 40;
	}
	else
	{
		if(cat == "assault" && self has("marksman"))
			pct += 10;
		if(cat == "pistol" && self has("coldsteel"))
			pct += 30;
		if(cat == "sniper" && self has("heavyrounds"))
			pct += 25;
		if(cat == "sniper" && headshot && self has("deadeye"))
			pct += 50;
		if(cat == "lmg" && self has("heavyhands"))
			pct += 15;
		if(self has("static") && maps\mp\gametypes\_class::isPrimaryDamage(mod))
			zom slow_zombie(2);
	}

	return int(iDamage * pct / 100);
}

// Callback_PlayerDamage: damage a player takes after the defensive abilities. attacker is the zombie
// when it was a zombie hit.
incoming_damage(iDamage, attacker)
{
	now = getTime();
	zombie = (isDefined(attacker) && isDefined(attacker.targetname) && attacker.targetname == "zom");

	if(isDefined(self.btd_immortal_until) && self.btd_immortal_until > now)
		return 0;	// Adrenaline Rush
	if(self btd_lobby\_prestige_items::try_second_wind(iDamage))
		return 0;	// Prestige 2: Second Wind
	if(zombie && isDefined(attacker.btd_stun_until) && attacker.btd_stun_until > now)
		return 0;	// stunned zombies can't hit
	if(zombie && self btd_lobby\_universal::dash_safe())
		return 0;	// Dash: no zombie contact damage

	pct = 100;
	if(self has("plating"))
		pct = pct * 80 / 100;
	if(isDefined(self.btd_taunt_until) && self.btd_taunt_until > now)
		pct = pct * 40 / 100;
	if(isDefined(self.btd_antidote_until) && self.btd_antidote_until > now)
		pct = pct * 70 / 100;
	if(isDefined(self.btd_fortress))
		pct = pct * 30 / 100;
	pct = pct * self btd_lobby\_training::resist_mult_pct() / 100;	// Training: Toughness
	pct = pct * self btd_lobby\_universal::fortify_pct() / 100;	// Fortify
	if(pct < 100)
	{
		iDamage = int(iDamage * pct / 100);
		if(iDamage < 1)
			iDamage = 1;
	}

	self btd_lobby\_universal::wind_check(iDamage);	// Second Wind: shield and health, once per wave

	if(zombie && isDefined(self.btd_reflect_until) && self.btd_reflect_until > now)
		damage_zombie(attacker, iDamage * 0.4, self, "MOD_BTD_REFLECT");	// Reflect Shield

	if(isDefined(self.btd_shield) && self.btd_shield > 0 && isDefined(self.btd_shield_until) && self.btd_shield_until > now)
	{
		absorbed = iDamage;
		if(absorbed > self.btd_shield)
			absorbed = self.btd_shield;
		self.btd_shield -= absorbed;
		iDamage -= absorbed;	// Overheal
	}
	return iDamage;
}

// btd_lobby\_progress::earn_kill_currency: percent of the kill currency (Scavenger +20%).
currency_pct()
{
	pct = 100;
	if(self has("scavenger"))
		pct += 20;
	if(isDefined(self.btd_surge_until) && self.btd_surge_until > getTime())
		pct += 50;	// Currency Surge
	if(isDefined(self.btd_gold_until) && self.btd_gold_until > getTime())
		pct += 200;	// Prestige 4: Gold Rush (triple)
	if(self btd_lobby\_prestige_items::dawn_bearer())
		pct += 10;	// Prestige 10
	return pct;
}

// btd_lobby\_lobby.gsc: upgrade bench price after Thrifty.
upgrade_price(price)
{
	if(self has("thrifty"))
		return int(price * 80 / 100);
	return price;
}

// PeZBOT target choice: how much nearer or further this player counts (1 = normal). 0 = ignore.
target_weight()
{
	if(isDefined(self.btd_invisible) || isDefined(self.btd_cloak))
		return 0;
	if(isDefined(self.btd_taunt))
		return 0.05;
	if(self has("shadow"))
		return 3;
	return 1;
}

clamp_angle(a)
{
	while(a > 180)
		a -= 360;
	while(a < -180)
		a += 360;
	return a;
}
