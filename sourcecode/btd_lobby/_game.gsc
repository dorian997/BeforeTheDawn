//================================================================================================
// File Name  : _game.gsc
// File Info  : Game (match) server. Lets in only players with a valid ticket from the safe zone,
//              applies their upgrades and the weapons they bought in the safe zone, publishes its state for the lobby every 5 s, and at the end
//              of the match saves earned currency and sends everyone back to the safe zone.
//
// Dvars:
//   btd_server_id           this server's id, set by the supervisor ("g<port>")
//   btd_lobby_address       ip:port of the safe zone
//   btd_require_ticket      1 = players without a ticket are sent to the lobby (default 1)
//   btd_currency_per_kill   currency per zombie kill (default 1)
//   btd_currency_per_wave   currency per wave reached (default 10)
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
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

main()
{
	level.btd_require_ticket = createdvar("btd_require_ticket", 1, 0, 1, "int");
	level.btd_currency_per_kill = createdvar("btd_currency_per_kill", 1, 0, 1000, "int");
	level.btd_currency_per_wave = createdvar("btd_currency_per_wave", 10, 0, 10000, "int");
	level.btd_match_slots = createdvar("btd_match_slots", 24, 1, 64, "int");
	level.btd_reconnect_time = createdvar("btd_reconnect_time", 60, 0, 600, "int");
	level.btd_dropped = [];	// player key -> getRealTime() until which their slot is kept

	if(level.btd_server_id == "")
		println("^1BTD game server: btd_server_id is not set, the lobby can't find this server");

	btd_lobby\_loadtest::init();

	thread heartbeat();
	thread onPlayerConnect();
	thread onGameEnded();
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

	self btd_lobby\_progress::create_level_hud();
	self thread apply_cash_bonus();
	self thread apply_armor();
	self thread btd_menus\buy_menu\_shop::saved_loadout_loop();	// weapons bought in the safe zone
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

// Extra starting money for the buy menu: +250 per level.
apply_cash_bonus()
{
	self endon("disconnect");

	bonus = self get_int("upg_cash") * 250;
	if(bonus <= 0)
		return;

	// The buy menu sets self.money when the player connects; wait for it.
	while(!isDefined(self.money))
		wait 0.05;

	self.money += bonus;
	self.startbudget += bonus;
	self iPrintLn("^2Start cash upgrade: +" + bonus);
}

// More health: +10 max health per level, applied at every spawn.
apply_armor()
{
	self endon("disconnect");

	extra = self get_int("upg_armor") * 10;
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

		kills = 0;
		if(isDefined(p.kills))
			kills = p.kills;

		waves_played = waves;
		if(isDefined(p.btd_join_wave))
			waves_played = waves - p.btd_join_wave;
		if(waves_played < 0)
			waves_played = 0;

		earned = kills * level.btd_currency_per_kill + waves_played * level.btd_currency_per_wave;
		earned = btd_lobby\_progress::scaled(earned);	// match difficulty
		p set_value("currency", p get_int("currency") + earned);
		if(p save_player())
			p iPrintLnBold("^2+" + earned + " currency ^7(" + kills + " kills, " + waves_played + " waves)");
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
