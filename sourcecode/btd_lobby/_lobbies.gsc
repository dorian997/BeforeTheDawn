//================================================================================================
// File Name  : _lobbies.gsc
// File Info  : Safe zone: player lobbies and joining running matches.
//
//   - Players open the lobby browser at a gate (btd_queue entity / btd_lobby_gates dvar).
//   - "Create lobby" makes the player the leader. No game server runs yet; the leader picks the
//     match settings while the group fills up.
//   - "Start match" locks the settings and asks the supervisor for a game server started with
//     them. Every member sees a "waiting for the server" screen; once the server is up, every
//     member gets a ticket and is sent there together. The leader can cancel while it starts.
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
//   btd_lobby_max_slots    largest lobby, also the size of a new lobby (default 24)
//   btd_match_start_timeout  seconds to wait for a started game server before giving up (default 180)
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

main()
{
	level.btd_match_map = getdvar("btd_match_map");
	level.btd_lobby_max_slots = createdvar("btd_lobby_max_slots", 24, 1, 64, "int");
	level.btd_match_start_timeout = createdvar("btd_match_start_timeout", 180, 30, 900, "int");
	level.btd_match_queue_timeout = createdvar("btd_match_queue_timeout", 900, 60, 7200, "int");

	game["menu_btd_lobbies"] = "btd_lobbies";
	precacheMenu(game["menu_btd_lobbies"]);
	game["menu_btd_match_settings"] = "btd_match_settings";
	precacheMenu(game["menu_btd_match_settings"]);
	game["menu_btd_match_wait"] = "btd_match_wait";
	precacheMenu(game["menu_btd_match_wait"]);

	btd_lobby\_match_settings::init();
	btd_lobby\_maps::init_maps();
	level.btd_lobbies = [];
	level.btd_next_lobby = 1;
	level.btd_matches = [];		// struct per running game server, refreshed from files
	level.btd_match_info = [];	// server id -> what the lobby that started it allowed
	level.btd_reservations = [];	// server id -> array: player key -> ticket expiry
	level.btd_lobby_rows = 8;	// rows in the menu, must match btd_lobbies.menu
	level.btd_match_rows = 4;

	// After the arrays above: the zone threads read level.btd_lobbies right away.
	btd_lobby\_zones::init_zones();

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

// A new name for every start: unique across safe zones (port), safe zone restarts (real time)
// and earlier starts of the same lobby, so a cancelled start never hands out its old server.
request_name(lobby)
{
	return lobby.request;
}

new_request_name(lobby)
{
	return "z" + getdvar("net_port") + "_" + getRealTime() + "_" + lobby.id;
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
	lobby.remote = [];		// members on other safe zones, kept by btd_lobby\_zones.gsc
	lobby.slots = level.btd_lobby_max_slots;
	lobby.allow_join = true;
	lobby.match_slots = lobby.slots;
	lobby.queue_pos = 0;
	lobby.starting = false;		// true from "Start match" until the members are sent
	lobby.start_time = 0;
	lobby.server_state = "";
	lobby.server_id = "";
	lobby.address = "";
	lobby.settings = btd_lobby\_match_settings::new_settings();
	lobby.party_leaders = [];	// keys of the party leaders in the lobby, see _social.gsc
	lobby.party_waiting = [];	// party members who are on a safe zone but not in the lobby (yet)
	lobby.party_wait = [];		// their names
	lobby.party_reserved = 0;	// places kept for them
	lobby.created = getTime();
	lobby.request_written = 0;
	lobby.request = "";
	level.btd_lobbies[level.btd_lobbies.size] = lobby;

	self.btd_lobby = lobby.id;

	self iPrintLnBold("^2Lobby created. ^7Pick the match settings, then press Start match.");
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
	if(member_count(lobby) >= lobby.slots)
	{
		self iPrintLnBold("^1That lobby is full.");
		return;
	}
	if(lobby.starting && !lobby.allow_join)
	{
		self iPrintLnBold("^1That lobby is already starting its match.");
		return;
	}
	blocked = self btd_lobby\_social::join_block(lobby);	// room for the party, places kept for a party
	if(blocked != "")
	{
		self iPrintLnBold(blocked);
		return;
	}

	self leave_lobby(false);
	lobby.members[lobby.members.size] = self;
	self.btd_lobby = lobby.id;
	lobby notify_members("^3" + self.name + " ^7joined the lobby (" + member_count(lobby) + "/" + lobby.slots + ")");
	if(lobby.starting)
		self open_wait_screen();
}

leave_lobby(announce)
{
	if(isDefined(self.btd_rlobby))
	{
		// In a lobby on another zone: just stop being listed there.
		self.btd_rlobby = undefined;
		if(announce)
			self iPrintLnBold("You left the lobby.");
		return;
	}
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
	if(lobby.starting)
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
		if(level.btd_match_map != "")
			data["map"] = level.btd_match_map;
		data = btd_lobby\_match_settings::add_to_request(data, lobby.settings);
		data["slots"] = "" + lobby.match_slots;
		data["players"] = "" + member_count(lobby);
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
		if(lobby.starting)
			return;
		blocked = btd_lobby\_social::start_block(lobby);	// party members still on their way
		if(blocked != "")
		{
			self iPrintLnBold(blocked);
			return;
		}
		start_server(lobby);
	}
	else if(action == "cancel")
	{
		if(lobby.starting)
			cancel_start(lobby, "^3The leader cancelled the start.");
	}
	else if((action == "slots" || action == "allowjoin") && lobby.starting)
	{
		self iPrintLnBold("^1The lobby is locked while the server starts. Cancel to change it.");
	}
	else if(action == "slots")
	{
		lobby.slots = next_slots(lobby.slots, member_count(lobby) + lobby.party_reserved);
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
	if(lobby.starting)
	{
		self iPrintLnBold("^1The settings are locked while the server starts. Cancel to change them.");
		return;
	}

	dir = 1;
	if(getSubStr(response, 0, 3) == "dec")
		dir = -1;
	index = int(getSubStr(response, 3));

	lobby.settings = btd_lobby\_match_settings::change(lobby.settings, index, dir);
}

// "Start match": the settings are locked and written into the request, the supervisor starts a
// game server with them. Members wait on the wait screen until it is up.
start_server(lobby)
{
	lobby.starting = true;
	lobby.start_time = getTime();
	lobby.queue_start = undefined;
	lobby.queue_pos = 0;
	// The server is only as big as it has to be: without late join only the members play.
	lobby.match_slots = lobby.slots;
	if(!lobby.allow_join)
		lobby.match_slots = member_count(lobby);
	lobby.request = new_request_name(lobby);
	lobby.server_state = "starting";
	lobby.server_id = "";
	lobby.address = "";
	write_request(lobby, true);
	lobby.request_written = getTime();

	logPrint("BTD lobby: lobby " + lobby.id + " asks for a server: " + btd_lobby\_match_settings::summary(lobby.settings) + "\n");
	lobby notify_members("^2Starting the match server...");
	for(i = 0; i < lobby.members.size; i++)
	{
		if(isDefined(lobby.members[i]))
			lobby.members[i] open_wait_screen();
	}
}

// Back to the lobby: the request is released (the supervisor stops the empty server).
cancel_start(lobby, message)
{
	write_request(lobby, false);
	lobby.starting = false;
	lobby.server_state = "";
	lobby.server_id = "";
	lobby.address = "";
	lobby notify_members(message);
	for(i = 0; i < lobby.members.size; i++)
	{
		p = lobby.members[i];
		if(isDefined(p) && isDefined(p.btd_wait_open))
		{
			p.btd_wait_open = undefined;
			p closeMenu();
		}
	}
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

			btd_lobby\_maps::check_pending(lobby);
			if(!lobby.starting)
				continue;

			// Waiting in the queue for a free server (or for machine resources) does not count as
			// "the server did not start"; the queue has its own, longer limit.
			if(lobby.server_state == "waiting" || lobby.server_state == "full")
			{
				if(!isDefined(lobby.queue_start))
					lobby.queue_start = getTime();
				lobby.start_time = getTime();
				if(getTime() - lobby.queue_start > level.btd_match_queue_timeout * 1000)
				{
					logPrint("BTD lobby: lobby " + lobby.id + " gave up waiting in the server queue\n");
					cancel_start(lobby, "^1No match server became free in time. Press Start match to try again.");
					continue;
				}
			}
			else
				lobby.queue_start = undefined;

			if(getTime() - lobby.start_time > level.btd_match_start_timeout * 1000)
			{
				logPrint("BTD lobby: lobby " + lobby.id + " gave up waiting for a server (" + lobby.server_state + ")\n");
				cancel_start(lobby, "^1The match server did not start in time. Press Start match to try again.");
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
				lobby.queue_pos = to_int(assign["queue"]);
				lobby.server_id = "";
				lobby.address = "";
				if(isDefined(assign["server_id"]))
					lobby.server_id = assign["server_id"];
				if(isDefined(assign["address"]))
					lobby.address = assign["address"];
			}

			if(old_state != lobby.server_state)
			{
				if(lobby.server_state == "full")
					lobby notify_members("^3All match servers are busy, waiting for a free one...");
				else if(lobby.server_state == "waiting")
					lobby notify_members("^3The machine is busy, your match is in the queue and starts when there is room.");
				else if(lobby.server_state == "failed")
					lobby notify_members("^1The match server failed to start, trying again...");
			}

			if(lobby.server_state == "ready" && server_is_idle(lobby.server_id))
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

	// Members on other zones: reserve their slots; their zones send them (btd_lobby\_zones.gsc).
	btd_lobby\_zones::record_launch(lobby, server_id, address);

	// Nobody is in the lobby any more; the server now lives as long as it has players.
	for(i = 0; i < members.size; i++)
	{
		members[i].btd_lobby = undefined;
		members[i].btd_wait_open = undefined;
	}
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
	self thread redirect(address, message, server_password(server_id));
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
	else if(response == "party")
	{
		self btd_lobby\_social::open_menu();	// friends and party
		return;
	}
	else if(response == "leave")
	{
		self btd_lobby\_social::manual_leave();
		self leave_lobby(true);
	}
	else if(response == "start" || response == "cancel" || response == "slots" || response == "allowjoin")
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
		else if(index - level.btd_lobbies.size < level.btd_remote_lobbies.size)
			self btd_lobby\_zones::join_remote(level.btd_remote_lobbies[index - level.btd_lobbies.size]);
	}
	else if(getSubStr(response, 0, 5) == "match")
	{
		self join_match(int(getSubStr(response, 5)));
	}

	self update_ui();
}

open_wait_screen()
{
	self.btd_wait_open = true;
	self update_ui();
	self openMenu(game["menu_btd_match_wait"]);
}

// Wait screen buttons: "cancel" (leader), "leave". Esc only hides the screen; the lobby
// browser shows the same status and the player is still sent when the server is up.
onWaitMenuResponse(response)
{
	if(response == "open")
		self.btd_wait_open = true;
	else if(response == "close")
	{
		self.btd_wait_open = undefined;
		return;
	}
	else if(response == "cancel")
		self leader_action("cancel");
	else if(response == "leave")
	{
		self.btd_wait_open = undefined;
		self btd_lobby\_social::manual_leave();
		self leave_lobby(true);
		self closeMenu();
		return;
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
	else if(response == "browse")
	{
		self btd_lobby\_maps::open_browser();
		return;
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
			if(isDefined(players[i]) && (isDefined(players[i].btd_lb_open) || isDefined(players[i].btd_set_open) || isDefined(players[i].btd_wait_open)))
				players[i] update_ui();
			if(isDefined(players[i]) && isDefined(players[i].btd_gb_open))
				players[i] btd_lobby\_maps::update_ui();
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

	// This zone's lobbies first, then the ones on other safe zones (btd_lobby\_zones.gsc).
	total = level.btd_lobbies.size + level.btd_remote_lobbies.size;
	pages = int((total + level.btd_lobby_rows - 1) / level.btd_lobby_rows);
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
			text = "Lobby of " + l.leader btd_lobby\_progress::prestige_tag() + l.leader.name + "^7   " + member_count(l) + "/" + l.slots + "   " + btd_lobby\_match_settings::summary(l.settings);
			if(!l.allow_join)
				text += "   (closed after start)";
			if(l.starting)
				text += "   ^3(starting)";
			if(isDefined(self.btd_lobby) && self.btd_lobby == l.id)
				text = "^2> ^7" + text;
		}
		else if(index < total)
			text = self btd_lobby\_zones::row_text(level.btd_remote_lobbies[index - level.btd_lobbies.size]);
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
	locked = "0";
	wait_text = "";
	wait_time = "";
	my_lobby = undefined;
	my_settings = undefined;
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
			if(l.starting)
			{
				locked = "1";
				wait_text = wait_status(l);
				secs = int((getTime() - l.start_time) / 1000);
				left = level.btd_match_start_timeout - secs;
				if(left < 0)
					left = 0;
				wait_time = "Waiting " + format_time(secs) + "   (gives up in " + format_time(left) + ")";
			}

			server = wait_status(l);

			join = "off";
			if(l.allow_join)
				join = "on";

			my_settings = l.settings;
			my = member_count(l) + "/" + l.slots + " players^7, join during match: " + join + "^7, " + server;
			names = [];
			for(i = 0; i < l.members.size; i++)
			{
				if(isDefined(l.members[i]))
					names[names.size] = l.members[i] btd_lobby\_progress::prestige_tag() + l.members[i].name;
			}
			for(i = 0; i < l.remote.size; i++)
				names[names.size] = "^5" + l.remote[i].name;
			members = members_text(names);
		}
	}
	else if(isDefined(self.btd_rlobby))
	{
		// In a lobby on another safe zone: show what that zone publishes (read only).
		in_lobby = "1";
		v = self btd_lobby\_zones::remote_view();
		if(isDefined(v))
		{
			my = v.my;
			members = v.members;
			my_settings = v.settings;
			if(v.starting)
			{
				locked = "1";
				wait_text = v.status;
			}
		}
		else
			my = "^5[" + self.btd_rlobby.zone_name + "]^7 joining...";
	}
	// Match settings of the player's lobby (the settings menu shows them, the leader changes them).
	for(i = 0; i < level.btd_ms.size; i++)
	{
		text = "";
		if(isDefined(my_settings))
			text = btd_lobby\_match_settings::row_text(my_settings, i);
		self set_ui("ui_btd_set" + i, text);
	}
	for(i = level.btd_ms.size; i < 16; i++)
		self set_ui("ui_btd_set" + i, "");
	reward = "";
	if(isDefined(my_settings))
		reward = btd_lobby\_match_settings::reward_text(my_settings);
	self set_ui("ui_btd_reward", reward);

	self set_ui("ui_btd_locked", locked);
	self set_ui("ui_btd_wait", wait_text);
	self set_ui("ui_btd_wait_time", wait_time);
	self set_ui("ui_btd_inlobby", in_lobby);
	self set_ui("ui_btd_leader", leader);
	self set_ui("ui_btd_my", my);
	self set_ui("ui_btd_members", members);
}

// "Change slots" steps through 2, 4, 6, 8, 12, 16, 24 (and the max), never below the members.
next_slots(current, members)
{
	steps = [];
	steps[0] = 2;
	steps[1] = 4;
	steps[2] = 6;
	steps[3] = 8;
	steps[4] = 12;
	steps[5] = 16;
	steps[6] = 24;
	steps[7] = 32;
	steps[8] = 64;
	nxt = 0;
	for(i = 0; i < steps.size; i++)
	{
		if(steps[i] > current && steps[i] <= level.btd_lobby_max_slots)
		{
			nxt = steps[i];
			break;
		}
	}
	if(!nxt && current < level.btd_lobby_max_slots)
		nxt = level.btd_lobby_max_slots;
	if(!nxt)
		nxt = 2;	// wrap around
	if(nxt < members)
		nxt = members;
	if(nxt < 1)
		nxt = 1;
	return nxt;
}

// Member names for the one-line UI text: as many as fit, then "+N more" (24 names don't fit).
members_text(names)
{
	text = "";
	limit = 90;		// visible characters in the 460 wide line
	shown = 0;
	visible = 0;
	for(i = 0; i < names.size; i++)
	{
		n = names[i];
		len = strip_colors_len(n);
		if(shown > 0 && visible + len + 2 > limit)
			break;
		if(shown > 0)
		{
			text += "^7, ";
			visible += 2;
		}
		text += n;
		visible += len;
		shown++;
	}
	if(shown < names.size)
		text += "^7  +" + (names.size - shown) + " more";
	return text;
}

// Length without ^ color codes.
strip_colors_len(text)
{
	len = 0;
	for(i = 0; i < text.size; i++)
	{
		if(text[i] == "^" && i + 1 < text.size)
		{
			i++;
			continue;
		}
		len++;
	}
	return len;
}

// Players in the lobby, on this zone and on other zones.
member_count(lobby)
{
	return lobby.members.size + lobby.remote.size;
}

wait_status(lobby)
{
	if(!lobby.starting)
		return "waiting for the leader to start";
	if(lobby.server_state == "ready")
		return "^2server is up, joining...";
	if(lobby.server_state == "full")
		return "^3all match servers are busy, waiting for a free one";
	if(lobby.server_state == "waiting")
	{
		if(lobby.queue_pos > 0)
			return "^3in the queue (place " + lobby.queue_pos + "), waiting for free server resources";
		return "^3in the queue, waiting for free server resources";
	}
	if(lobby.server_state == "failed")
		return "^1server failed to start, trying again";
	return "server is starting...";
}

format_time(secs)
{
	m = int(secs / 60);
	r = secs - m * 60;
	if(r < 10)
		return m + ":0" + r;
	return m + ":" + r;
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
