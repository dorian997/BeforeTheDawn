//================================================================================================
// File Name  : _challenges.gsc
// File Info  : Daily and weekly challenges and the daily login reward. Progress lives in the
//              player's file (like XP, currency and the statistics), counting happens on the game
//              servers while a match runs, and rewards are claimed in the safe zone at the upgrade
//              bench ("Challenges", menu btd_challenges). Only the server a player is on writes
//              their file, so several servers never overwrite each other.
//
// Time: the server's UTC clock (getRealTime). A day is a UTC day, a week runs Monday 00:00 UTC to
//       the next Monday. Which challenges are active is calculated from the day / week number alone
//       (no random, no shared file), so every server shows the same ones.
//
// Player file keys (value "id|progress|claimed|period number"):
//   ch_d0..ch_d3   daily challenge slots        ch_w0..ch_w3   weekly challenge slots
//   dl_day         UTC day of the last login reward claim      dl_streak   days in a row
// A slot whose id or period number is not the current one counts as 0, so a new day / week resets it
// without any extra write. Rewards of challenges not claimed before the reset are lost.
//
// Dvars (btd_lobby.cfg):
//   btd_ch                 1 = challenges on, 0 = off                                  (1)
//   btd_ch_daily_count     daily challenges per day, 0 to 4                           (3)
//   btd_ch_weekly_count    weekly challenges per week, 0 to 4                         (3)
//   btd_ch_daily_currency  currency reward per daily challenge                        (500)
//   btd_ch_daily_xp        XP reward per daily challenge                              (200)
//   btd_ch_weekly_currency currency reward per weekly challenge                       (3000)
//   btd_ch_weekly_xp       XP reward per weekly challenge                             (1200)
//   btd_ch_target_pct      % of every target (10 to 1000)                             (100)
//   btd_dl                 1 = daily login reward on                                  (1)
//   btd_dl_currency        currency on login day 1, later days multiply it            (200)
//   btd_dl_xp              XP on login day 1                                          (100)
// Login reward: day 1 to 7 of the chain pays x1, x1.5, x2, x2.5, x3, x4 and x10; the chain
// breaks if a UTC day is skipped, and starts again after day 7.
//
// Counting: btd_lobby\_progress::on_zombie_kill (kills), btd_lobby\_stats (boss kills, currency
// earned, matches, best wave) and btd_lobby\_game (waves survived).
// No HUD elements and no precached strings: the menu text uses client dvars ui_btd_chn0..10 (left
// column), ui_btd_chv0..10 (right column) and ui_btd_ch_foot, so no config string slots are used.
// One more menu is precached (btd_challenges), on safe zones only.
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

// Called from btd_lobby\_common::init on safe zones and game servers.
setup()
{
	level.btd_ch = createdvar("btd_ch", 1, 0, 1, "int");
	level.btd_ch_daily_count = createdvar("btd_ch_daily_count", 3, 0, 4, "int");
	level.btd_ch_weekly_count = createdvar("btd_ch_weekly_count", 3, 0, 4, "int");
	level.btd_ch_daily_currency = createdvar("btd_ch_daily_currency", 500, 0, 100000000, "int");
	level.btd_ch_daily_xp = createdvar("btd_ch_daily_xp", 200, 0, 100000000, "int");
	level.btd_ch_weekly_currency = createdvar("btd_ch_weekly_currency", 3000, 0, 100000000, "int");
	level.btd_ch_weekly_xp = createdvar("btd_ch_weekly_xp", 1200, 0, 100000000, "int");
	level.btd_ch_target_pct = createdvar("btd_ch_target_pct", 100, 10, 1000, "int");
	level.btd_dl = createdvar("btd_dl", 1, 0, 1, "int");
	level.btd_dl_currency = createdvar("btd_dl_currency", 200, 0, 100000000, "int");
	level.btd_dl_xp = createdvar("btd_dl_xp", 100, 0, 100000000, "int");

	define();
}

init_menu()
{
	game["menu_btd_challenges"] = "btd_challenges";
	precacheMenu(game["menu_btd_challenges"]);
}

//================================================================================================
// The challenges. Each slot has its own pool; the pool entry for a day / week is picked from the
// period number, so a pool of 3 to 6 entries cycles through all of them.
// add(period, slot, id, kind, filter, target, reward percent)
//   kinds: kills, kills_cat (filter = weapon category), kills_class (filter = class id),
//          headshots, boss, waves (survived), wave (reach in one match), earned, matches
//================================================================================================

define()
{
	level.btd_ch_pool = [];

	// Daily. Slot 0: kills
	add("d", 0, "d_kills150", "kills", "", 150, 100);
	add("d", 0, "d_kills250", "kills", "", 250, 150);
	add("d", 0, "d_kills100", "kills", "", 100, 80);
	// slot 1: a kind of weapon
	add("d", 1, "d_pistol", "kills_cat", "pistol", 40, 100);
	add("d", 1, "d_smg", "kills_cat", "smg", 100, 100);
	add("d", 1, "d_shotgun", "kills_cat", "shotgun", 60, 100);
	add("d", 1, "d_assault", "kills_cat", "assault", 100, 100);
	add("d", 1, "d_lmg", "kills_cat", "lmg", 100, 100);
	add("d", 1, "d_sniper", "kills_cat", "sniper", 40, 100);
	// slot 2: headshots, waves, money
	add("d", 2, "d_head", "headshots", "", 40, 100);
	add("d", 2, "d_waves", "waves", "", 6, 100);
	add("d", 2, "d_earn", "earned", "", 2000, 100);
	// slot 3: boss, a deep wave, matches
	add("d", 3, "d_boss", "boss", "", 1, 150);
	add("d", 3, "d_wave", "wave", "", 10, 120);
	add("d", 3, "d_matches", "matches", "", 2, 100);

	// Weekly. Slot 0: kills
	add("w", 0, "w_kills", "kills", "", 2000, 100);
	add("w", 0, "w_kills3", "kills", "", 3500, 150);
	add("w", 0, "w_kills1", "kills", "", 1200, 80);
	// slot 1: weapon kind or class
	add("w", 1, "w_shotgun", "kills_cat", "shotgun", 500, 100);
	add("w", 1, "w_assault", "kills_cat", "assault", 700, 100);
	add("w", 1, "w_sniper", "kills_cat", "sniper", 400, 100);
	add("w", 1, "w_class", "kills_class", "soldier", 800, 100);
	add("w", 1, "w_smg", "kills_cat", "smg", 700, 100);
	add("w", 1, "w_class2", "kills_class", "medic", 800, 100);
	// slot 2: headshots, waves, money
	add("w", 2, "w_head", "headshots", "", 400, 100);
	add("w", 2, "w_waves", "waves", "", 40, 100);
	add("w", 2, "w_earn", "earned", "", 20000, 100);
	// slot 3: bosses, a deep wave, matches
	add("w", 3, "w_boss", "boss", "", 8, 150);
	add("w", 3, "w_wave", "wave", "", 25, 150);
	add("w", 3, "w_matches", "matches", "", 8, 100);
}

add(period, slot, id, kind, filter, target, reward_pct)
{
	c = spawnStruct();
	c.period = period;
	c.slot = slot;
	c.id = id;
	c.kind = kind;
	c.filter = filter;
	c.target = target;
	c.rw = reward_pct;

	key = period + slot;
	if(!isDefined(level.btd_ch_pool[key]))
		level.btd_ch_pool[key] = [];
	level.btd_ch_pool[key][level.btd_ch_pool[key].size] = c;
}

// Target after btd_ch_target_pct, at least 1.
target_of(c)
{
	t = int(c.target * level.btd_ch_target_pct / 100);
	if(t < 1)
		t = 1;
	return t;
}

desc(c)
{
	t = btd_lobby\_progress::format_currency(target_of(c));
	if(c.kind == "kills")
		return "Kill " + t + " zombies";
	if(c.kind == "kills_cat")
		return "Kill " + t + " zombies with " + category_name(c.filter);
	if(c.kind == "kills_class")
		return "Kill " + t + " zombies as " + btd_lobby\_classes::class_name(c.filter);
	if(c.kind == "headshots")
		return "Get " + t + " headshot kills";
	if(c.kind == "boss")
	{
		if(target_of(c) == 1)
			return "Kill a boss";
		return "Kill " + t + " bosses";
	}
	if(c.kind == "waves")
		return "Survive " + t + " waves";
	if(c.kind == "wave")
		return "Reach wave " + t + " in one match";
	if(c.kind == "earned")
		return "Earn " + t + " currency";
	if(c.kind == "matches")
		return "Finish " + t + " matches";
	return c.id;
}

category_name(cat)
{
	if(cat == "pistol")
		return "pistols";
	if(cat == "smg")
		return "SMGs";
	if(cat == "shotgun")
		return "shotguns";
	if(cat == "assault")
		return "assault rifles";
	if(cat == "lmg")
		return "LMGs";
	if(cat == "sniper")
		return "sniper rifles";
	if(cat == "launcher")
		return "launchers";
	return cat;
}

reward_currency(c)
{
	base = level.btd_ch_daily_currency;
	if(c.period == "w")
		base = level.btd_ch_weekly_currency;
	return int(base * c.rw / 100);
}

reward_xp(c)
{
	base = level.btd_ch_daily_xp;
	if(c.period == "w")
		base = level.btd_ch_weekly_xp;
	return int(base * c.rw / 100);
}

//================================================================================================
// Time (UTC)
//================================================================================================

// A server clock that is wrong (not set) must not hand out or reset anything.
clock_ok()
{
	return (getRealTime() > 1000000000);
}

day_number()
{
	return int(getRealTime() / 86400);
}

// Weeks start on Monday 00:00 UTC (day 0 of the Unix epoch was a Thursday).
week_number()
{
	return int((day_number() + 3) / 7);
}

period_number(period)
{
	if(period == "w")
		return week_number();
	return day_number();
}

// Seconds until the next UTC day / week.
seconds_left(period)
{
	now = getRealTime();
	if(period == "w")
		return ((week_number() + 1) * 7 - 3) * 86400 - now;
	return (day_number() + 1) * 86400 - now;
}

time_text(seconds)
{
	if(seconds < 0)
		seconds = 0;
	d = int(seconds / 86400);
	h = int((seconds % 86400) / 3600);
	m = int((seconds % 3600) / 60);
	if(d > 0)
		return d + "d " + h + "h";
	if(h > 0)
		return h + "h " + m + "m";
	return m + "m";
}

//================================================================================================
// Active challenges
//================================================================================================

active_count(period)
{
	if(!level.btd_ch)
		return 0;
	if(period == "w")
		return level.btd_ch_weekly_count;
	return level.btd_ch_daily_count;
}

pick(period, slot)
{
	pool = level.btd_ch_pool[period + slot];
	if(!isDefined(pool) || pool.size == 0)
		return undefined;
	mult = 7;
	if(period == "w")
		mult = 5;
	return pool[(period_number(period) * mult + slot * 3) % pool.size];
}

// The active list is cached for 20 s (kills would otherwise rebuild it every time).
refresh_active(force)
{
	now = getRealTime();
	if(!isDefined(force) || !force)
	{
		if(isDefined(level.btd_ch_stamp) && now >= level.btd_ch_stamp && now - level.btd_ch_stamp < 20)
			return;
	}
	level.btd_ch_stamp = now;
	level.btd_ch_active = [];
	if(!level.btd_ch || !clock_ok())
		return;

	periods = [];
	periods[0] = "d";
	periods[1] = "w";
	for(p = 0; p < periods.size; p++)
	{
		amount = active_count(periods[p]);
		for(slot = 0; slot < amount; slot++)
		{
			c = pick(periods[p], slot);
			if(!isDefined(c))
				continue;
			a = spawnStruct();
			a.c = c;
			a.period = periods[p];
			a.slot = slot;
			a.n = period_number(periods[p]);
			level.btd_ch_active[level.btd_ch_active.size] = a;
		}
	}
}

//================================================================================================
// Player data
//================================================================================================

// The saved state of one active challenge: progress and claimed, 0 / false when the slot holds
// another challenge or another day / week.
slot_state(a)
{
	s = spawnStruct();
	s.key = "ch_" + a.period + a.slot;
	s.progress = 0;
	s.claimed = false;
	parts = strTok(self get_str(s.key), "|");
	if(parts.size >= 4 && parts[0] == a.c.id && parts[3] == ("" + a.n))
	{
		s.progress = int(parts[1]);
		s.claimed = (parts[2] == "1");
	}
	return s;
}

write_slot(a, s)
{
	claimed = "0";
	if(s.claimed)
		claimed = "1";
	self set_value(s.key, a.c.id + "|" + s.progress + "|" + claimed + "|" + a.n);
}

// Adds amount to the matching challenges (or raises them to amount when ismax). Game servers only,
// while the player is counted in a match (same rule as the statistics).
count(kind, filter, amount, ismax)
{
	if(!isDefined(level.btd_ch) || !level.btd_ch)
		return;
	if(amount <= 0 || !self btd_lobby\_stats::can_count())
		return;

	refresh_active(false);
	for(i = 0; i < level.btd_ch_active.size; i++)
	{
		a = level.btd_ch_active[i];
		if(a.c.kind != kind)
			continue;
		if(a.c.filter != "" && a.c.filter != filter)
			continue;

		s = self slot_state(a);
		target = target_of(a.c);
		if(s.claimed || s.progress >= target)
			continue;

		if(isDefined(ismax) && ismax)
		{
			if(amount <= s.progress)
				continue;
			s.progress = amount;
		}
		else
			s.progress += amount;

		if(s.progress >= target)
		{
			s.progress = target;
			self iPrintLnBold("^2Challenge complete: ^7" + desc(a.c));
			self iPrintLn("Claim the reward at the upgrade bench in the safe zone (Challenges).");
		}
		self write_slot(a, s);
		self.btd_currency_dirty = true;
	}
}

// A zombie kill, from btd_lobby\_progress::on_zombie_kill. The weapon is the one in hand.
on_kill(sMeansOfDeath)
{
	if(!isDefined(level.btd_ch) || !level.btd_ch || !self btd_lobby\_stats::can_count())
		return;

	self count("kills", "", 1, false);

	cat = "";
	if(isDefined(level.btd_weapons))
	{
		w = btd_menus\buy_menu\_shop::find_weapon(self getCurrentWeapon());
		if(isDefined(w))
			cat = w.category;
	}
	if(cat != "")
		self count("kills_cat", cat, 1, false);

	class_id = self btd_lobby\_classes::get_class();
	if(class_id != "")
		self count("kills_class", class_id, 1, false);

	if(isDefined(sMeansOfDeath) && sMeansOfDeath == "MOD_HEAD_SHOT")
		self count("headshots", "", 1, false);
}

on_boss_kill()
{
	self count("boss", "", 1, false);
}

on_earned(amount)
{
	self count("earned", "", amount, false);
}

on_match_end()
{
	self count("matches", "", 1, false);
}

// The wave the player reached (also called when a wave is survived).
on_wave_reached()
{
	if(isDefined(level.currentwave))
		self count("wave", "", level.currentwave, true);
}

// A wave was survived, called for every player who is alive when the wave ends.
on_wave_survived()
{
	self count("waves", "", 1, false);
	self on_wave_reached();
}

//================================================================================================
// Menu (safe zone)
//================================================================================================

open_menu()
{
	self closeMenu();
	self show_page();
	self openMenu(game["menu_btd_challenges"]);
}

// Menu response: "claim", "login" or "back".
on_menu_response(response)
{
	if(response == "back")
	{
		self closeMenu();
		self btd_lobby\_lobby::open_upgrade_menu();
		return;
	}
	if(response == "claim")
		self claim_all();
	else if(response == "login")
		self claim_login();
	self show_page();
}

clear_lines()
{
	for(i = 0; i < 11; i++)
	{
		self setClientDvar("ui_btd_chn" + i, "");
		self setClientDvar("ui_btd_chv" + i, "");
	}
	self setClientDvar("ui_btd_ch_foot", "");
}

set_line(i, left, right)
{
	if(i > 10)
		return;
	self setClientDvar("ui_btd_chn" + i, left);
	self setClientDvar("ui_btd_chv" + i, right);
}

show_page()
{
	self clear_lines();

	if(!isDefined(self.btd_data) || !isDefined(self.btd_persist) || !self.btd_persist)
	{
		self set_line(0, "^1No valid GUID: progress can't be saved.", "");
		return;
	}
	if(!clock_ok())
	{
		self set_line(0, "^1The server clock is not set.", "");
		return;
	}

	refresh_active(true);
	row = 0;

	if(level.btd_dl)
	{
		l = self login_state();
		if(l.claimed)
			self set_line(row, "Daily login: day " + l.day + " of 7", "^3claimed today");
		else
			self set_line(row, "Daily login: day " + l.day + " of 7  (+" + btd_lobby\_progress::format_currency(l.currency) + ", +" + l.xp + " XP)", "^2READY");
		row++;
	}

	row = self show_period("d", "Daily challenges", row);
	row = self show_period("w", "Weekly challenges", row);

	self setClientDvar("ui_btd_ch_foot", "Resets 00:00 UTC (weekly: Monday). Unclaimed rewards are lost.");
}

show_period(period, title, row)
{
	if(active_count(period) <= 0)
		return row;

	self set_line(row, "^3" + title, "^7resets in " + time_text(seconds_left(period)));
	row++;
	for(i = 0; i < level.btd_ch_active.size; i++)
	{
		a = level.btd_ch_active[i];
		if(a.period != period)
			continue;
		s = self slot_state(a);
		target = target_of(a.c);
		left = desc(a.c);
		right = s.progress + " / " + target;
		reward = "+" + btd_lobby\_progress::format_currency(reward_currency(a.c)) + ", +" + reward_xp(a.c) + " XP";
		if(s.claimed)
		{
			left = "^8" + left;
			right = "^3claimed";
		}
		else if(s.progress >= target)
		{
			left = "^2" + left;
			right = "^2" + reward;
		}
		self set_line(row, left, right);
		row++;
	}
	return row;
}

//================================================================================================
// Claiming (safe zone)
//================================================================================================

// Claims every finished and unclaimed challenge in one go.
claim_all()
{
	if(!self claim_ready())
		return;

	refresh_active(true);
	cur = 0;
	xp = 0;
	done = 0;
	old = [];
	for(i = 0; i < level.btd_ch_active.size; i++)
	{
		a = level.btd_ch_active[i];
		s = self slot_state(a);
		if(s.claimed || s.progress < target_of(a.c))
			continue;
		old[s.key] = self get_str(s.key);
		s.claimed = true;
		self write_slot(a, s);
		cur += reward_currency(a.c);
		xp += reward_xp(a.c);
		done++;
	}

	if(done == 0)
	{
		self iPrintLnBold("No finished challenges to claim.");
		return;
	}

	old_cur = self get_str("currency");
	self set_value("currency", self btd_lobby\_progress::get_currency() + cur);
	if(!self save_player())
	{
		keys = getArrayKeys(old);
		for(i = 0; i < keys.size; i++)
			self set_value(keys[i], old[keys[i]]);
		self set_value("currency", old_cur);
		self iPrintLnBold("^1Saving failed, nothing claimed.");
		return;
	}

	self playLocalSound("mp_level_up");
	self iPrintLnBold("^2Challenges claimed: ^7+" + btd_lobby\_progress::format_currency(cur) + " currency, +" + xp + " XP");
	if(xp > 0)
		self btd_lobby\_progress::add_xp(xp);
	logPrint("BTD challenges: " + self.name + " claimed " + done + " (+" + cur + " currency, +" + xp + " XP)\n");
}

claim_ready()
{
	if(!isDefined(self.btd_data) || !isDefined(self.btd_persist) || !self.btd_persist)
	{
		self iPrintLnBold("^1Your GUID is missing, rewards can't be saved.");
		return false;
	}
	if(!clock_ok())
	{
		self iPrintLnBold("^1The server clock is not set.");
		return false;
	}
	return true;
}

// Where the login chain is: l.claimed (today's reward taken), l.day (1 to 7, today's or the one
// that is next), l.next (streak after a claim) and the reward of that day.
login_state()
{
	l = spawnStruct();
	today = day_number();
	last = self get_int("dl_day");
	streak = self get_int("dl_streak");

	l.claimed = (last >= today);	// a clock that went back counts as claimed, no double rewards
	l.next = 1;
	if(l.claimed)
		l.next = streak;
	else if(last == today - 1)
		l.next = streak + 1;
	if(l.next < 1)
		l.next = 1;

	l.day = ((l.next - 1) % 7) + 1;
	mult = login_mult(l.day);
	l.currency = int(level.btd_dl_currency * mult / 100);
	l.xp = int(level.btd_dl_xp * mult / 100);
	return l;
}

// Percent of the day 1 reward: x1, x1.5, x2, x2.5, x3, x4, x10.
login_mult(day)
{
	m = [];
	m[1] = 100;
	m[2] = 150;
	m[3] = 200;
	m[4] = 250;
	m[5] = 300;
	m[6] = 400;
	m[7] = 1000;
	return m[day];
}

claim_login()
{
	if(!level.btd_dl)
	{
		self iPrintLnBold("The daily login reward is off on this server.");
		return;
	}
	if(!self claim_ready())
		return;

	l = self login_state();
	if(l.claimed)
	{
		self iPrintLnBold("You already claimed today's reward. Come back after 00:00 UTC.");
		return;
	}

	old_day = self get_str("dl_day");
	old_streak = self get_str("dl_streak");
	old_cur = self get_str("currency");
	self set_value("dl_day", day_number());
	self set_value("dl_streak", l.next);
	self set_value("currency", self btd_lobby\_progress::get_currency() + l.currency);
	if(!self save_player())
	{
		self set_value("dl_day", old_day);
		self set_value("dl_streak", old_streak);
		self set_value("currency", old_cur);
		self iPrintLnBold("^1Saving failed, nothing claimed.");
		return;
	}

	self playLocalSound("mp_level_up");
	self iPrintLnBold("^2Daily reward, day " + l.day + " of 7: ^7+" + btd_lobby\_progress::format_currency(l.currency) + " currency, +" + l.xp + " XP");
	if(l.day == 7)
		self iPrintLn("^3The chain is complete. Tomorrow it starts again at day 1.");
	if(l.xp > 0)
		self btd_lobby\_progress::add_xp(l.xp);
}
