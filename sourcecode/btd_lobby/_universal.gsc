//================================================================================================
// File Name  : _universal.gsc
// File Info  : Universal abilities: open to every class, bought once with the persistent currency
//              at the upgrade bench (Training screen, page 2) and saved in the player file as
//              upg_ua_<id>. Used in matches with their own keys (bound by the btd_ability menu).
//
//   dash     key H  short burst in the movement direction, no zombie damage while it lasts
//   adren    key J  Adrenaline: faster movement and reloads, then a short slowdown
//   pulse    key K  Shock Pulse: pushes back and briefly stuns common zombies around you
//   fortify  key L  Fortify: take less damage, move slower
//   wind     passive  Second Wind: once per wave, a hit that would drop you low gives a shield and health
//
// Dvars: btd_ua 0 turns everything off. Per ability btd_ua_price_<id>, btd_ua_unlock_<id> (level)
// and btd_ua_cd_<id> (seconds), plus the strength dvars in define(). All in btd_settings.cfg.
// Effects only use silent one-shot FX (btd_lobby\_common::fx_pulse, capped), no sounds.
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

setup()
{
	level.btd_ua = createdvar("btd_ua", 1, 0, 1, "int");
	define();
}

// id, name, price, unlock level, cooldown s (0 = passive), key, description
define()
{
	level.btd_ua_items = [];
	add_item("dash", "Dash", 5000, 10, 8, "H", "Burst forward, unhurtable by zombies for a moment");
	add_item("fortify", "Fortify", 7000, 20, 45, "L", "Take less damage but move slower for a few seconds");
	add_item("adren", "Adrenaline", 9000, 30, 60, "J", "Faster movement and reloads for 5 s, then a short slowdown");
	add_item("pulse", "Shock Pulse", 12000, 40, 40, "K", "Pushes back and stuns nearby zombies");
	add_item("wind", "Second Wind", 16000, 50, 0, "", "Once per wave: a heavy hit gives a shield and health");

	// strength
	level.btd_ua_dash_speed = createdvar("btd_ua_dash_speed", 1000, 200, 3000, "int");	// units per second
	level.btd_ua_dash_time = createdvar("btd_ua_dash_time", 0.25, 0.1, 1, "float");	// burst length, s
	level.btd_ua_dash_safe = createdvar("btd_ua_dash_safe", 0.6, 0.1, 3, "float");	// zombie contact immunity, s
	level.btd_ua_adren_time = createdvar("btd_ua_adren_time", 5, 1, 30, "int");
	level.btd_ua_adren_speed = createdvar("btd_ua_adren_speed", 30, 0, 100, "int");	// % faster
	level.btd_ua_adren_slow_time = createdvar("btd_ua_adren_slow_time", 3, 0, 30, "int");
	level.btd_ua_adren_slow = createdvar("btd_ua_adren_slow", 80, 30, 100, "int");	// % speed during the slowdown
	level.btd_ua_wind_below = createdvar("btd_ua_wind_below", 30, 1, 100, "int");	// triggers when health would drop to this % or lower
	level.btd_ua_wind_heal = createdvar("btd_ua_wind_heal", 35, 0, 100, "int");	// % of max health
	level.btd_ua_wind_shield = createdvar("btd_ua_wind_shield", 40, 0, 500, "int");
	level.btd_ua_wind_time = createdvar("btd_ua_wind_time", 8, 1, 60, "int");
	level.btd_ua_pulse_radius = createdvar("btd_ua_pulse_radius", 350, 50, 1500, "int");
	level.btd_ua_pulse_stun = createdvar("btd_ua_pulse_stun", 1.5, 0.2, 10, "float");
	level.btd_ua_pulse_max = createdvar("btd_ua_pulse_max", 24, 1, 100, "int");	// zombies hit at most
	level.btd_ua_fortify_time = createdvar("btd_ua_fortify_time", 6, 1, 30, "int");
	level.btd_ua_fortify_dmg = createdvar("btd_ua_fortify_dmg", 50, 10, 100, "int");	// % damage taken
	level.btd_ua_fortify_speed = createdvar("btd_ua_fortify_speed", 65, 10, 100, "int");	// % speed
}

add_item(id, name, price, unlock, cd, key, desc)
{
	i = spawnStruct();
	i.ua = true;
	i.id = id;
	i.name = name;
	i.desc = desc;
	i.key = key;
	i.price = createdvar("btd_ua_price_" + id, price, 0, 100000000, "int");
	i.unlock = createdvar("btd_ua_unlock_" + id, unlock, 0, 100, "int");
	i.cd = createdvar("btd_ua_cd_" + id, cd, 0, 3600, "int");
	level.btd_ua_items[level.btd_ua_items.size] = i;
}

find(id)
{
	for(i = 0; i < level.btd_ua_items.size; i++)
	{
		if(level.btd_ua_items[i].id == id)
			return level.btd_ua_items[i];
	}
	return undefined;
}

owned(id)
{
	if(!level.btd_ua || !isDefined(self.btd_data))
		return false;
	return (self get_int("upg_ua_" + id) >= 1);
}

//================================================================================================
// Bench: rows and buying (called from _training.gsc, same screen)
//================================================================================================

row_text(it)
{
	head = it.name;
	if(self owned(it.id))
	{
		if(it.key != "")
			return "^2" + head + " (owned, key " + it.key + "): ^7" + it.desc;
		return "^2" + head + " (owned, automatic): ^7" + it.desc;
	}
	if(self btd_lobby\_progress::get_level() < it.unlock)
		return "^1" + head + ": unlocks at level " + it.unlock;
	return head + ": buy " + btd_lobby\_progress::format_currency(self btd_lobby\_abilities::upgrade_price(it.price)) + "  ^7" + it.desc;
}

buy(it)
{
	if(!level.btd_ua)
		return;
	if(!self.btd_persist)
	{
		self iPrintLnBold("^1Your GUID is missing, nothing can be saved.");
		return;
	}
	if(self owned(it.id))
	{
		self iPrintLnBold(it.name + " ^7is already yours.");
		return;
	}
	if(self btd_lobby\_progress::get_level() < it.unlock)
	{
		self iPrintLnBold("^1" + it.name + " ^7unlocks at level ^3" + it.unlock);
		return;
	}
	price = self btd_lobby\_abilities::upgrade_price(it.price);
	if(self btd_lobby\_progress::get_currency() < price)
	{
		self iPrintLnBold("^1Not enough currency. ^7" + it.name + " costs " + btd_lobby\_progress::format_currency(price) + ".");
		return;
	}
	self set_value("upg_ua_" + it.id, 1);
	if(!self btd_lobby\_progress::spend_currency(price))
	{
		self set_value("upg_ua_" + it.id, 0);
		self iPrintLnBold("^1Saving failed, nothing was bought.");
		return;
	}
	if(it.key != "")
		self iPrintLnBold("^2" + it.name + " bought: ^7press ^3" + it.key + "^7 in matches");
	else
		self iPrintLnBold("^2" + it.name + " bought: ^7it works by itself in matches");
	self btd_lobby\_lobby::update_upgrade_dvars();
}

//================================================================================================
// Per player
//================================================================================================

// Threaded from _abilities::player_init (lobby and game servers).
player_init()
{
	self endon("disconnect");
	self.btd_ua_hud = [];
	self.btd_ua_hud_time = [];
	self.btd_ua_hud_size = 0;
	self thread hud_loop();
	while(1)
	{
		self waittill("spawned_player");
		self.btd_ua_dash_until = 0;
		self.btd_ua_adren_until = 0;
		self.btd_ua_slow_until = 0;
		self.btd_ua_fortify_until = 0;
		self notify("btd_ua_reset");
		wait 0.1;
		self thread announce();
	}
}

announce()
{
	self endon("disconnect");
	self endon("death");
	wait 3;
	for(i = 0; i < level.btd_ua_items.size; i++)
	{
		it = level.btd_ua_items[i];
		if(it.key != "" && self owned(it.id))
			self iPrintLn("Key " + it.key + ": ^3" + it.name);
	}
}

// _abilities::update_speed: multiplier on the move speed.
speed_mult()
{
	now = getTime();
	m = 1.0;
	if(isDefined(self.btd_ua_adren_until) && self.btd_ua_adren_until > now)
		m = m * (100 + level.btd_ua_adren_speed) / 100.0;
	else if(isDefined(self.btd_ua_slow_until) && self.btd_ua_slow_until > now)
		m = m * level.btd_ua_adren_slow / 100.0;
	if(isDefined(self.btd_ua_fortify_until) && self.btd_ua_fortify_until > now)
		m = m * level.btd_ua_fortify_speed / 100.0;
	return m;
}

// A key press, from the btd_ability menu: response "ua_<id>".
key(id)
{
	it = find(id);
	if(!isDefined(it) || !level.btd_ua || !isAlive(self) || self.sessionstate != "playing")
		return;
	if(!self owned(id))
	{
		self iPrintLn("^3" + it.name + " ^7is bought at the upgrade bench (Training, page 2)");
		return;
	}
	if(btd_lobby\_common::is_lobby())
	{
		self iPrintLn("^3" + it.name + " ^7works in matches");
		return;
	}
	if(btd_lobby\_abilities::emp_on())
	{
		self iPrintLn("^5EMP Storm: ^7abilities are offline");
		return;
	}
	cid = "ua_" + id;
	left = self btd_lobby\_abilities::cd_left(cid);
	if(left > 0)
	{
		self iPrintLn("^3" + it.name + " ^7is ready in " + btd_lobby\_abilities::format_time(left));
		return;
	}
	ok = false;
	if(id == "dash")
		ok = self dash();
	else if(id == "adren")
		ok = self adrenaline();
	else if(id == "pulse")
		ok = self pulse();
	else if(id == "fortify")
		ok = self fortify();
	if(ok)
		self.btd_cd[cid] = getTime() + it.cd * 1000;
}

//------------------------------------------------------------------------------------ Dash

dash()
{
	v = self getVelocity();
	dir = (v[0], v[1], 0);
	if(length(dir) < 30)
	{
		ang = self getPlayerAngles();
		dir = anglesToForward((0, ang[1], 0));
	}
	dir = vectorNormalize(dir);
	self.btd_ua_dash_until = getTime() + int((level.btd_ua_dash_time + level.btd_ua_dash_safe) * 1000);
	self thread dash_push(dir);
	btd_lobby\_common::fx_pulse(level.btd_fx_shock, self.origin + (0, 0, 20));
	return true;
}

dash_push(dir)
{
	self endon("disconnect");
	self endon("death");
	steps = int(level.btd_ua_dash_time / 0.05);
	for(i = 0; i < steps; i++)
	{
		v = self getVelocity();
		self setVelocity((dir[0] * level.btd_ua_dash_speed, dir[1] * level.btd_ua_dash_speed, v[2]));	// CoD4X
		wait 0.05;
	}
}

//------------------------------------------------------------------------------------ Adrenaline

adrenaline()
{
	self thread adrenaline_think();
	return true;
}

adrenaline_think()
{
	self endon("disconnect");
	self endon("death");
	self endon("btd_ua_reset");
	had = self hasPerk("specialty_fastreload");
	if(!had)
		self setPerk("specialty_fastreload");
	self.btd_ua_adren_until = getTime() + level.btd_ua_adren_time * 1000;
	self btd_lobby\_abilities::update_speed();
	self iPrintLnBold("^1Adrenaline! ^7faster for " + level.btd_ua_adren_time + " s");
	wait level.btd_ua_adren_time;
	if(!had)
		self unsetPerk("specialty_fastreload");
	self.btd_ua_slow_until = getTime() + level.btd_ua_adren_slow_time * 1000;
	self btd_lobby\_abilities::update_speed();
	wait level.btd_ua_adren_slow_time;
	self btd_lobby\_abilities::update_speed();
}

//------------------------------------------------------------------------------------ Fortify

fortify()
{
	self thread fortify_think();
	return true;
}

fortify_think()
{
	self endon("disconnect");
	self endon("death");
	self endon("btd_ua_reset");
	self.btd_ua_fortify_until = getTime() + level.btd_ua_fortify_time * 1000;
	self btd_lobby\_abilities::update_speed();
	self iPrintLnBold("^3Fortify! ^7" + (100 - level.btd_ua_fortify_dmg) + "% less damage, slower, " + level.btd_ua_fortify_time + " s");
	btd_lobby\_common::fx_pulse(level.btd_fx_blink, self.origin + (0, 0, 40));
	wait level.btd_ua_fortify_time;
	self btd_lobby\_abilities::update_speed();
}

//------------------------------------------------------------------------------------ Shock Pulse

pulse()
{
	list = btd_lobby\_abilities::zombies_near(self.origin, level.btd_ua_pulse_radius, false);
	hit = 0;
	for(i = 0; i < list.size && hit < level.btd_ua_pulse_max; i++)
	{
		z = list[i];
		if(isDefined(z.isboss))	// common zombies only
			continue;
		hit++;
		dir = vectorNormalize((z.origin - self.origin) * (1, 1, 0));
		z btd_lobby\_abilities::slow_by(level.btd_ua_pulse_stun, 0.02);
		z.btd_stun_until = getTime() + int(level.btd_ua_pulse_stun * 1000);
		z.btd_blind_until = z.btd_stun_until;
		z thread btd_lobby\_abilities::knock_zombie(dir);
	}
	if(!hit)
	{
		self iPrintLn("No zombies in range");
		return false;
	}
	// one ring of 8 glows, silent
	for(i = 0; i < 8; i++)
		btd_lobby\_common::fx_pulse(level.btd_fx_shock, self.origin + (cos(i * 45) * 120, sin(i * 45) * 120, 8));
	earthquake(0.3, 0.5, self.origin, 400);
	self iPrintLnBold("^5Shock Pulse! ^7" + hit + " zombie(s) pushed back");
	return true;
}

//------------------------------------------------------------------------------------ Damage hook

// _abilities::incoming_damage, before the shield: Second Wind. iDamage is what would get through.
// Returns nothing; it adds health and a shield when the hit would leave the player low.
wind_check(iDamage)
{
	if(btd_lobby\_common::is_lobby() || !self owned("wind"))
		return;
	wave = 0;
	if(isDefined(level.currentwave))
		wave = level.currentwave;
	if(isDefined(self.btd_ua_wind_wave) && self.btd_ua_wind_wave == wave)
		return;
	if(self.health - iDamage > self.maxhealth * level.btd_ua_wind_below / 100)
		return;
	self.btd_ua_wind_wave = wave;
	self btd_lobby\_abilities::heal(int(self.maxhealth * level.btd_ua_wind_heal / 100));
	if(!isDefined(self.btd_shield) || self.btd_shield < level.btd_ua_wind_shield)
		self.btd_shield = level.btd_ua_wind_shield;
	until = getTime() + level.btd_ua_wind_time * 1000;
	if(!isDefined(self.btd_shield_until) || self.btd_shield_until < until)
		self.btd_shield_until = until;
	self iPrintLnBold("^2Second Wind! ^7shield and health");
	btd_lobby\_common::fx_pulse(level.btd_fx_shock, self.origin + (0, 0, 30));
}

// 0 = hit ignored (Dash contact immunity against zombies)
dash_safe()
{
	return (isDefined(self.btd_ua_dash_until) && self.btd_ua_dash_until > getTime());
}

fortify_pct()
{
	if(isDefined(self.btd_ua_fortify_until) && self.btd_ua_fortify_until > getTime())
		return level.btd_ua_fortify_dmg;
	return 100;
}

//================================================================================================
// HUD: icons in the row of the class ability icons (bottom right), further to the left.
// Only owned abilities get an icon; the picture, and the seconds left of the cooldown on it.
//================================================================================================

hud_loop()
{
	self endon("disconnect");
	while(1)
	{
		wait 0.5;
		if(!level.btd_ability_icons || !level.btd_ua)
			continue;
		size = getDvarInt("btd_ability_icon_size");
		n = 0;
		for(i = 0; i < level.btd_ua_items.size; i++)
		{
			it = level.btd_ua_items[i];
			if(!self owned(it.id))
				continue;
			show = (self.sessionstate == "playing" && !btd_lobby\_abilities::emp_on());
			self hud_icon(it, n, size, show);
			n++;
		}
	}
}

hud_icon(it, n, size, show)
{
	if(!isDefined(self.btd_ua_hud[it.id]))
	{
		h = newClientHudElem(self);
		h.horzAlign = "right";
		h.vertAlign = "bottom";
		h.alignX = "center";
		h.alignY = "middle";
		h.archived = false;
		h.alpha = 0;
		h setShader("btd_ab_ua_" + it.id, size, size);
		self.btd_ua_hud[it.id] = h;
		t = newClientHudElem(self);
		t.horzAlign = "right";
		t.vertAlign = "bottom";
		t.alignX = "center";
		t.alignY = "middle";
		t.fontscale = 1.6;
		t.archived = false;
		t.alpha = 0;
		t.color = (1, 0.5, 0.5);
		self.btd_ua_hud_time[it.id] = t;
	}
	h = self.btd_ua_hud[it.id];
	t = self.btd_ua_hud_time[it.id];
	if(!show)
	{
		h.alpha = 0;
		t.alpha = 0;
		return;
	}
	// two class slots come first, then these
	x = getDvarInt("btd_ability_icon_x") - (2 + n) * (size + 6);
	y = getDvarInt("btd_ability_icon_y");
	h setShader("btd_ab_ua_" + it.id, size, size);
	h.x = x;
	h.y = y;
	t.x = x;
	t.y = y;

	if(it.id == "wind")
	{
		wave = 0;
		if(isDefined(level.currentwave))
			wave = level.currentwave;
		if(isDefined(self.btd_ua_wind_wave) && self.btd_ua_wind_wave == wave)
		{
			h.color = (0.35, 0.35, 0.35);
			h.alpha = 0.75;
		}
		else
		{
			h.color = (0.55, 1, 0.55);
			h.alpha = 1;
		}
		t.alpha = 0;
		return;
	}
	left = self btd_lobby\_abilities::cd_left("ua_" + it.id);
	if(left > 0)
	{
		h.color = (0.35, 0.35, 0.35);
		h.alpha = 0.75;
		t setValue(left);
		t.alpha = 1;
	}
	else
	{
		h.color = (0.55, 1, 0.55);
		h.alpha = 1;
		t.alpha = 0;
	}
}
