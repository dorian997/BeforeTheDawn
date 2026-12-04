//================================================================================================
// File Name  : _game.gsc
// File Info  : Game (match) server. Lets in only players with a valid ticket from the safe zone,
//              applies their upgrades, publishes its state for the lobby every 5 s, and at the end
//              of the match saves earned currency and sends everyone back to the safe zone.
//
// Dvars:
//   btd_server_id           this server's id, the same as in the lobby's btd_game_servers
//   btd_lobby_address       ip:port of the safe zone
//   btd_require_ticket      1 = players without a ticket are sent to the lobby (default 1)
//   btd_currency_per_kill   currency per zombie kill (default 1)
//   btd_currency_per_wave   currency per wave reached (default 10)
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

main()
{
	level.btd_require_ticket = createdvar("btd_require_ticket", 1, 0, 1, "int");
	level.btd_currency_per_kill = createdvar("btd_currency_per_kill", 1, 0, 1000, "int");
	level.btd_currency_per_wave = createdvar("btd_currency_per_wave", 10, 0, 10000, "int");

	if(level.btd_server_id == "")
		println("^1BTD game server: btd_server_id is not set, the lobby can't find this server");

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
	self load_player();

	if(level.btd_require_ticket && !self has_valid_ticket())
	{
		self.btd_persist = false;	// never save for a player who is being sent away
		self send_to_lobby("^1Join matches through the Safe Zone.");
		return;
	}

	self.btd_admitted = true;
	if(self.btd_persist)
	{
		// Use the ticket up so it can't be used twice.
		self set_value("ticket_server", "");
		self set_value("ticket_expires", 0);
		self set_value("last_server", level.btd_server_id);
		self save_player();
	}

	self btd_lobby\_progress::create_level_hud();
	self thread apply_cash_bonus();
	self thread apply_armor();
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

		state = "idle";
		if(game["state"] == "postgame")
			state = "ending";
		else if(count > 0)
			state = "in_match";

		data = [];
		data["state"] = state;
		data["players"] = "" + count;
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

		earned = kills * level.btd_currency_per_kill + waves * level.btd_currency_per_wave;
		p set_value("currency", p get_int("currency") + earned);
		if(p save_player())
			p iPrintLnBold("^2+" + earned + " currency ^7(" + kills + " kills, wave " + waves + ")");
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
