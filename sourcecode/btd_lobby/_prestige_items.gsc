//================================================================================================
// File Name  : _prestige_items.gsc
// File Info  : Prestige rewards for ranks 2 to 10 (rank 1 is the Hoverboard, _hoverboard.gsc).
//              Bought once at the upgrade bench ("Prestige Items", menu btd_prestige) with currency
//              and a prestige rank; saved in the player file as upg_pi_<id>. Used in matches from the
//              same menu (Abilities menu button, or key 9). One menu, one HUD line and one config
//              string for all of them.
//
//   P2 Second Wind   passive: the first deadly hit of a match leaves you at half health and
//                    unhurtable for 3 s. Once per match.
//   P3 Double Jump   passive: in the air press USE (F) for a second jump. Needs CoD4X setVelocity.
//   P4 Gold Rush     30 s of triple currency per kill.
//   P5 Pet Drone     a drone follows you and shoots the nearest zombie in sight for 60 s.
//   P6 Time Warp     every zombie is slowed to 30% speed for 10 s.
//   P7 Kill Aura     15 s of damage to every zombie within 3 m of you.
//   P8 Class Swap    once per match: opens the class menu, the class you pick is used until the
//                    match ends (the saved class does not change).
//   P9 Orbital Strike  marks the spot you aim at (ground rings for 3 s), then a heavy hit in a
//                    8 m circle. Once per wave.
//   P10 Dawn Bearer  no item: +10 max health, +10% currency per kill and the title "Dawn Bearer"
//                    (when no other title is equipped).
//
// Dvars (cost, cooldown and strength are in the table in define()): btd_pi 0 turns everything off,
// btd_pi_price_<id>, btd_pi_cd_<id>, btd_pi_time_<id>. btd_pi_drone_model = xmodel of the drone
// ("" = placeholder crate), put the Meshy model name there later.
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

setup()
{
	level.btd_pi = createdvar("btd_pi", 1, 0, 1, "int");
	game["menu_btd_prestige"] = "btd_prestige";
	precacheMenu(game["menu_btd_prestige"]);
	precacheString(&"Prestige item: ");	// the only string of the timer HUD
	level.btd_pi_drone_model = createdvar("btd_pi_drone_model", "", 0, 0, "string");
	if(level.btd_pi_drone_model == "")
		level.btd_pi_drone_model = "com_bomb_objective";	// PLACEHOLDER drone model, replace by the Meshy model
	if(!btd_lobby\_common::is_lobby())
		precacheModel(level.btd_pi_drone_model);
	define();
}

// id, prestige rank, name, price, cooldown s (0 = passive / once), duration s, description
define()
{
	level.btd_pi_items = [];
	add_item("secondwind", 2, "Second Wind", 40000, 0, 0, "Survive one deadly hit per match (half health, 3 s unhurtable)");
	add_item("doublejump", 3, "Double Jump", 60000, 0, 0, "In the air press USE (F) to jump again");
	add_item("goldrush", 4, "Gold Rush", 80000, 180, 30, "Triple currency per kill for 30 s");
	add_item("drone", 5, "Pet Drone", 100000, 120, 60, "A drone follows and shoots zombies for 60 s");
	add_item("timewarp", 6, "Time Warp", 120000, 150, 10, "All zombies slowed to 30% for 10 s");
	add_item("killaura", 7, "Kill Aura", 150000, 120, 15, "Damages zombies within 3 m for 15 s");
	add_item("classswap", 8, "Class Swap", 100000, 0, 0, "Once per match: switch class until the match ends");
	add_item("orbital", 9, "Orbital Strike", 250000, 0, 0, "Strike where you aim after 3 s warning, once per wave");
}

add_item(id, prestige, name, price, cd, time, desc)
{
	i = spawnStruct();
	i.id = id;
	i.prestige = prestige;
	i.name = name;
	i.desc = desc;
	i.price = createdvar("btd_pi_price_" + id, price, 0, 100000000, "int");
	i.cd = createdvar("btd_pi_cd_" + id, cd, 0, 3600, "int");
	i.time = createdvar("btd_pi_time_" + id, time, 0, 600, "int");
	level.btd_pi_items[level.btd_pi_items.size] = i;
}

find(id)
{
	for(i = 0; i < level.btd_pi_items.size; i++)
	{
		if(level.btd_pi_items[i].id == id)
			return level.btd_pi_items[i];
	}
	return undefined;
}

owned(id)
{
	if(!level.btd_pi || !isDefined(self.btd_data))
		return false;
	it = find(id);
	if(!isDefined(it))
		return false;
	if(self get_int("upg_pi_" + id) < 1)
		return false;
	return (self btd_lobby\_progress::get_prestige() >= it.prestige);
}

// Prestige 10 bonuses (no item).
dawn_bearer()
{
	return (level.btd_pi && isDefined(self.btd_data) && self btd_lobby\_progress::get_prestige() >= 10);
}

//================================================================================================
// Per player (threaded from _abilities::player_init on lobby and game servers)
//================================================================================================

player_init()
{
	self endon("disconnect");
	self.btd_pi_cd = [];
	self.btd_pi_used = [];
	self.btd_pi_end = 0;
	self thread menu_loop();
	self thread class_menu_loop();
	self thread hud_loop();
	self thread double_jump_loop();
}

menu_loop()
{
	self endon("disconnect");
	while(1)
	{
		self waittill("menuresponse", menu, response);
		if(menu != game["menu_btd_prestige"])
			continue;
		if(response.size == 3 && getSubStr(response, 0, 2) == "pi")
		{
			n = int(getSubStr(response, 2));
			if(n >= 0 && n < level.btd_pi_items.size)
			{
				it = level.btd_pi_items[n];
				if(btd_lobby\_common::is_lobby())
					self buy(it);
				else
				{
					self closeMenu();
					self activate(it);
				}
				self update_menu();
			}
		}
		else if(response == "back")
		{
			self closeMenu();
			if(btd_lobby\_common::is_lobby())
				self btd_lobby\_lobby::open_upgrade_menu();
		}
	}
}

// Class menu opened by Class Swap in a match (the lobby handles its own).
class_menu_loop()
{
	self endon("disconnect");
	while(1)
	{
		self waittill("menuresponse", menu, response);
		if(!isDefined(game["menu_btd_class"]) || menu != game["menu_btd_class"] || btd_lobby\_common::is_lobby() || !isDefined(self.btd_swap_ready))
			continue;
		if(response == "back")
		{
			self.btd_swap_ready = undefined;
			self closeMenu();
		}
		else if(response.size > 5 && getSubStr(response, 0, 5) == "class")
		{
			n = int(getSubStr(response, 5));
			if(n >= 0 && n < level.btd_classes.size)
			{
				if(self btd_lobby\_progress::get_level() < level.btd_classes[n].unlock)
					self iPrintLnBold("^1" + level.btd_classes[n].name + " ^7unlocks at level ^3" + level.btd_classes[n].unlock);
				else
					self class_swap_to(level.btd_classes[n]);
			}
		}
	}
}

open_menu()
{
	self update_menu();
	self closeMenu();
	self openMenu(game["menu_btd_prestige"]);
}

// Key 9
open_key()
{
	if(self.sessionstate == "playing" || btd_lobby\_common::is_lobby())
		self open_menu();
}

update_menu()
{
	p = self btd_lobby\_progress::get_prestige();
	self setClientDvar("ui_btd_pi_info", "Prestige " + p + "    Currency " + btd_lobby\_progress::format_currency(self btd_lobby\_progress::get_currency()) + "    " + self btd_lobby\_hoverboard::menu_text());
	for(i = 0; i < 9; i++)
	{
		text = "";
		if(i < level.btd_pi_items.size)
			text = self row_text(level.btd_pi_items[i]);
		else if(i == 8)
		{
			if(p >= 10)
				text = "^2P10 Dawn Bearer: +10 max health, +10% currency, title (active)";
			else
				text = "^1P10 Dawn Bearer: reach prestige 10 (+10 max health, +10% currency, title)";
		}
		self setClientDvar("ui_btd_pi" + i, text);
	}
}

row_text(it)
{
	tag = "P" + it.prestige + " " + it.name;
	if(!self owned(it.id))
	{
		if(self get_int("upg_pi_" + it.id) >= 1)
			return "^3" + tag + ": prestige " + it.prestige + " needed";
		if(self btd_lobby\_progress::get_prestige() < it.prestige)
			return "^1" + tag + ": needs prestige " + it.prestige;
		if(btd_lobby\_common::is_lobby())
			return tag + ": buy " + btd_lobby\_progress::format_currency(self btd_lobby\_abilities::upgrade_price(it.price)) + "  ^7" + it.desc;
		return "^1" + tag + ": buy it at the upgrade bench";
	}
	if(btd_lobby\_common::is_lobby())
		return "^2" + tag + ": owned ^7(use in matches)";
	left = self cd_left(it.id);
	if(left > 0)
		return "^3" + tag + "  " + left + " s";
	if(isDefined(self.btd_pi_used[it.id]) && it.cd == 0)
		return "^3" + tag + "  used";
	return tag + "  ^2READY";
}

buy(it)
{
	if(!self.btd_persist)
	{
		self iPrintLnBold("^1Your GUID is missing, nothing can be saved.");
		return;
	}
	if(self btd_lobby\_progress::get_prestige() < it.prestige)
	{
		self iPrintLnBold("^1" + it.name + " ^7needs prestige rank ^3" + it.prestige);
		return;
	}
	if(self get_int("upg_pi_" + it.id) >= 1)
	{
		self iPrintLnBold(it.name + " ^7is already yours.");
		return;
	}
	price = self btd_lobby\_abilities::upgrade_price(it.price);
	if(self btd_lobby\_progress::get_currency() < price)
	{
		self iPrintLnBold("^1Not enough currency. ^7" + it.name + " costs " + btd_lobby\_progress::format_currency(price) + ".");
		return;
	}
	self set_value("upg_pi_" + it.id, 1);
	if(!self btd_lobby\_progress::spend_currency(price))
	{
		self set_value("upg_pi_" + it.id, 0);
		self iPrintLnBold("^1Saving failed, nothing was bought.");
		return;
	}
	self iPrintLnBold("^2" + it.name + " bought: ^7" + it.desc);
	self btd_lobby\_lobby::update_upgrade_dvars();
}

cd_left(id)
{
	if(!isDefined(self.btd_pi_cd[id]))
		return 0;
	left = self.btd_pi_cd[id] - getTime();
	if(left <= 0)
		return 0;
	return int((left + 999) / 1000);
}

// Activate an item in a match.
activate(it)
{
	if(!isAlive(self) || self.sessionstate != "playing")
		return;
	if(!self owned(it.id))
	{
		self iPrintLn("^3" + it.name + " ^7is bought at the upgrade bench (prestige " + it.prestige + ")");
		return;
	}
	if(it.id == "secondwind" || it.id == "doublejump")
	{
		self iPrintLn("^3" + it.name + " ^7works by itself");
		return;
	}
	if(btd_lobby\_abilities::emp_on())
	{
		self iPrintLn("^5EMP Storm: ^7prestige items are offline");
		return;
	}
	left = self cd_left(it.id);
	if(left > 0)
	{
		self iPrintLn("^3" + it.name + " ^7is ready in " + left + " s");
		return;
	}

	ok = false;
	if(it.id == "goldrush")
	{
		self.btd_gold_until = getTime() + it.time * 1000;
		self iPrintLnBold("^3Gold Rush: ^7triple currency for " + it.time + " s");
		self timer(it.time);
		ok = true;
	}
	else if(it.id == "drone")
	{
		self thread drone(it.time);
		self timer(it.time);
		ok = true;
	}
	else if(it.id == "timewarp")
	{
		self thread timewarp(it.time);
		self timer(it.time);
		ok = true;
	}
	else if(it.id == "killaura")
	{
		self thread killaura(it.time);
		self timer(it.time);
		ok = true;
	}
	else if(it.id == "classswap")
		ok = self class_swap_start();
	else if(it.id == "orbital")
		ok = self orbital();

	if(ok && it.cd > 0)
		self.btd_pi_cd[it.id] = getTime() + it.cd * 1000;
}

// HUD: seconds left of the item that ends last.
timer(seconds)
{
	end = getTime() + seconds * 1000;
	if(end > self.btd_pi_end)
		self.btd_pi_end = end;
}

hud_loop()
{
	self endon("disconnect");
	h = newClientHudElem(self);
	h.x = 40;
	h.y = 456;
	h.alignX = "left";
	h.alignY = "middle";
	h.horzAlign = "left";
	h.vertAlign = "top";
	h.fontscale = 1.4;
	h.archived = false;
	h.alpha = 0;
	h.color = (1, 0.8, 0.3);
	h.label = &"Prestige item: ";
	while(1)
	{
		left = int((self.btd_pi_end - getTime() + 999) / 1000);
		if(left > 0 && self.sessionstate == "playing")
		{
			h setValue(left);
			h.alpha = 1;
		}
		else
			h.alpha = 0;
		wait 0.25;
	}
}

//================================================================================================
// P2 Second Wind: called from btd_lobby\_abilities::incoming_damage. Returns true when the hit
// is absorbed.
//================================================================================================

try_second_wind(iDamage)
{
	if(btd_lobby\_common::is_lobby() || iDamage < self.health)
		return false;
	if(isDefined(self.btd_pi_used["secondwind"]) || !self owned("secondwind"))
		return false;
	self.btd_pi_used["secondwind"] = true;
	self.health = int(self.maxhealth / 2);
	if(self.health < 1)
		self.health = 1;
	self.btd_immortal_until = getTime() + 3000;	// same flag as Adrenaline Rush
	self iPrintLnBold("^2Second Wind: ^7you got back up");
	btd_lobby\_common::fx_pulse(level.btd_fx_shock, self.origin + (0, 0, 30));
	return true;
}

//================================================================================================
// P3 Double Jump (USE in the air, once per jump)
//================================================================================================

double_jump_loop()
{
	self endon("disconnect");
	can = true;
	while(1)
	{
		wait 0.05;
		if(self.sessionstate != "playing" || !isAlive(self) || isDefined(self.btd_hover_active) || !self owned("doublejump"))
			continue;
		if(self isOnGround())
		{
			can = true;
			continue;
		}
		if(can && self useButtonPressed())
		{
			can = false;
			v = self getVelocity();
			self setVelocity((v[0], v[1], 330));	// CoD4X
		}
	}
}

//================================================================================================
// P4 Gold Rush: btd_lobby\_abilities::currency_pct adds 200% while self.btd_gold_until runs.
//================================================================================================

//================================================================================================
// P5 Pet Drone: one script_model per player, moved with moveTo, shoots the nearest zombie in sight
//================================================================================================

drone(seconds)
{
	self endon("disconnect");
	if(isDefined(self.btd_drone))
		self.btd_drone delete();
	d = spawn("script_model", self.origin + (0, 0, 90));
	d setModel(level.btd_pi_drone_model);	// PLACEHOLDER model
	self.btd_drone = d;
	self iPrintLnBold("^5Pet Drone: ^7active for " + seconds + " s");
	end = getTime() + seconds * 1000;
	next_shot = 0;
	while(getTime() < end && isAlive(self) && isDefined(d))
	{
		wait 0.2;
		right = anglesToRight(self getPlayerAngles());
		d moveTo(self.origin + (0, 0, 100) + right * 50, 0.2);
		if(getTime() < next_shot)
			continue;
		list = btd_lobby\_abilities::zombies_near(d.origin, 900, true);
		best = undefined;
		bd = 99999;
		for(i = 0; i < list.size; i++)
		{
			dist = distance(list[i].origin, d.origin);
			if(dist < bd)
			{
				bd = dist;
				best = list[i];
			}
		}
		if(isDefined(best))
		{
			btd_lobby\_common::fx_pulse(level.btd_fx_shock, best.origin + (0, 0, 40));	// hit marker
			btd_lobby\_abilities::damage_zombie(best, 25, self, "MOD_BTD_DRONE");
			next_shot = getTime() + 400;
		}
	}
	if(isDefined(d))
		d delete();
	self.btd_drone = undefined;
}

//================================================================================================
// P6 Time Warp: slow_by(seconds, 0.3) on every zombie alive, and on new ones while it runs
//================================================================================================

timewarp(seconds)
{
	self endon("disconnect");
	self iPrintLnBold("^5Time Warp: ^7zombies are slow for " + seconds + " s");
	end = getTime() + seconds * 1000;
	while(getTime() < end)
	{
		if(isDefined(level.zombies))
		{
			for(i = 0; i < level.zombies.size; i++)
			{
				z = level.zombies[i];
				if(isDefined(z) && isDefined(z.health) && z.health > 0)
					z btd_lobby\_abilities::slow_by(1, 0.3);
			}
		}
		wait 0.5;
	}
}

//================================================================================================
// P7 Kill Aura: 40 damage per half second to every zombie within 3 m
//================================================================================================

killaura(seconds)
{
	self endon("disconnect");
	self iPrintLnBold("^1Kill Aura: ^7on for " + seconds + " s");
	end = getTime() + seconds * 1000;
	while(getTime() < end && isAlive(self))
	{
		list = btd_lobby\_abilities::zombies_near(self.origin, 120, false);
		for(i = 0; i < list.size; i++)
			btd_lobby\_abilities::damage_zombie(list[i], 40, self, "MOD_BTD_AURA");
		btd_lobby\_common::fx_pulse(level.btd_fx_shock, self.origin + (0, 0, 20));
		wait 0.5;
	}
}

//================================================================================================
// P8 Class Swap: opens the class menu; _classes::choose gives the pick to class_swap_to
//================================================================================================

class_swap_start()
{
	if(isDefined(self.btd_pi_used["classswap"]))
	{
		self iPrintLn("Class Swap was already used in this match");
		return false;
	}
	self.btd_swap_ready = true;
	self btd_lobby\_classes::open_menu();
	self iPrintLnBold("^5Class Swap: ^7pick the class you want for this match");
	return false;	// the use is spent when a class is picked
}

class_swap_to(c)
{
	if(!isDefined(self.btd_swap_ready))
		return;
	self.btd_swap_ready = undefined;
	self.btd_pi_used["classswap"] = true;
	self.btd_class_swap = c.id;
	self closeMenu();
	self iPrintLnBold("^2Class Swap: ^7you are a ^3" + c.name + " ^7until the match ends");
}

//================================================================================================
// P9 Orbital Strike: aim point, 3 s ground rings, then 8 m blast. Once per wave.
//================================================================================================

orbital()
{
	wave = 0;
	if(isDefined(level.currentwave))
		wave = level.currentwave;
	if(isDefined(self.btd_pi_orb_wave) && self.btd_pi_orb_wave == wave)
	{
		self iPrintLn("^3Orbital Strike ^7is ready again next wave");
		return false;
	}
	start = self getEye();
	trace = bulletTrace(start, start + anglesToForward(self getPlayerAngles()) * 3000, false, self);
	pos = trace["position"];
	self.btd_pi_orb_wave = wave;
	self thread orbital_strike(pos);
	return true;
}

orbital_strike(pos)
{
	self endon("disconnect");
	self iPrintLnBold("^1Orbital Strike: ^7incoming in 3 s");
	for(n = 0; n < 6; n++)	// warning: rings of fx on the ground, 3 s
	{
		for(a = 0; a < 360; a += 45)
			btd_lobby\_common::fx_pulse(level.btd_fx_shock, pos + (cos(a) * 320, sin(a) * 320, 8));
		btd_lobby\_common::fx_pulse(level.btd_fx_shock, pos + (0, 0, 8));
		wait 0.5;
	}
	radius = 320;	// 8 m
	btd_lobby\_common::fx_pulse(level.btd_fx_shock, pos + (0, 0, 20));
	list = btd_lobby\_abilities::zombies_near(pos, radius, false);
	for(i = 0; i < list.size; i++)
		btd_lobby\_abilities::damage_zombie(list[i], 2000, self, "MOD_BTD_ORBITAL");
	self iPrintLn("^1Orbital Strike hit " + list.size + " zombies");
}
