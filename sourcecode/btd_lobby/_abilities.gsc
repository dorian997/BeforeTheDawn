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
	level.btd_turret_tiers = [];
	custom = (getDvar("btd_custom_weapons") != "0");
	//         unlock  models                   height  muzzle (fwd, up)  damage  life  shot gap  range  name
	add_turret(10, "btd_sentry",  custom, 16.4, 25.5, 14.3, 20, 30, 0.15, 1200, "Sentry Turret");
	add_turret(30, "btd_sentry2", custom, 23.0, 15.8, 11.2, 35, 40, 0.12, 1400, "Sentry Turret Mk II");
	add_turret(70, "btd_sentry3", custom, 22.8, 25.0, 15.2, 55, 50, 0.09, 1600, "Heavy Sentry");
	level.btd_crate_model = "com_bomb_objective";
	precacheModel(level.btd_crate_model);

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

	precacheString(&"READY");

	define_abilities();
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

	add("medic", "regen", "Regeneration", "passive", 0, 1, 0, "Heal 2 health per second");
	add("medic", "medkit", "Medkit", "active", 1, 5, 40, "Heals you and allies nearby to full");
	// Each ward and turret tier is a spell of its own: own unlock level, own cooldown, own stats
	// (add_ward / add_turret below, in the same order). Key 6 / key 5 default to the strongest one
	// the player has unlocked; the Abilities menu can bind any other to a key.
	add("medic", "ward1", "Healing Ward", "active", 2, 10, 240, "Ward that heals everyone near it: 4 health per second, 6 m, stays 2 min");
	add("medic", "ward2", "Healing Ward Mk II", "active", 2, 30, 300, "Bigger ward: 8 health per second, 9 m, stays 1.5 min");
	add("medic", "ward3", "Healing Beacon", "active", 2, 70, 480, "Largest ward: 15 health per second, 11 m, stays 1 min");
	add("medic", "fieldcare", "Field Care", "passive", 0, 15, 0, "Allies near you heal 2 health per second");

	add("scout", "lightfeet", "Light Feet", "passive", 0, 1, 0, "Move 12% faster");
	add("scout", "sprint", "Sprint", "active", 1, 5, 35, "Move 50% faster for 6 s");
	add("scout", "scavenger", "Scavenger", "passive", 0, 15, 0, "+20% currency per kill");

	add("assassin", "coldsteel", "Cold Steel", "passive", 0, 1, 0, "+30% damage with pistols and the knife");
	add("assassin", "vanish", "Vanish", "active", 1, 5, 45, "Zombies lose you for 5 s");
	add("assassin", "shadow", "Shadow", "passive", 0, 15, 0, "Zombies go for other players first");

	add("sniper", "deadeye", "Deadeye", "passive", 0, 1, 0, "+50% headshot damage with sniper rifles");
	add("sniper", "mark", "Marked Target", "active", 1, 5, 30, "The zombie you aim at takes double damage for 10 s");
	add("sniper", "heavyrounds", "Heavy Rounds", "passive", 0, 15, 0, "+25% damage with sniper rifles");

	add("engineer", "thrifty", "Thrifty", "passive", 0, 1, 0, "Upgrades at the bench cost 20% less");
	add("engineer", "turret1", "Sentry Turret", "active", 1, 10, 240, "Turret that shoots zombies: 20 damage, 30 s");
	add("engineer", "turret2", "Sentry Turret Mk II", "active", 1, 30, 300, "Stronger turret: 35 damage, faster, 40 s");
	add("engineer", "turret3", "Heavy Sentry", "active", 1, 70, 480, "Heavy turret with miniguns: 55 damage, fastest, 50 s");
	add("engineer", "ammodrop", "Ammo Drop", "active", 2, 5, 45, "Drops an ammo crate that refills everyone");
	add("engineer", "overclock", "Overclock", "passive", 0, 15, 0, "Turret deals 50% more damage and lasts 15 s longer");

	add("demolisher", "blastexpert", "Blast Expert", "passive", 0, 1, 0, "+40% explosive damage");
	add("demolisher", "airstrike", "Airstrike", "active", 1, 5, 60, "Three blasts where you aim");
	add("demolisher", "resupply", "Resupply", "passive", 0, 15, 0, "Grenades refill every 45 s");

	add("tank", "thickskin", "Thick Skin", "passive", 0, 1, 0, "+50% max health");
	add("tank", "taunt", "Taunt", "active", 1, 5, 45, "Zombies go for you and you take 60% less damage for 8 s");
	add("tank", "plating", "Plating", "passive", 0, 15, 0, "Take 20% less damage");

	add("gunner", "heavyhands", "Heavy Hands", "passive", 0, 1, 0, "+15% damage with machine guns");
	add("gunner", "overdrive", "Overdrive", "active", 1, 5, 50, "Double damage for 8 s");
	add("gunner", "beltfeed", "Belt Feed", "passive", 0, 15, 0, "Machine gun ammo refills every 30 s");

	add("shock", "static", "Static", "passive", 0, 1, 0, "Your bullets slow zombies for 2 s");
	add("shock", "lightning", "Chain Lightning", "active", 1, 5, 35, "Shocks up to 6 zombies around you");
	add("shock", "conductor", "Conductor", "passive", 0, 15, 0, "+15% damage to slowed zombies");

	// HUD labels: one literal per ability and key (precacheString needs literals); the line shows
	// the key the ability is bound to.
	level.btd_ability_labels = [];
	label("rally", 1, &"[5] Rally: ");
	label("rally", 2, &"[6] Rally: ");
	label("medkit", 1, &"[5] Medkit: ");
	label("medkit", 2, &"[6] Medkit: ");
	label("ward1", 1, &"[5] Healing Ward: ");
	label("ward1", 2, &"[6] Healing Ward: ");
	label("ward2", 1, &"[5] Healing Ward II: ");
	label("ward2", 2, &"[6] Healing Ward II: ");
	label("ward3", 1, &"[5] Healing Beacon: ");
	label("ward3", 2, &"[6] Healing Beacon: ");
	label("sprint", 1, &"[5] Sprint: ");
	label("sprint", 2, &"[6] Sprint: ");
	label("vanish", 1, &"[5] Vanish: ");
	label("vanish", 2, &"[6] Vanish: ");
	label("mark", 1, &"[5] Marked Target: ");
	label("mark", 2, &"[6] Marked Target: ");
	label("turret1", 1, &"[5] Sentry Turret: ");
	label("turret1", 2, &"[6] Sentry Turret: ");
	label("turret2", 1, &"[5] Sentry Turret II: ");
	label("turret2", 2, &"[6] Sentry Turret II: ");
	label("turret3", 1, &"[5] Heavy Sentry: ");
	label("turret3", 2, &"[6] Heavy Sentry: ");
	label("ammodrop", 1, &"[5] Ammo Drop: ");
	label("ammodrop", 2, &"[6] Ammo Drop: ");
	label("airstrike", 1, &"[5] Airstrike: ");
	label("airstrike", 2, &"[6] Airstrike: ");
	label("taunt", 1, &"[5] Taunt: ");
	label("taunt", 2, &"[6] Taunt: ");
	label("overdrive", 1, &"[5] Overdrive: ");
	label("overdrive", 2, &"[6] Overdrive: ");
	label("lightning", 1, &"[5] Lightning: ");
	label("lightning", 2, &"[6] Lightning: ");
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
	precacheModel(t.base_model);
	precacheModel(t.gun_model);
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
	self create_hud();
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
			// Clicked in the Abilities menu: close it first so the player sees where things are placed.
			if(response.size == 4 && getSubStr(response, 0, 3) == "use")
			{
				actives = self class_actives();
				n = int(getSubStr(response, 3));
				if(n >= 1 && n <= actives.size)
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
	if(self get_class_id() == "")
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

	info = "Level " + lvl + "    Class: " + btd_lobby\_classes::class_name(class_id);
	if(btd_lobby\_common::is_lobby())
		info = info + "    ^3(actives work in matches)";
	self setClientDvar("ui_btd_abm_info", info);

	// Buttons: one per active ability of the class (up to 4), empty when there are fewer.
	actives = self class_actives();
	for(n = 1; n <= 4; n++)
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
	for(i = 0; i < 6; i++)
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
				self giveMaxAmmo(w.weapon);
		}
	}
}

heal(amount)
{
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
	if(isDefined(self.btd_sprinting))
		scale = 1.5;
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
			if(!isDefined(a) || !self has(a.id) || self.sessionstate != "playing" || !isDefined(level.btd_ability_labels[a.id + slot]))
			{
				h.alpha = 0;
				continue;
			}

			if(self.btd_ability_hud_id[slot] != a.id)
			{
				self.btd_ability_hud_id[slot] = a.id;
				h.label = level.btd_ability_labels[a.id + slot];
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
		list[i].health = list[i].maxhealth;
		list[i].btd_rally_until = getTime() + 10000;
		list[i] iPrintLnBold("^2Rally! ^7+20% damage for 10 s");
	}
	return true;
}

medkit()
{
	list = players_near(self.origin, 300);
	for(i = 0; i < list.size; i++)
	{
		list[i].health = list[i].maxhealth;
		if(list[i] != self)
			list[i] iPrintLn("^2" + self.name + " ^7healed you");
	}
	self iPrintLn("^2Medkit: ^7healed " + list.size + " player(s)");
	return true;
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

	if(isDefined(self.btd_turret))
		self.btd_turret notify("btd_turret_done");	// one turret per engineer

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
	self.btd_turret = gun;

	life = t.life;
	dmg = t.dmg;
	if(self has("overclock"))
	{
		life += 15;
		dmg = int(dmg * 1.5);
	}

	gun thread turret_think(self, dmg, t);
	gun thread turret_lifetime(life);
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
	if(isDefined(owner) && isDefined(owner.btd_turret) && owner.btd_turret == self)
	{
		owner.btd_turret = undefined;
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
	ward thread ward_think(self, t);
	self playLocalSound("mouse_click");
	self iPrintLn("^2" + t.name + " placed ^7for " + t.life + " s, heals " + t.heal + " health per second within " + int(t.radius / 40) + " m");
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
		playFx(level.btd_fx_shock, self.origin + (0, 0, 10));
		list = players_near(self.origin, t.radius);
		for(i = 0; i < list.size; i++)
			list[i] heal(t.heal);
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
	crate setModel(level.btd_crate_model);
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
				p giveMaxAmmo(weapons[j]);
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
		playFx(level.btd_fx_shock, list[i].origin + (0, 0, 40));
		list[i] slow_zombie(3);
		damage_zombie(list[i], 250, self, "MOD_BTD_SHOCK");
		count++;
	}
	earthquake(0.3, 0.5, self.origin, 400);
	self iPrintLn("^5Chain Lightning ^7hit " + count + " zombie(s)");
	return true;
}

// Halves a zombie's speed for a few seconds (PeZBOT reads zom.movespeed for each step).
slow_zombie(seconds)
{
	if(!isDefined(self.btd_slow_until) || self.btd_slow_until < getTime())
		self thread slow_timer();
	self.btd_slow_until = getTime() + seconds * 1000;
}

slow_timer()
{
	self endon("death");
	old = self.movespeed;
	base = level.zomspeed;
	if(isDefined(old))
		base = old;
	self.movespeed = base * 0.5;
	while(isDefined(self.btd_slow_until) && self.btd_slow_until > getTime())
		wait 0.2;
	self.movespeed = old;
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

	if(mod == "MOD_BTD_TURRET" || mod == "MOD_BTD_SHOCK")
		return int(iDamage * pct / 100);	// abilities: only the mark adds to them

	if(isDefined(self.btd_rally_until) && self.btd_rally_until > now)
		pct += 20;
	if(isDefined(self.btd_overdrive_until) && self.btd_overdrive_until > now)
		pct += 100;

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

// Callback_PlayerDamage: damage a player takes after Plating and Taunt.
incoming_damage(iDamage)
{
	pct = 100;
	if(self has("plating"))
		pct -= 20;
	if(isDefined(self.btd_taunt_until) && self.btd_taunt_until > getTime())
		pct -= 60;
	if(pct < 100)
	{
		iDamage = int(iDamage * pct / 100);
		if(iDamage < 1)
			iDamage = 1;
	}
	return iDamage;
}

// btd_lobby\_progress::earn_kill_currency: percent of the kill currency (Scavenger +20%).
currency_pct()
{
	if(self has("scavenger"))
		return 120;
	return 100;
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
	if(isDefined(self.btd_invisible))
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
