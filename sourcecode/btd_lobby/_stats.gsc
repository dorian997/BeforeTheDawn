//================================================================================================
// File Name  : _stats.gsc
// File Info  : Player statistics and the leaderboard. Everything stays inside the game: no web.
//
//              Statistics live in the player's file next to XP and currency (so they are saved by
//              the same saves, and only the server the player is on writes them):
//                name          last player name (plain characters), used by the leaderboard
//                st_kills      zombie kills               st_boss        boss kills
//                st_deaths     times killed               st_best_wave   highest wave in one match
//                st_matches    matches played to the end  st_earned      currency earned in total
//
//              The leaderboard is btd_data/leaderboard.txt. GSC can't list the player files, so the
//              supervisor builds that file (tools/supervisor/btd_leaderboard.py, every 2 minutes)
//              and the safe zones only read it. Without the supervisor the menu shows "no
//              leaderboard yet" and the personal statistics still work.
//
//              Menu: upgrade bench -> "Stats and Top" (btd_stats.menu). Text comes from the client
//              dvars ui_btd_st_title, ui_btd_st_foot, ui_btd_stn0..9 (left column) and
//              ui_btd_stv0..9 (right column). No HUD elements and no precached strings are used.
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

// Called from btd_lobby\_lobby::main (before any wait: precache).
init_menu()
{
	game["menu_btd_stats"] = "btd_stats";
	precacheMenu(game["menu_btd_stats"]);

	level.btd_lb_cats = [];
	add_category("kills", "Zombie kills", "st_kills", "number");
	add_category("wave", "Best wave", "st_best_wave", "wave");
	add_category("xp", "Highest level", "xp", "level");
	add_category("boss", "Boss kills", "st_boss", "number");
	add_category("earned", "Currency earned", "st_earned", "number");
	level.btd_lb_read = -1000;
}

add_category(id, title, key, kind)
{
	c = spawnStruct();
	c.id = id;
	c.title = title;
	c.key = key;
	c.kind = kind;
	level.btd_lb_cats[level.btd_lb_cats.size] = c;
}

//================================================================================================
// Counting (game servers). The file is saved by the usual saves: currency_save_loop every 10 s
// when something is marked dirty, at the end of the match, and when the player leaves.
//================================================================================================

can_count()
{
	return (isDefined(self.btd_data) && isDefined(self.btd_persist) && self.btd_persist && isDefined(self.btd_admitted) && self.btd_admitted);
}

add_stat(key, amount)
{
	if(!self can_count())
		return;
	value = self get_int(key) + amount;
	if(value > 2000000000)
		value = 2000000000;	// GSC integers are 32 bit
	self set_value(key, value);
	self.btd_currency_dirty = true;
}

on_kill()
{
	self add_stat("st_kills", 1);
}

on_boss_kill()
{
	self add_stat("st_boss", 1);
	self btd_lobby\_challenges::on_boss_kill();
}

on_death()
{
	self add_stat("st_deaths", 1);
}

// Currency earned by playing (not the admin menu), called from btd_lobby\_progress::add_currency.
on_earned(amount)
{
	self add_stat("st_earned", amount);
	self btd_lobby\_challenges::on_earned(amount);
}

// Highest wave this player reached in one match. Also called when the player leaves early.
record_wave()
{
	if(!self can_count() || !isDefined(level.currentwave))
		return;
	self btd_lobby\_challenges::on_wave_reached();
	if(level.currentwave > self get_int("st_best_wave"))
	{
		self set_value("st_best_wave", level.currentwave);
		self.btd_currency_dirty = true;
	}
}

// At the end of a match for everyone who was there to the end (before the final save).
on_match_end()
{
	self record_wave();
	self add_stat("st_matches", 1);
	self btd_lobby\_challenges::on_match_end();
}

// Keeps the name in the file current, so the leaderboard can show it. Saved with the next save.
on_connect()
{
	if(!isDefined(self.btd_data) || !isDefined(self.btd_persist) || !self.btd_persist)
		return;
	name = clean_name(self.name);
	if(self get_str("name") != name)
	{
		self set_value("name", name);
		self.btd_currency_dirty = true;
	}
}

// Plain characters only: the name goes into a key=value file, a menu and a "value|name" line.
clean_name(name)
{
	allowed = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _.-[]()";
	out = "";
	i = 0;
	while(i < name.size && out.size < 24)
	{
		c = name[i];
		if(c == "^" && i + 1 < name.size && isSubStr("0123456789", name[i + 1]))
		{
			i += 2;	// colour code
			continue;
		}
		if(isSubStr(allowed, c))
			out += c;
		i++;
	}
	while(out.size > 0 && out[out.size - 1] == " ")
		out = getSubStr(out, 0, out.size - 1);
	if(out == "")
		out = "Player";
	return out;
}

//================================================================================================
// Menu (safe zone)
//================================================================================================

open_menu()
{
	self closeMenu();
	self show_page("kills");
	self openMenu(game["menu_btd_stats"]);
}

// Menu response: a category id, "me" or "back".
on_menu_response(response)
{
	if(response == "back")
	{
		self closeMenu();
		self btd_lobby\_lobby::open_upgrade_menu();
		return;
	}
	self show_page(response);
}

show_page(what)
{
	self clear_lines();
	if(what == "me")
		self show_mine();
	else
	{
		c = find_category(what);
		if(!isDefined(c))
			c = level.btd_lb_cats[0];
		self show_top(c);
	}
}

find_category(id)
{
	for(i = 0; i < level.btd_lb_cats.size; i++)
	{
		if(level.btd_lb_cats[i].id == id)
			return level.btd_lb_cats[i];
	}
	return undefined;
}

clear_lines()
{
	for(i = 0; i < 10; i++)
	{
		self setClientDvar("ui_btd_stn" + i, "");
		self setClientDvar("ui_btd_stv" + i, "");
	}
	self setClientDvar("ui_btd_st_foot", "");
}

set_line(i, left, right)
{
	self setClientDvar("ui_btd_stn" + i, left);
	self setClientDvar("ui_btd_stv" + i, right);
}

show_mine()
{
	self setClientDvar("ui_btd_st_title", "My statistics");

	if(!isDefined(self.btd_data) || !isDefined(self.btd_persist) || !self.btd_persist)
	{
		self set_line(0, "^1No valid GUID: statistics can't be saved.", "");
		return;
	}

	kills = self get_int("st_kills");
	deaths = self get_int("st_deaths");
	kd = "-";
	if(deaths > 0)
		kd = ratio(kills, deaths);
	else if(kills > 0)
		kd = "" + kills + ".0";

	class_name = btd_lobby\_classes::class_name(self get_str("class"));

	self set_line(0, "Level", "^3" + self btd_lobby\_progress::get_level());
	self set_line(1, "Class", "^3" + class_name);
	self set_line(2, "Zombie kills", "^3" + num(kills));
	self set_line(3, "Boss kills", "^3" + num(self get_int("st_boss")));
	self set_line(4, "Deaths", "^3" + num(deaths));
	self set_line(5, "Kills per death", "^3" + kd);
	self set_line(6, "Best wave", "^3" + num(self get_int("st_best_wave")));
	self set_line(7, "Matches played", "^3" + num(self get_int("st_matches")));
	self set_line(8, "Currency earned", "^3" + num(self get_int("st_earned")));
	self set_line(9, "Currency now", "^3" + num(self btd_lobby\_progress::get_currency()));
	self setClientDvar("ui_btd_st_foot", "Matches count when you stay until the end.");
}

show_top(c)
{
	self setClientDvar("ui_btd_st_title", "Top 10: " + c.title);

	data = read_leaderboard();
	if(!isDefined(data))
	{
		self set_line(0, "^7No leaderboard yet.", "");
		self setClientDvar("ui_btd_st_foot", "It is built by the server every few minutes.");
		return;
	}

	mine = clean_name(self.name);
	shown = 0;
	for(i = 0; i < 10; i++)
	{
		row = data[c.id + i];
		if(!isDefined(row))
			break;
		bar = find_char(row, "|");
		if(bar < 1)
			continue;
		value = int(getSubStr(row, 0, bar));
		name = getSubStr(row, bar + 1);

		color = "^7";
		if(name == mine)
			color = "^3";
		self set_line(shown, color + (i + 1) + ".  " + name, "^3" + value_text(c, value));
		shown++;
	}

	if(shown == 0)
		self set_line(0, "^7Nobody is on this list yet.", "");

	age = (getRealTime() - to_int(data["updated"])) / 60;
	if(age < 0)
		age = 0;
	self setClientDvar("ui_btd_st_foot", to_int(data["players"]) + " players ranked, updated " + int(age) + " min ago");
}

value_text(c, value)
{
	if(c.kind == "level")
		return "Level " + btd_lobby\_progress::level_for_xp(value);
	if(c.kind == "wave")
		return "Wave " + value;
	return num(value);
}

num(value)
{
	return btd_lobby\_progress::format_currency(value);
}

// a / b with one decimal, e.g. "3.4"
ratio(a, b)
{
	tenths = int((a * 10) / b);
	return "" + int(tenths / 10) + "." + (tenths % 10);
}

// The leaderboard file, read at most every 30 s per safe zone, however many players open the menu.
read_leaderboard()
{
	now = getRealTime();
	if(now - level.btd_lb_read >= 30 || now < level.btd_lb_read)
	{
		level.btd_lb_read = now;
		level.btd_lb = read_kv_file(level.btd_data_dir + "/leaderboard.txt");
	}
	if(isDefined(level.btd_lb) && !isDefined(level.btd_lb["updated"]))
		return undefined;
	return level.btd_lb;
}
