//================================================================================================
// File Name  : _lobbies.gsc
// File Info  : Safe zone: player lobbies and joining running matches.
//
//   - Players open the lobby browser at a gate (btd_queue entity / btd_lobby_gates dvar).
//   - "Create lobby" makes the player the leader and asks the supervisor for a game server right
//     away, so the server is loading while the group fills up.
//   - The leader starts the match (or it starts by itself when the lobby is full). Every member
//     gets a ticket and is sent to the server.
//   - "Running matches" lists matches that allow joining and have a free slot that is not
//     reserved. A player who joins plays from the next wave.
//
// Files (all inside btd_data_dir, shared with the supervisor and the game servers):
//   requests/<lobby>.txt   written here: map, active (0 = no longer needed)
//   assign/<lobby>.txt     written by the supervisor: state, server_id, address
//   running.txt            written by the supervisor: servers=g28961,g28962
//   servers/<id>.txt       written by each game server: state, players, slots, reserved, wave
//   reserve/<id>.txt       written here: <player key>=<ticket expiry>, read by the game server
//
// Dvars:
//   btd_match_map          map for new matches when btd_match_maps is empty ("" = supervisor's default)
//   (match settings and btd_match_maps: see btd_lobby\_match_settings.gsc)
//   btd_lobby_max_slots    largest lobby (default 4)
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

main()
{
	level.btd_match_map = getdvar("btd_match_map");
	level.btd_lobby_max_slots = createdvar("btd_lobby_max_slots", 4, 1, 16, "int");

	game["menu_btd_lobbies"] = "btd_lobbies";
	precacheMenu(game["menu_btd_lobbies"]);
	game["menu_btd_match_settings"] = "btd_match_settings";
	precacheMenu(game["menu_btd_match_settings"]);

	btd_lobby\_match_settings::init();

	level.btd_lobbies = [];
	level.btd_next_lobby = 1;
	level.btd_matches = [];		// struct per running game server, refreshed from files
	level.btd_match_info = [];	// server id -> what the lobby that started it allowed
	level.btd_reservations = [];	// server id -> array: player key -> ticket expiry
	level.btd_lobby_rows = 8;	// rows in the menu, must match btd_lobbies.menu
	level.btd_match_rows = 4;

	thread lobby_manager();
	thread read_matches();
	thread ui_refresh();
}

//================================================================================================
// Lobbies
//================================================================================================

find_lobby(id)
{
	for(i = 0; i < level.btd_lobbies.size; i++)
	{
		if(level.btd_lobbies[i].id == id)
			return level.btd_lobbies[i];
	}
	return undefined;
}

request_name(lobby)
{
	return "lobby" + lobby.id;
}

create_lobby()
{
	if(!self.btd_persist)
	{
		self iPrintLnBold("^1You need a valid GUID to play matches.");
		return;
	}

	self leave_lobby(false);

	lobby = spawnStruct();
	lobby.id = level.btd_next_lobby;
	level.btd_next_lobby++;
	lobby.leader = self;
	lobby.members = [];
	lobby.members[0] = self;
	lobby.slots = level.btd_lobby_max_slots;
	lobby.allow_join = true;
	lobby.start_requested = false;
	lobby.server_state = "starting";
	lobby.server_id = "";
	lobby.address = "";
	lobby.settings = btd_lobby\_match_settings::new_settings();
	lobby.version = 1;		// bumped on every settings change, echoed back by the supervisor
	lobby.server_version = "";
	lobby.created = getTime();
	lobby.request_written = getTime();
	level.btd_lobbies[level.btd_lobbies.size] = lobby;

	self.btd_lobby = lobby.id;
	write_request(lobby, true);

	self iPrintLnBold("^2Lobby created. ^7Your match server is starting.");
	logPrint("BTD lobby: " + self.name + " created lobby " + lobby.id + "\n");
}

join_lobby(lobby)
{
	if(!self.btd_persist)
	{
		self iPrintLnBold("^1You need a valid GUID to play matches.");
		return;
	}
	if(!isDefined(lobby))
	{
		self iPrintLnBold("^1That lobby is gone.");
		return;
	}
	if(isDefined(self.btd_lobby) && self.btd_lobby == lobby.id)
		return;
	if(lobby.members.size >= lobby.slots)
	{
		self iPrintLnBold("^1That lobby is full.");
		return;
	}

	self leave_lobby(false);
	lobby.members[lobby.members.size] = self;
	self.btd_lobby = lobby.id;
	lobby notify_members("^3" + self.name + " ^7joined the lobby (" + lobby.members.size + "/" + lobby.slots + ")");
}

leave_lobby(announce)
{
	if(!isDefined(self.btd_lobby))
		return;

	lobby = find_lobby(self.btd_lobby);
	self.btd_lobby = undefined;
	if(!isDefined(lobby))
		return;

	lobby.members = remove_player(lobby.members, self);
	if(announce)
		self iPrintLnBold("You left the lobby.");

	if(!lobby.members.size)
	{
		close_lobby(lobby);
		return;
	}

	if(lobby.leader == self)
	{
		lobby.leader = lobby.members[0];
		lobby.leader iPrintLnBold("^2You are now the lobby leader.");
	}
	lobby notify_members("^3" + self.name + " ^7left the lobby");
}

// Removes the lobby. The game server is only released if nobody was sent there.
close_lobby(lobby)
{
	write_request(lobby, false);
	out = [];
	for(i = 0; i < level.btd_lobbies.size; i++)
	{
		if(level.btd_lobbies[i] != lobby)
			out[out.size] = level.btd_lobbies[i];
	}
	level.btd_lobbies = out;
}

notify_members(message)
{
	for(i = 0; i < self.members.size; i++)
	{
		if(isDefined(self.members[i]))
			self.members[i] iPrintLn(message);
	}
}

// Drops members who disconnected.
prune_members(lobby)
{
	out = [];
	for(i = 0; i < lobby.members.size; i++)
	{
		p = lobby.members[i];
		if(isDefined(p) && isDefined(p.btd_lobby) && p.btd_lobby == lobby.id)
			out[out.size] = p;
	}
	lobby.members = out;
	if(out.size && (!isDefined(lobby.leader) || !isDefined(lobby.leader.btd_lobby) || lobby.leader.btd_lobby != lobby.id))
	{
		lobby.leader = out[0];
		lobby.leader iPrintLnBold("^2You are now the lobby leader.");
	}
}

write_request(lobby, active)
{
	data = [];
	data["active"] = "0";
	if(active)
	{
		data["active"] = "1";
		data["version"] = "" + lobby.version;
		if(level.btd_match_map != "")
			data["map"] = level.btd_match_map;
		data = btd_lobby\_match_settings::add_to_request(data, lobby.settings);
	}
	data["created"] = "" + getRealTime();
	write_kv_file(level.btd_data_dir + "/requests/" + request_name(lobby) + ".txt", data);
}

// Leader options, sent from the lobby menu.
leader_action(action)
{
	if(!isDefined(self.btd_lobby))
		return;
	lobby = find_lobby(self.btd_lobby);
	if(!isDefined(lobby))
		return;
	if(lobby.leader != self)
	{
		self iPrintLnBold("^1Only the lobby leader can do that.");
		return;
	}

	if(action == "start")
	{
		lobby.start_requested = true;
		if(lobby.server_state != "ready")
			lobby notify_members("Match starts as soon as the server is ready...");
	}
	else if(action == "slots")
	{
		slots = lobby.slots + 1;
		if(slots > level.btd_lobby_max_slots)
			slots = 1;
		if(slots < lobby.members.size)
			slots = lobby.members.size;
		lobby.slots = slots;
	}
	else if(action == "allowjoin")
	{
		lobby.allow_join = !lobby.allow_join;
	}
}

// "dec3" / "inc3" from the settings menu: change setting 3. Only the leader, only before start.
change_setting(response)
{
	if(!isDefined(self.btd_lobby))
		return;
	lobby = find_lobby(self.btd_lobby);
	if(!isDefined(lobby))
		return;
	if(lobby.leader != self)
	{
		self iPrintLnBold("^1Only the lobby leader can change the settings.");
		return;
	}

	dir = 1;
	if(getSubStr(response, 0, 3) == "dec")
		dir = -1;
	index = int(getSubStr(response, 3));

	lobby.settings = btd_lobby\_match_settings::change(lobby.settings, index, dir);
	lobby.version++;
	write_request(lobby, true);
	lobby.request_written = getTime();
}

lobby_manager()
{
	while(1)
	{
		wait 1;

		lobbies = level.btd_lobbies;
		for(i = 0; i < lobbies.size; i++)
		{
			lobby = lobbies[i];
			prune_members(lobby);
			if(!lobby.members.size)
			{
				close_lobby(lobby);
				continue;
			}

			// Keep the request fresh, the supervisor drops requests that stop being rewritten.
			if(getTime() - lobby.request_written > 30000)
			{
				write_request(lobby, true);
				lobby.request_written = getTime();
			}

			old_state = lobby.server_state;
			assign = read_kv_file(level.btd_data_dir + "/assign/" + request_name(lobby) + ".txt");
			if(isDefined(assign) && isDefined(assign["state"]))
			{
				lobby.server_state = assign["state"];
				lobby.server_id = "";
				lobby.address = "";
				lobby.server_version = "";
				if(isDefined(assign["version"]))
					lobby.server_version = assign["version"];
				if(isDefined(assign["server_id"]))
					lobby.server_id = assign["server_id"];
				if(isDefined(assign["address"]))
					lobby.address = assign["address"];
			}

			if(old_state != lobby.server_state)
			{
				if(lobby.server_state == "ready")
					lobby notify_members("^2Your match server is ready.");
				else if(lobby.server_state == "full")
					lobby notify_members("^3All match servers are busy, waiting for a free one...");
				else if(lobby.server_state == "failed")
					lobby notify_members("^1The match server failed to start, trying again...");
			}

			if(lobby.server_state != "ready" || !server_is_idle(lobby.server_id))
				continue;
			if(lobby.server_version != "" + lobby.version)
				continue;	// the server restarts with the new settings first

			if(lobby.start_requested || lobby.members.size >= lobby.slots)
				launch(lobby);
		}
	}
}

server_is_idle(id)
{
	if(id == "")
		return false;
	data = read_kv_file(server_path(id));
	if(!isDefined(data) || !isDefined(data["state"]))
		return false;
	if(getRealTime() - to_int(data["updated"]) > 20)
		return false;
	return (data["state"] == "idle");
}

launch(lobby)
{
	info = spawnStruct();
	info.allow_join = lobby.allow_join;
	info.slots = lobby.slots;
	info.name = "Match of " + lobby.leader.name;
	info.address = lobby.address;
	level.btd_match_info[lobby.server_id] = info;

	members = lobby.members;
	server_id = lobby.server_id;
	address = lobby.address;
	logPrint("BTD lobby: lobby " + lobby.id + " starts on " + server_id + " with " + members.size + " players\n");

	// Nobody is in the lobby any more; the server now lives as long as it has players.
	for(i = 0; i < members.size; i++)
		members[i].btd_lobby = undefined;
	close_lobby(lobby);

	for(i = 0; i < members.size; i++)
		members[i] send_with_ticket(server_id, address, "^2Match starting! ^7Joining...");
}

// Writes a ticket to the player's file and a reservation for the game server, then redirects.
send_with_ticket(server_id, address, message)
{
	expires = getRealTime() + level.btd_ticket_time;

	self set_value("ticket_server", server_id);
	self set_value("ticket_expires", expires);
	if(!self save_player())
	{
		self set_value("ticket_server", "");
		self iPrintLnBold("^1Could not save your match ticket, please try again.");
		return false;
	}

	add_reservation(server_id, self.btd_key, expires);
	self thread redirect(address, message);
	return true;
}

add_reservation(server_id, key, expires)
{
	now = getRealTime();
	old = level.btd_reservations[server_id];
	list = [];
	if(isDefined(old))
	{
		keys = getArrayKeys(old);
		for(i = 0; i < keys.size; i++)
		{
			if(old[keys[i]] >= now)
				list[keys[i]] = old[keys[i]];
		}
	}
	list[key] = expires;
	level.btd_reservations[server_id] = list;

	data = [];
	keys = getArrayKeys(list);
	for(i = 0; i < keys.size; i++)
		data[keys[i]] = "" + list[keys[i]];
	write_kv_file(level.btd_data_dir + "/reserve/" + server_id + ".txt", data);
}

// Tickets issued here that may not show in the server's heartbeat yet (it is up to 5 s old).
local_reserved(server_id)
{
	list = level.btd_reservations[server_id];
	if(!isDefined(list))
		return 0;
	now = getRealTime();
	count = 0;
	keys = getArrayKeys(list);
	for(i = 0; i < keys.size; i++)
	{
		if(list[keys[i]] >= now)
			count++;
	}
	return count;
}

//================================================================================================
// Running matches
//================================================================================================

read_matches()
{
	while(1)
	{
		matches = [];
		running = read_kv_file(level.btd_data_dir + "/running.txt");
		ids = [];
		if(isDefined(running) && isDefined(running["servers"]))
			ids = strTok(running["servers"], ",");

		now = getRealTime();
		for(i = 0; i < ids.size; i++)
		{
			data = read_kv_file(server_path(ids[i]));
			if(!isDefined(data) || !isDefined(data["state"]))
				continue;
			if(data["state"] != "in_match" || now - to_int(data["updated"]) > 20)
				continue;

			info = level.btd_match_info[ids[i]];
			if(!isDefined(info) || !info.allow_join)
				continue;	// unknown matches (e.g. after a safe zone restart) are not joinable

			m = spawnStruct();
			m.id = ids[i];
			m.name = info.name;
			m.players = to_int(data["players"]);
			m.wave = to_int(data["wave"]);
			m.slots = info.slots;
			if(to_int(data["slots"]) > 0 && to_int(data["slots"]) < m.slots)
				m.slots = to_int(data["slots"]);

			reserved = to_int(data["reserved"]);
			local = local_reserved(ids[i]);
			if(local > reserved)
				reserved = local;
			m.free = m.slots - m.players - reserved;
			matches[matches.size] = m;
		}
		level.btd_matches = matches;
		wait 2;
	}
}

join_match(index)
{
	if(!self.btd_persist)
	{
		self iPrintLnBold("^1You need a valid GUID to play matches.");
		return;
	}
	if(index >= level.btd_matches.size)
		return;

	m = level.btd_matches[index];
	if(m.free <= 0)
	{
		self iPrintLnBold("^1That match has no free slot.");
		return;
	}

	assign_address = get_server_address(m.id);
	if(assign_address == "")
	{
		self iPrintLnBold("^1Can't find that match server.");
		return;
	}

	self leave_lobby(false);
	m.free--;	// until the next refresh, so two quick clicks can't both take the last slot
	self send_with_ticket(m.id, assign_address, "^2Joining the match! ^7You play from the next wave.");
}

// The address comes from the supervisor's assignment and is remembered when the match starts.
get_server_address(id)
{
	if(isDefined(level.btd_match_info[id]) && isDefined(level.btd_match_info[id].address))
		return level.btd_match_info[id].address;
	return "";
}

//================================================================================================
// Menu
//================================================================================================

open_browser()
{
	self.btd_lb_page = 0;
	self.btd_ui = [];
	self update_ui();
	self openMenu(game["menu_btd_lobbies"]);
}

onLobbyMenuResponse(response)
{
	if(response == "open")
	{
		self.btd_lb_open = true;
		self update_ui();
		return;
	}
	if(response == "close")
	{
		self.btd_lb_open = undefined;
		return;
	}

	if(response == "create")
		self create_lobby();
	else if(response == "leave")
		self leave_lobby(true);
	else if(response == "start" || response == "slots" || response == "allowjoin")
		self leader_action(response);
	else if(response == "settings")
	{
		self update_ui();
		self openMenu(game["menu_btd_match_settings"]);
		return;
	}
	else if(response == "next")
		self.btd_lb_page++;
	else if(response == "prev" && self.btd_lb_page > 0)
		self.btd_lb_page--;
	else if(getSubStr(response, 0, 4) == "join")
	{
		row = int(getSubStr(response, 4));
		index = self.btd_lb_page * level.btd_lobby_rows + row;
		if(index < level.btd_lobbies.size)
			self join_lobby(level.btd_lobbies[index]);
	}
	else if(getSubStr(response, 0, 5) == "match")
	{
		self join_match(int(getSubStr(response, 5)));
	}

	self update_ui();
}

onSettingsMenuResponse(response)
{
	if(response == "open")
	{
		self.btd_set_open = true;
	}
	else if(response == "close")
	{
		self.btd_set_open = undefined;
		return;
	}
	else if(getSubStr(response, 0, 3) == "dec" || getSubStr(response, 0, 3) == "inc")
	{
		self change_setting(response);
	}
	self update_ui();
}

ui_refresh()
{
	while(1)
	{
		wait 1;
		players = level.players;
		for(i = 0; i < players.size; i++)
		{
			if(isDefined(players[i]) && (isDefined(players[i].btd_lb_open) || isDefined(players[i].btd_set_open)))
				players[i] update_ui();
		}
	}
}

// Sends a client dvar only when its text changed, to keep network traffic low.
set_ui(name, value)
{
	if(isDefined(self.btd_ui[name]) && self.btd_ui[name] == value)
		return;
	self.btd_ui[name] = value;
	self setClientDvar(name, value);
}

update_ui()
{
	if(!isDefined(self.btd_ui))
		self.btd_ui = [];
	if(!isDefined(self.btd_lb_page))
		self.btd_lb_page = 0;

	pages = int((level.btd_lobbies.size + level.btd_lobby_rows - 1) / level.btd_lobby_rows);
	if(pages < 1)
		pages = 1;
	if(self.btd_lb_page >= pages)
		self.btd_lb_page = pages - 1;

	for(row = 0; row < level.btd_lobby_rows; row++)
	{
		index = self.btd_lb_page * level.btd_lobby_rows + row;
		text = "";
		if(index < level.btd_lobbies.size)
		{
			l = level.btd_lobbies[index];
			text = "Lobby of " + l.leader.name + "^7   " + l.members.size + "/" + l.slots + "   " + btd_lobby\_match_settings::summary(l.settings);
			if(!l.allow_join)
				text += "   (closed after start)";
			if(isDefined(self.btd_lobby) && self.btd_lobby == l.id)
				text = "^2> ^7" + text;
		}
		self set_ui("ui_btd_lb" + row, text);
	}
	self set_ui("ui_btd_lb_page", "Page " + (self.btd_lb_page + 1) + "/" + pages);

	for(row = 0; row < level.btd_match_rows; row++)
	{
		text = "";
		if(row < level.btd_matches.size)
		{
			m = level.btd_matches[row];
			text = m.name + "^7   wave " + m.wave + "   " + m.players + "/" + m.slots;
			if(m.free > 0)
				text += "   ^2" + m.free + " free";
			else
				text += "   ^1full";
		}
		self set_ui("ui_btd_mt" + row, text);
	}

	in_lobby = "0";
	my_lobby = undefined;
	leader = "0";
	my = "";
	members = "";
	if(isDefined(self.btd_lobby))
	{
		l = find_lobby(self.btd_lobby);
		if(isDefined(l))
		{
			my_lobby = l;
			in_lobby = "1";
			if(l.leader == self)
				leader = "1";

			server = "server starting...";
			if(l.server_state == "ready" && l.server_version != "" + l.version)
				server = "server applying settings...";
			else if(l.server_state == "ready")
				server = "^2server ready";
			else if(l.server_state == "full")
				server = "^3waiting for a free server";
			else if(l.server_state == "failed")
				server = "^1server failed, retrying";

			join = "off";
			if(l.allow_join)
				join = "on";

			my = l.members.size + "/" + l.slots + " players^7, join during match: " + join + "^7, " + server;
			for(i = 0; i < l.members.size; i++)
			{
				if(i > 0)
					members += "^7, ";
				members += l.members[i].name;
			}
		}
	}
	// Match settings of the player's lobby (the settings menu shows them, the leader changes them).
	for(i = 0; i < level.btd_ms.size; i++)
	{
		text = "";
		if(isDefined(my_lobby))
			text = btd_lobby\_match_settings::row_text(my_lobby.settings, i);
		self set_ui("ui_btd_set" + i, text);
	}
	reward = "";
	if(isDefined(my_lobby))
		reward = btd_lobby\_match_settings::reward_text(my_lobby.settings);
	self set_ui("ui_btd_reward", reward);

	self set_ui("ui_btd_inlobby", in_lobby);
	self set_ui("ui_btd_leader", leader);
	self set_ui("ui_btd_my", my);
	self set_ui("ui_btd_members", members);
}

remove_player(list, player)
{
	out = [];
	for(i = 0; i < list.size; i++)
	{
		if(isDefined(list[i]) && list[i] != player)
			out[out.size] = list[i];
	}
	return out;
}
