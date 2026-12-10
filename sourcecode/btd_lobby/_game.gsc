//================================================================================================
// File Name  : _game.gsc
// File Info  : Game (match) server. Lets in only players with a valid ticket from the safe zone,
//              applies their upgrades and the weapons they bought in the safe zone, publishes its state for the lobby every 5 s, and at the end
//              of the match pays the wave bonus, saves currency and sends everyone back to the safe zone.
//              Currency per kill is paid right away (btd_lobby\_progress.gsc) and saved every 10 s.
//
// Dvars:
//   btd_server_id           this server's id, set by the supervisor ("g<port>")
//   btd_lobby_address       ip:port of the safe zone
//   btd_require_ticket      1 = players without a ticket are sent to the lobby (default 1)
//   btd_currency_per_kill   currency per zombie kill (default 10, see _progress.gsc)
//   btd_currency_per_wave   currency per wave played, paid at the end (default 25)
//   btd_match_slots         most players in one match, also for joining a running match (default 24)
//   btd_reconnect_time      seconds a player who dropped out keeps their slot (default 60)
//   btd_loadtest_bots       load test only: bots that start the waves (see _loadtest.gsc)
//
// The heartbeat (btd_data/servers/<id>.txt) also tells the safe zone how many slots are free:
//   slots     btd_match_slots
//   reserved  tickets on their way here (btd_data/reserve/<id>.txt, written by the safe zone)
//             plus players who dropped out and may reconnect
//   wave      current wave
//   zombies   zombies alive right now (the monitoring console uses it to estimate the cost per zombie)
//   frame_*   avg/max frame ms, % over 50 ms, fps, wall clock fps; only while btd_perflog > 0 (console performance monitoring)
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

main()
{
	level.btd_require_ticket = createdvar("btd_require_ticket", 1, 0, 1, "int");
	level.btd_match_slots = createdvar("btd_match_slots", 24, 1, 64, "int");
	level.btd_reconnect_time = createdvar("btd_reconnect_time", 60, 0, 600, "int");
	level.btd_dropped = [];	// player key -> getRealTime() until which their slot is kept

	if(level.btd_server_id == "")
		println("^1BTD game server: btd_server_id is not set, the lobby can't find this server");

	btd_lobby\_loadtest::init();

	set_server_name();
	thread heartbeat();
	thread challenge_waves();
	thread onPlayerConnect();
	thread onGameEnded();
}

// Browser name "<btd_host_prefix><map name>". The supervisor sets btd_host_prefix (and the first
// sv_hostname); this runs on every map load, so the name follows the map. Empty prefix = untouched.
set_server_name()
{
	prefix = getdvar("btd_host_prefix");
	if(prefix == "")
		return;
	setDvar("sv_hostname", prefix + map_title(getdvar("mapname")));
}

// Readable map name: GameBanana maps from btd_data/maps/installed.txt, then the stock titles.
map_title(map)
{
	data = read_kv_file(level.btd_data_dir + "/maps/installed.txt");
	if(isDefined(data))
	{
		count = to_int(data["count"]);
		for(i = 0; i < count; i++)
		{
			if(isDefined(data["map" + i]) && data["map" + i] == map && isDefined(data["name" + i]) && data["name" + i] != "")
				return data["name" + i];
		}
	}
	titles = [];
	titles["mp_convoy"] = "Ambush";
	titles["mp_backlot"] = "Backlot";
	titles["mp_bloc"] = "Bloc";
	titles["mp_bog"] = "Bog";
	titles["mp_broadcast"] = "Broadcast";
	titles["mp_carentan"] = "Chinatown";
	titles["mp_countdown"] = "Countdown";
	titles["mp_crash"] = "Crash";
	titles["mp_creek"] = "Creek";
	titles["mp_crossfire"] = "Crossfire";
	titles["mp_citystreets"] = "District";
	titles["mp_farm"] = "Downpour";
	titles["mp_killhouse"] = "Killhouse";
	titles["mp_overgrown"] = "Overgrown";
	titles["mp_pipeline"] = "Pipeline";
	titles["mp_shipment"] = "Shipment";
	titles["mp_showdown"] = "Showdown";
	titles["mp_strike"] = "Strike";
	titles["mp_vacant"] = "Vacant";
	titles["mp_cargoship"] = "Wet Work";
	titles["mp_crash_snow"] = "Winter Crash";
	if(isDefined(titles[map]))
		return titles[map];
	return map;
}

// Every player who is alive when a wave is defeated survived it (challenges: "Survive N waves").
challenge_waves()
{
	while(1)
	{
		level waittill("wave_end");
		players = level.players;
		for(i = 0; i < players.size; i++)
		{
			p = players[i];
			if(!isDefined(p) || !isDefined(p.btd_admitted) || !p.btd_admitted)
				continue;
			if(!isDefined(p.sessionstate) || p.sessionstate != "playing")
				continue;
			p btd_lobby\_challenges::on_wave_survived();
		}
	}
}

onPlayerConnect()
{
	while(1)
	{
		level waittill("connected", player);
		player thread playerConnected();
	}
}

playerConnected()
{
	self endon("disconnect");

	self.btd_admitted = false;
	if(self btd_lobby\_loadtest::is_bot())
	{
		self.btd_persist = false;
		self thread btd_lobby\_loadtest::bot_play();
		return;
	}
	self load_player();

	reconnecting = self is_reconnecting();
	if(level.btd_require_ticket && !reconnecting && !self has_valid_ticket())
	{
		self.btd_persist = false;	// never save for a player who is being sent away
		self send_to_lobby("^1Join matches through the Safe Zone.");
		return;
	}

	// The safe zone only sends players when there is room, but two players can race for the
	// last slot. This server has the final word.
	if(!reconnecting && admitted_count() >= level.btd_match_slots)
	{
		self.btd_persist = false;
		self send_to_lobby("^1This match is full.");
		return;
	}

	self.btd_admitted = true;
	if(reconnecting)
		level.btd_dropped[self.btd_key] = undefined;

	// Currency per wave only counts the waves this player was here for.
	self.btd_join_wave = 0;
	if(isDefined(level.currentwave))
		self.btd_join_wave = level.currentwave;
	if(reconnecting && isDefined(self.btd_data["join_wave"]))
		self.btd_join_wave = self get_int("join_wave");

	if(self.btd_persist)
	{
		// Use the ticket up so it can't be used twice.
		self set_value("ticket_server", "");
		self set_value("ticket_expires", 0);
		self set_value("last_server", level.btd_server_id);
		self set_value("join_wave", self.btd_join_wave);
		self save_player();
	}

	self thread onAdmittedDisconnect();
	self btd_lobby\_stats::on_connect();	// name for the leaderboard

	self.btd_match_earned = 0;	// currency from kills this match, for the end of match message
	self thread btd_lobby\_progress::currency_save_loop();
	self btd_lobby\_progress::create_level_hud();
	self thread btd_lobby\_progress::apply_prestige_badge();
	self thread apply_armor();
	self thread btd_menus\buy_menu\_shop::saved_loadout_loop();	// weapons bought in the safe zone
	self thread btd_lobby\_abilities::player_init();	// class abilities
	self thread btd_lobby\_cosmetics::player_init();	// trail and title
	self setClientDvar("ui_btd_trade", "0");	// trading is a safe zone feature: hide the trader's Trade button
	self thread btd_lobby\_social::player_connected();	// party record, presence
}

admitted_count()
{
	count = 0;
	for(i = 0; i < level.players.size; i++)
	{
		if(isDefined(level.players[i].btd_admitted) && level.players[i].btd_admitted)
			count++;
	}
	return count;
}

// A player who dropped out of this match a moment ago may come back without a new ticket.
is_reconnecting()
{
	if(!self.btd_persist)
		return false;
	if(!isDefined(level.btd_dropped[self.btd_key]))
		return false;
	return (level.btd_dropped[self.btd_key] >= getRealTime());
}

onAdmittedDisconnect()
{
	key = self.btd_key;
	persist = self.btd_persist;
	self waittill("disconnect");

	if(!persist || level.btd_reconnect_time <= 0)
		return;
	if(isDefined(game["state"]) && game["state"] == "postgame")
		return;

	level.btd_dropped[key] = getRealTime() + level.btd_reconnect_time;
}

// Slots that are promised but not taken yet: tickets the safe zone issued for this server that
// haven't arrived, and players who dropped out and may reconnect.
reserved_count()
{
	now = getRealTime();
	count = 0;

	admitted = [];
	for(i = 0; i < level.players.size; i++)
	{
		p = level.players[i];
		if(isDefined(p.btd_admitted) && p.btd_admitted && isDefined(p.btd_key))
			admitted[p.btd_key] = true;
	}

	tickets = read_kv_file(level.btd_data_dir + "/reserve/" + level.btd_server_id + ".txt");
	if(isDefined(tickets))
	{
		keys = getArrayKeys(tickets);
		for(i = 0; i < keys.size; i++)
		{
			if(to_int(tickets[keys[i]]) >= now && !isDefined(admitted[keys[i]]))
				count++;
		}
	}

	keys = getArrayKeys(level.btd_dropped);
	for(i = 0; i < keys.size; i++)
	{
		if(!isDefined(level.btd_dropped[keys[i]]))
			continue;
		if(level.btd_dropped[keys[i]] >= now && !isDefined(admitted[keys[i]]))
			count++;
	}

	return count;
}

has_valid_ticket()
{
	if(!self.btd_persist)
		return false;
	if(self get_str("ticket_server") != level.btd_server_id)
		return false;
	if(self get_int("ticket_expires") < getRealTime())
		return false;
	return true;
}

// More health: +10 max health per level, applied at every spawn.
apply_armor()
{
	self endon("disconnect");

	extra = self get_int("upg_armor") * 10 + self btd_lobby\_progress::get_prestige() * level.btd_prestige_health;
	if(self btd_lobby\_prestige_items::dawn_bearer())
		extra += 10;	// Prestige 10
	if(extra <= 0)
		return;

	while(1)
	{
		self waittill("spawned_player");
		waittillframeend;
		self.maxhealth = 100 + extra;
		self.health = self.maxhealth;
	}
}

heartbeat()
{
	if(level.btd_server_id == "")
		return;

	// This runs from gametype init, before _globallogic creates level.players.
	while(!isDefined(level.players))
		wait 0.05;

	while(1)
	{
		count = 0;
		for(i = 0; i < level.players.size; i++)
		{
			if(isDefined(level.players[i].btd_admitted) && level.players[i].btd_admitted)
				count++;
		}

		bots = btd_lobby\_loadtest::bot_count();
		count += bots;

		state = "idle";
		if(game["state"] == "postgame")
			state = "ending";
		else if(count > 0)
			state = "in_match";

		wave = 0;
		if(isDefined(level.currentwave))
			wave = level.currentwave;

		data = [];
		data["state"] = state;
		data["players"] = "" + count;
		data["bots"] = "" + bots;
		data["slots"] = "" + level.btd_match_slots;
		data["reserved"] = "" + reserved_count();
		data["wave"] = "" + wave;
		zombies = 0;
		if(isDefined(level.zombies))
			zombies = level.zombies.size;
		data["zombies"] = "" + zombies;
		// frame statistics, only while the frame probe (btd_perflog > 0) is on and has a fresh window
		if(isDefined(level.btd_perf_stamp) && getRealTime() - level.btd_perf_stamp < 60)
		{
			data["frame_avg"] = "" + level.btd_perf_avg;
			data["frame_max"] = "" + level.btd_perf_max;
			data["frame_over"] = "" + level.btd_perf_over;
			data["frame_fps"] = "" + level.btd_perf_fps;
			data["frame_rfps"] = "" + level.btd_perf_rfps;
		}
		data["updated"] = "" + getRealTime();
		write_kv_file(server_path(level.btd_server_id), data);

		wait 5;
	}
}

onGameEnded()
{
	level waittill("game_ended");

	waves = level.currentwave;
	if(!isDefined(waves))
		waves = 0;

	players = level.players;
	for(i = 0; i < players.size; i++)
	{
		p = players[i];
		if(!isDefined(p.btd_admitted) || !p.btd_admitted || !p.btd_persist)
			continue;

		from_kills = 0;
		if(isDefined(p.btd_match_earned))
			from_kills = p.btd_match_earned;

		waves_played = waves;
		if(isDefined(p.btd_join_wave))
			waves_played = waves - p.btd_join_wave;
		if(waves_played < 0)
			waves_played = 0;

		p btd_lobby\_stats::on_match_end();	// matches played, best wave
		bonus = btd_lobby\_progress::scaled(waves_played * level.btd_currency_per_wave);	// match difficulty
		p btd_lobby\_progress::add_currency(bonus);
		earned = from_kills + bonus;
		if(p btd_lobby\_progress::save_currency())
			p iPrintLnBold("^2+" + btd_lobby\_progress::format_currency(earned) + " currency ^7this match (" + btd_lobby\_progress::format_currency(bonus) + " wave bonus)");
		else
			p iPrintLnBold("^1Saving your currency failed.");
	}

	// Let the scoreboard show for a moment, then send everyone back.
	wait 6;

	players = level.players;
	for(i = 0; i < players.size; i++)
	{
		if(isDefined(players[i]))
			players[i] send_to_lobby("Back to the ^2Safe Zone^7...");
	}
}
