//================================================================================================
// File Name  : _zones.gsc
// File Info  : Safe zone channels share their lobbies. A player can join a lobby on another zone
//              without moving there; when the match starts, every member goes straight from
//              their own zone to the game server.
//
//   The lobby lives on the leader's zone (the "owner"), which decides everything: settings,
//   slots, start. Files (each written by one zone only), all in btd_data/zones/:
//
//   <zone>.txt          written by the owner every 2 s: its lobbies (state, leader, members,
//                       settings, accepted remote players) and recent launches (server address
//                       and which remote players it reserved slots for)
//   members/<zone>.txt  written by every zone every 2 s: its players that are in a lobby on
//                       another zone (owner zone, lobby id, player key, name)
//   index.txt           written by the supervisor: zones=z28960,z28950 (GSC can't list folders)
//   return.txt          written by the supervisor: where players go back to after a match (free
//                       slots per zone), read by the game servers, see _common::lobby_return_address
//
//   The owner counts remote members towards the slots (first come, first served) and lists the
//   accepted ones. At launch it reserves game server slots for them; their own zone sees the
//   launch, writes the ticket into the player's file (only that zone writes it) and sends them.
//   In-game chat is not shared between zones; members see each other's names in the lobby.
//
// Dvars:
//   btd_zone_name      name shown in other zones' lobby lists (default: sv_hostname)
//   btd_zone_gate      1 on the one fixed entry server (see _lobby.gsc, gate_player)
//   btd_zone_auto      1 on a zone the supervisor started by itself (set by the supervisor, see
//                      tools/supervisor/btd_zonescale.py); it may stop it again when it is empty
//================================================================================================

#include btd_lobby\_common;

init_zones()
{
	level.btd_zone_id = "z" + getdvar("net_port");
	level.btd_zone_name = clean_text(getdvar("btd_zone_name"));
	if(level.btd_zone_name == "")
		level.btd_zone_name = clean_text(getdvar("sv_hostname"));
	if(level.btd_zone_name == "")
		level.btd_zone_name = "Safe Zone " + getdvar("net_port");

	level.btd_remote_lobbies = [];	// open lobbies of other zones, for the lobby list
	level.btd_zone_data = [];		// zone id -> its zone file (key/value array)
	level.btd_launches = [];		// recent launches with remote members, published for 30 s

	thread publish_loop();
	thread read_loop();
}

// Color codes and characters that would break a key=value line or a list.
clean_text(text)
{
	out = "";
	for(i = 0; i < text.size; i++)
	{
		c = text[i];
		if(c == "^" && i + 1 < text.size)
		{
			i++;
			continue;
		}
		if(c == "=" || c == "|" || c == ",")
			continue;
		out += c;
	}
	if(out.size > 32)
		out = getSubStr(out, 0, 32);
	return out;
}

join_list(list)
{
	text = "";
	for(i = 0; i < list.size; i++)
	{
		if(i > 0)
			text += ",";
		text += list[i];
	}
	return text;
}

//================================================================================================
// Writing
//================================================================================================

publish_loop()
{
	wait 1;		// level.players is not set yet in the first frame
	if(level.btd_gate)
		return;		// the entry server is not a zone: no zone file, nobody counts it as free space
	while(1)
	{
		publish_zone();
		publish_members();
		wait 2;
	}
}

publish_zone()
{
	data = [];
	data["updated"] = "" + getRealTime();
	data["name"] = level.btd_zone_name;
	data["players"] = "" + level.players.size;
	data["maxclients"] = getdvar("sv_maxclients");	// the supervisor adds up the free slots of all zones
	data["auto"] = getdvar("btd_zone_auto");		// 1 = started (and stopped) by the supervisor
	data["reserve"] = getdvar("btd_zone_reserve");	// places kept for players coming back from a match (jump to friend checks it)

	n = 0;
	for(i = 0; i < level.btd_lobbies.size; i++)
	{
		l = level.btd_lobbies[i];
		if(!l.members.size || !isDefined(l.leader))
			continue;
		names = [];
		for(m = 0; m < l.members.size; m++)
		{
			if(isDefined(l.members[m]))
				names[names.size] = clean_text(l.members[m].name);
		}
		keys = [];
		for(m = 0; m < l.remote.size; m++)
		{
			keys[keys.size] = l.remote[m].key;
			names[names.size] = clean_text(l.remote[m].name);
		}
		state = "open";
		if(l.starting)
			state = "starting";
		data["id" + n] = "" + l.id;
		data["state" + n] = state;
		data["status" + n] = btd_lobby\_lobbies::wait_status(l);
		data["leader" + n] = clean_text(l.leader.name);
		data["members" + n] = "" + btd_lobby\_lobbies::member_count(l);
		data["slots" + n] = "" + l.slots;
		data["summary" + n] = btd_lobby\_match_settings::summary(l.settings);
		data["settings" + n] = join_list(l.settings);
		data["join" + n] = "" + l.allow_join;
		data["names" + n] = join_list(names);
		data["keys" + n] = join_list(keys);
		data["pres" + n] = "" + l.party_reserved;		// places kept for party members on their way
		data["pleaders" + n] = join_list(l.party_leaders);	// parties in the lobby
		n++;
	}
	data["count"] = "" + n;

	// Launches stay listed for 30 s, so every member's zone surely sees them.
	launches = [];
	for(i = 0; i < level.btd_launches.size; i++)
	{
		if(level.btd_launches[i].until > getRealTime())
			launches[launches.size] = level.btd_launches[i];
	}
	level.btd_launches = launches;
	for(i = 0; i < launches.size; i++)
	{
		data["la_id" + i] = "" + launches[i].id;
		data["la_server" + i] = launches[i].server_id;
		data["la_address" + i] = launches[i].address;
		data["la_keys" + i] = launches[i].keys;
	}
	data["launches"] = "" + launches.size;

	write_kv_file(level.btd_data_dir + "/zones/" + level.btd_zone_id + ".txt", data);
}

publish_members()
{
	data = [];
	n = 0;
	players = level.players;
	for(i = 0; i < players.size; i++)
	{
		p = players[i];
		if(!isDefined(p) || !isDefined(p.btd_rlobby) || !isDefined(p.btd_key))
			continue;
		data["owner" + n] = p.btd_rlobby.zone;
		data["lobby" + n] = p.btd_rlobby.id;
		data["key" + n] = p.btd_key;
		data["name" + n] = clean_text(p.name);
		data["party" + n] = "";		// leader key of the player's party, see _social.gsc
		if(isDefined(p.btd_pl))
			data["party" + n] = p.btd_pl;
		n++;
	}
	data["count"] = "" + n;
	data["updated"] = "" + getRealTime();
	write_kv_file(level.btd_data_dir + "/zones/members/" + level.btd_zone_id + ".txt", data);
}

// Called by launch() on the owner: reserves slots for the remote members and publishes the launch.
record_launch(lobby, server_id, address)
{
	if(!lobby.remote.size)
		return;
	keys = [];
	expires = getRealTime() + level.btd_ticket_time + 15;
	for(i = 0; i < lobby.remote.size; i++)
	{
		keys[keys.size] = lobby.remote[i].key;
		btd_lobby\_lobbies::add_reservation(server_id, lobby.remote[i].key, expires);
	}
	la = spawnStruct();
	la.id = lobby.id;
	la.server_id = server_id;
	la.address = address;
	la.keys = join_list(keys);
	la.until = getRealTime() + 30;
	level.btd_launches[level.btd_launches.size] = la;
	logPrint("BTD zones: lobby " + lobby.id + " launch includes " + keys.size + " players from other zones\n");
}

//================================================================================================
// Reading
//================================================================================================

read_loop()
{
	while(1)
	{
		wait 2;
		zones = [];
		index = read_kv_file(level.btd_data_dir + "/zones/index.txt");
		if(isDefined(index) && isDefined(index["zones"]))
			zones = strTok(index["zones"], ",");

		zone_data = [];
		remote = [];
		joins = [];		// lobby id (string) -> list of remote members, in zone/file order
		for(z = 0; z < zones.size; z++)
		{
			if(zones[z] == level.btd_zone_id)
				continue;

			data = read_kv_file(level.btd_data_dir + "/zones/" + zones[z] + ".txt");
			if(isDefined(data) && getRealTime() - to_int(data["updated"]) <= 15)
			{
				zone_data[zones[z]] = data;
				count = to_int(data["count"]);
				for(i = 0; i < count; i++)
				{
					if(!isDefined(data["id" + i]) || data["state" + i] != "open")
						continue;
					r = spawnStruct();
					r.zone = zones[z];
					r.zone_name = data["name"];
					r.id = data["id" + i];
					r.leader = data["leader" + i];
					r.members = to_int(data["members" + i]);
					r.slots = to_int(data["slots" + i]);
					r.summary = data["summary" + i];
					r.allow_join = (data["join" + i] == "1");
					r.party_reserved = to_int(data["pres" + i]);
					r.party_leaders = [];
					if(isDefined(data["pleaders" + i]))
						r.party_leaders = strTok(data["pleaders" + i], ",");
					if(!isDefined(r.zone_name))
						r.zone_name = zones[z];
					if(!isDefined(r.leader))
						r.leader = "?";
					if(!isDefined(r.summary))
						r.summary = "";
					remote[remote.size] = r;
				}
			}

			// Players of that zone who are in one of our lobbies.
			members = read_kv_file(level.btd_data_dir + "/zones/members/" + zones[z] + ".txt");
			if(isDefined(members) && getRealTime() - to_int(members["updated"]) <= 15)
			{
				count = to_int(members["count"]);
				for(i = 0; i < count; i++)
				{
					if(!isDefined(members["owner" + i]) || members["owner" + i] != level.btd_zone_id)
						continue;
					m = spawnStruct();
					m.zone = zones[z];
					m.key = members["key" + i];
					m.name = members["name" + i];
					m.party = "";
					if(isDefined(members["party" + i]))
						m.party = members["party" + i];
					id = members["lobby" + i];
					if(!isDefined(m.key) || !isDefined(m.name) || !isDefined(id))
						continue;
					if(!isDefined(joins[id]))
						joins[id] = [];
					list = joins[id];
					list[list.size] = m;
					joins[id] = list;
				}
			}
		}
		level.btd_zone_data = zone_data;
		level.btd_remote_lobbies = remote;

		accept_remote_members(joins);
		update_my_remote_players();
	}
}

// Owner side: remote members count towards the slots. Those already accepted keep their place.
accept_remote_members(joins)
{
	for(i = 0; i < level.btd_lobbies.size; i++)
	{
		l = level.btd_lobbies[i];
		wanted = [];
		if(isDefined(joins["" + l.id]))
			wanted = joins["" + l.id];

		kept = [];
		for(k = 0; k < l.remote.size; k++)
		{
			for(w = 0; w < wanted.size; w++)
			{
				if(wanted[w].key == l.remote[k].key)
				{
					kept[kept.size] = wanted[w];
					break;
				}
			}
		}
		if(!l.starting)
		{
			wanted = btd_lobby\_social::party_first(l, wanted);	// a party in the lobby has priority
			for(w = 0; w < wanted.size; w++)
			{
				if(l.members.size + kept.size >= l.slots)
					break;
				known = false;
				for(k = 0; k < kept.size; k++)
				{
					if(kept[k].key == wanted[w].key)
						known = true;
				}
				if(!known && !btd_lobby\_social::remote_may_join(l, wanted[w], kept.size))
					continue;	// the free places are kept for a party
				if(!known)
				{
					kept[kept.size] = wanted[w];
					l btd_lobby\_lobbies::notify_members("^3" + wanted[w].name + " ^7joined from another safe zone");
				}
			}
		}
		l.remote = kept;
	}
}

// Member side: follow the owner's lobby for our players who joined a lobby on another zone.
update_my_remote_players()
{
	players = level.players;
	for(i = 0; i < players.size; i++)
	{
		p = players[i];
		if(!isDefined(p) || !isDefined(p.btd_rlobby))
			continue;
		p follow_remote_lobby();
	}
}

follow_remote_lobby()
{
	r = self.btd_rlobby;
	data = level.btd_zone_data[r.zone];
	if(!isDefined(data))
	{
		if(getRealTime() - r.joined > 10)
			self drop_remote("^1The other safe zone does not answer, you left the lobby.");
		return;
	}

	// Launched with us in it?
	count = to_int(data["launches"]);
	for(i = 0; i < count; i++)
	{
		if(!isDefined(data["la_id" + i]) || data["la_id" + i] != r.id || !isDefined(data["la_keys" + i]))
			continue;
		keys = strTok(data["la_keys" + i], ",");
		for(k = 0; k < keys.size; k++)
		{
			if(keys[k] == self.btd_key)
			{
				self.btd_rlobby = undefined;
				self.btd_wait_open = undefined;
				self send_remote(data["la_server" + i], data["la_address" + i]);
				return;
			}
		}
	}

	n = find_lobby_index(data, r.id);
	if(n < 0)
	{
		if(getRealTime() - r.joined > 6)
			self drop_remote("^3The lobby was closed.");
		return;
	}

	accepted = false;
	if(isDefined(data["keys" + n]))
	{
		keys = strTok(data["keys" + n], ",");
		for(k = 0; k < keys.size; k++)
		{
			if(keys[k] == self.btd_key)
				accepted = true;
		}
	}
	if(accepted)
		r.accepted = true;
	else if(r.accepted || getRealTime() - r.joined > 6)
	{
		self drop_remote("^1That lobby is full.");
		return;
	}

	if(data["state" + n] == "starting" && !isDefined(self.btd_wait_open) && !isDefined(r.wait_shown))
	{
		r.wait_shown = true;
		self btd_lobby\_lobbies::open_wait_screen();
	}
}

find_lobby_index(data, id)
{
	count = to_int(data["count"]);
	for(i = 0; i < count; i++)
	{
		if(isDefined(data["id" + i]) && data["id" + i] == id)
			return i;
	}
	return -1;
}

drop_remote(message)
{
	self.btd_rlobby = undefined;
	self iPrintLnBold(message);
	if(isDefined(self.btd_wait_open))
	{
		self.btd_wait_open = undefined;
		self closeMenu();
	}
}

// The owner already reserved the slot; this zone writes the ticket (it owns the player's file).
send_remote(server_id, address)
{
	expires = getRealTime() + level.btd_ticket_time;
	self set_value("ticket_server", server_id);
	self set_value("ticket_expires", expires);
	if(!self save_player())
	{
		self set_value("ticket_server", "");
		self iPrintLnBold("^1Could not save your match ticket.");
		return;
	}
	self thread redirect(address, "^2Match starting! ^7Joining...", server_password(server_id));
}

//================================================================================================
// Lobby list and joining
//================================================================================================

row_text(r)
{
	text = "^5[" + r.zone_name + "]^7 Lobby of " + r.leader + "^7   " + r.members + "/" + r.slots + "   " + r.summary;
	if(!r.allow_join)
		text += "   (closed after start)";
	if(isDefined(self.btd_rlobby) && self.btd_rlobby.zone == r.zone && self.btd_rlobby.id == r.id)
		text = "^2> ^7" + text;
	return text;
}

join_remote(r)
{
	if(!self.btd_persist)
	{
		self iPrintLnBold("^1You need a valid GUID to play matches.");
		return;
	}
	if(isDefined(self.btd_rlobby) && self.btd_rlobby.zone == r.zone && self.btd_rlobby.id == r.id)
		return;
	if(r.members >= r.slots)
	{
		self iPrintLnBold("^1That lobby is full.");
		return;
	}
	blocked = self btd_lobby\_social::remote_block(r);	// room for the whole party
	if(blocked != "")
	{
		self iPrintLnBold(blocked);
		return;
	}

	self btd_lobby\_lobbies::leave_lobby(false);
	rl = spawnStruct();
	rl.zone = r.zone;
	rl.zone_name = r.zone_name;
	rl.id = r.id;
	rl.joined = getRealTime();
	rl.accepted = false;
	self.btd_rlobby = rl;
	self iPrintLnBold("Joining the lobby of " + r.leader + "^7 on ^3" + r.zone_name + "^7...");
}

// Lobby window texts for a player in a lobby on another zone. Returns undefined until the owner's
// file has the lobby.
remote_view()
{
	r = self.btd_rlobby;
	data = level.btd_zone_data[r.zone];
	if(!isDefined(data))
		return undefined;
	n = find_lobby_index(data, r.id);
	if(n < 0)
		return undefined;

	v = spawnStruct();
	v.status = data["status" + n];
	if(!isDefined(v.status))
		v.status = "";
	join = "off";
	if(data["join" + n] == "1")
		join = "on";
	state = "^3waiting to be accepted";
	if(r.accepted)
		state = v.status;
	v.my = "^5[" + r.zone_name + "]^7 " + data["members" + n] + "/" + data["slots" + n] + " players^7, join during match: " + join + "^7, " + state;
	v.members = "";
	if(isDefined(data["names" + n]))
	{
		names = strTok(data["names" + n], ",");
		v.members = btd_lobby\_lobbies::members_text(names);
	}
	v.starting = (data["state" + n] == "starting");
	v.settings = [];
	if(isDefined(data["settings" + n]))
	{
		parts = strTok(data["settings" + n], ",");
		for(i = 0; i < parts.size; i++)
			v.settings[i] = int(parts[i]);
	}
	if(v.settings.size != level.btd_ms.size)
		v.settings = undefined;	// the other zone runs a different mod version
	return v;
}
