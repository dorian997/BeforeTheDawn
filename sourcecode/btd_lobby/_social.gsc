//================================================================================================
// File Name  : _social.gsc
// File Info  : Friends and party. Runs on safe zones (menu, invites, following the party leader into
//              a lobby) and on game servers (presence, party record, return together).
//
//   Friends   A player sends a friend request to another player on the same safe zone (picked by
//             name in the "Players here" tab; the player is identified by GUID, the key of the
//             player file). The other player accepts, both lists are saved in their own player
//             file (friends=key,key  fn_<key>=name). Each player file is only written by the server
//             the player is on; the accepting side saves first and answers with a message, and the
//             sender also checks the other file once when it connects (reconcile_friends), so a
//             request answered while the sender was away still completes.
//   Online    Every server writes social/presence/<id>.txt (who is here); the supervisor turns that
//             into social/online/<key>.txt (where a player is now). The friends tab reads those.
//             "Jump to friend" redirects to the friend's safe zone, or sends a ticket for the match
//             the friend is in (a free slot is needed, see jump_to).
//   Party     One leader and up to btd_party_max players. The leader's server writes the record
//             social/party/<leader key>.txt (members, the lobby the leader is in); members read it.
//             When the leader is in a lobby (on any zone), the members join it too (party_follow),
//             the lobby keeps room for the whole party, and "Start match" waits until every party
//             member who is on a safe zone is in the lobby. Members then go to the match together.
//             After the match the game server sends the party to the same safe zone, one that has
//             room for all of them (see _common::send_to_lobby).
//
//   Messages  social/out/<key>.txt (written by the sender's server) -> social/in/<key>.txt (written
//             by the supervisor, tools/supervisor/btd_social.py). Types: freq/fok/fdel (friends),
//             pinv/pjoin/pleave/pkick (party). A message is valid btd_social_msg_ttl seconds.
//
// Player file keys: friends, fn_<key>, fpend (key:time of requests sent), party_of (leader key),
//   party_members (leader only: key=name,...), party_seen (time of the last save; a party older
//   than 180 s is forgotten, so it survives the change of server but not a day away).
//
// Client dvars (menu btd_party.menu): ui_btd_pf0..7 rows, ui_btd_pf_page, ui_btd_pf_tab,
//   ui_btd_pf_sel, ui_btd_pf_isf, ui_btd_pf_jump, ui_btd_pf_party, ui_btd_pf_inparty,
//   ui_btd_pf_leader, ui_btd_pf_req, ui_btd_pf_msg. No HUD elements, no precached strings.
//
// Dvars:
//   btd_social          1   0 turns friends and party off
//   btd_party_max       6   most players in a party (2 to 12)
//   btd_friends_max     30  most friends per player
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

setup()
{
	game["menu_btd_party"] = "btd_party";	// the safe zone compares menu names with this
	level.btd_social_on = createdvar("btd_social", 1, 0, 1, "int");
	if(!level.btd_social_on)
		return;

	level.btd_social_id = "";
	if(is_lobby())
		level.btd_social_id = "z" + getdvar("net_port");
	else
		level.btd_social_id = level.btd_server_id;
	if(level.btd_social_id == "")
	{
		level.btd_social_on = false;
		return;
	}

	level.btd_party_max = createdvar("btd_party_max", 6, 2, 12, "int");
	level.btd_friends_max = createdvar("btd_friends_max", 30, 1, 100, "int");
	level.btd_social_msg_ttl = createdvar("btd_social_msg_ttl", 240, 30, 3600, "int");
	level.btd_party_return = [];	// game server: party leader key -> safe zone address they all go to

	// The one menu of this feature (the game has room for 32 menus). Only safe zones show it.
	if(is_lobby())
		precacheMenu(game["menu_btd_party"]);

	thread presence_loop();
	thread party_record_loop();
	if(is_lobby())
		thread lobby_party_loop();
}

social_on()
{
	return (isDefined(level.btd_social_on) && level.btd_social_on);
}

//================================================================================================
// Small helpers
//================================================================================================

social_path(name)
{
	return level.btd_data_dir + "/social/" + name + ".txt";
}

list_get(key)
{
	text = self get_str(key);
	if(text == "")
		return [];
	return strTok(text, ",");
}

list_set(key, list)
{
	text = "";
	for(i = 0; i < list.size; i++)
	{
		if(i > 0)
			text += ",";
		text += list[i];
	}
	self set_value(key, text);
}

contains(list, value)
{
	for(i = 0; i < list.size; i++)
	{
		if(list[i] == value)
			return true;
	}
	return false;
}

without(list, value)
{
	out = [];
	for(i = 0; i < list.size; i++)
	{
		if(list[i] != value)
			out[out.size] = list[i];
	}
	return out;
}

clean_name(name)
{
	return btd_lobby\_zones::clean_text(name);
}

// Where a player is now, from the supervisor's social/online/<key>.txt (undefined fields when offline).
lookup_online(key)
{
	o = spawnStruct();
	o.on = false;
	o.server = "";
	o.kind = "";
	o.addr = "";
	o.where = "";
	o.name = "";
	o.party = "";
	data = read_kv_file(social_path("online/" + key));
	if(!isDefined(data) || !isDefined(data["server"]))
		return o;
	if(getRealTime() - to_int(data["updated"]) > 60)
		return o;	// the supervisor stopped refreshing it
	o.on = true;
	o.server = data["server"];
	if(isDefined(data["kind"]))
		o.kind = data["kind"];
	if(isDefined(data["addr"]))
		o.addr = data["addr"];
	if(isDefined(data["where"]))
		o.where = data["where"];
	if(isDefined(data["name"]))
		o.name = data["name"];
	if(isDefined(data["party"]))
		o.party = data["party"];
	return o;
}

// Free places for new players on a safe zone, from its zone file (the places kept for players coming
// back from a match are not counted). 9999 = unknown.
zone_free(zone_id)
{
	data = read_kv_file(level.btd_data_dir + "/zones/" + zone_id + ".txt");
	if(!isDefined(data) || getRealTime() - to_int(data["updated"]) > 15)
		return 9999;
	maxclients = to_int(data["maxclients"]);
	if(maxclients <= 0)
		return 9999;
	return maxclients - to_int(data["players"]) - to_int(data["reserve"]);
}

//================================================================================================
// Presence and the party record (written by whichever server a player is on)
//================================================================================================

presence_loop()
{
	while(!isDefined(level.players))
		wait 0.05;
	wait 1;
	while(1)
	{
		publish_presence();
		wait 3;
	}
}

publish_presence()
{
	data = [];
	data["kind"] = "game";
	where = "Match";
	if(is_lobby())
	{
		data["kind"] = "zone";
		where = level.btd_zone_name;
	}
	else if(isDefined(level.currentwave))
		where = "Match, wave " + level.currentwave;
	data["name"] = where;
	data["where"] = where;

	n = 0;
	players = level.players;
	for(i = 0; i < players.size; i++)
	{
		p = players[i];
		if(!isDefined(p) || !isDefined(p.btd_persist) || !p.btd_persist || !isDefined(p.btd_key))
			continue;
		if(is_game() && (!isDefined(p.btd_admitted) || !p.btd_admitted))
			continue;
		party = "";
		if(isDefined(p.btd_pl))
			party = p.btd_pl;
		data["key" + n] = p.btd_key;
		data["name" + n] = clean_name(p.name);
		data["party" + n] = party;
		n++;
	}
	data["count"] = "" + n;
	data["updated"] = "" + getRealTime();
	write_kv_file(social_path("presence/" + level.btd_social_id), data);
}

party_record_loop()
{
	while(!isDefined(level.players))
		wait 0.05;
	wait 2;
	while(1)
	{
		players = level.players;
		for(i = 0; i < players.size; i++)
		{
			p = players[i];
			if(isDefined(p) && isDefined(p.btd_pl) && p.btd_pl != "" && isDefined(p.btd_key) && p.btd_pl == p.btd_key)
				p write_party_record(false);
		}
		wait 3;
	}
}

// The leader's server writes this. closed = the party is gone: the members drop it at once.
write_party_record(closed)
{
	data = [];
	data["updated"] = "" + getRealTime();
	data["leader"] = clean_name(self.name);
	data["closed"] = "0";
	if(closed)
		data["closed"] = "1";
	data["max"] = "" + level.btd_party_max;
	data["count"] = "" + self.btd_pmem.size;
	for(i = 0; i < self.btd_pmem.size; i++)
	{
		data["m" + i] = self.btd_pmem[i].key;
		data["n" + i] = self.btd_pmem[i].name;
	}
	data["lz"] = "";
	data["lid"] = "";
	if(is_lobby())
	{
		if(isDefined(self.btd_lobby))
		{
			data["lz"] = level.btd_zone_id;
			data["lid"] = "" + self.btd_lobby;
		}
		else if(isDefined(self.btd_rlobby))
		{
			data["lz"] = self.btd_rlobby.zone;
			data["lid"] = self.btd_rlobby.id;
		}
	}
	write_kv_file(social_path("party/" + self.btd_key), data);
}

read_party_record(leader_key)
{
	data = read_kv_file(social_path("party/" + leader_key));
	if(!isDefined(data) || !isDefined(data["updated"]))
		return undefined;
	rec = spawnStruct();
	rec.updated = to_int(data["updated"]);
	rec.closed = (isDefined(data["closed"]) && data["closed"] == "1");
	rec.leader_name = "?";
	if(isDefined(data["leader"]))
		rec.leader_name = data["leader"];
	rec.keys = [];
	rec.names = [];
	count = to_int(data["count"]);
	for(i = 0; i < count; i++)
	{
		if(!isDefined(data["m" + i]))
			continue;
		rec.keys[rec.keys.size] = data["m" + i];
		name = "?";
		if(isDefined(data["n" + i]))
			name = data["n" + i];
		rec.names[rec.names.size] = name;
	}
	rec.lz = "";
	rec.lid = "";
	if(isDefined(data["lz"]))
		rec.lz = data["lz"];
	if(isDefined(data["lid"]))
		rec.lid = data["lid"];
	return rec;
}

//================================================================================================
// Player setup
//================================================================================================

// Called by _lobby and _game once the player data is loaded (and, on a game server, admitted).
player_connected()
{
	self endon("disconnect");

	self.btd_pl = undefined;
	if(!social_on() || !self.btd_persist || !isDefined(self.btd_key))
		return;

	self.btd_seen = [];
	self.btd_in = [];		// requests waiting for an answer: type, from, name, exp
	self.btd_out = [];		// messages this player sent (file social/out/<key>.txt)
	self.btd_out_n = 0;
	self.btd_fcache = [];		// friend key -> lookup_online result, filled while the menu is open
	self.btd_pmsg = "";
	self.btd_ptab = 0;
	self.btd_ppage = 0;
	self.btd_psel = "";
	self.btd_psel_name = "";
	self.btd_prow = [];
	self.btd_prown = [];
	self.btd_pmem = [];
	self.btd_pinv = [];
	self.btd_prec = undefined;
	self.btd_pl = "";

	self load_party();

	self thread inbox_loop();
	if(is_lobby())
	{
		self thread reconcile_friends();
		self thread party_follow_loop();
	}
}

// Restores the party from the player file when it was saved a moment ago (change of server).
load_party()
{
	if(getRealTime() - self get_int("party_seen") > 180)
	{
		if(self get_str("party_of") != "")
		{
			self set_value("party_of", "");
			self set_value("party_members", "");
		}
		return;
	}
	leader = self get_str("party_of");
	if(leader == "")
		return;

	self.btd_pl = leader;
	self.btd_pjoined = getRealTime();
	self.btd_plisted = false;
	if(leader != self.btd_key)
		return;

	entries = self list_get("party_members");
	for(i = 0; i < entries.size; i++)
	{
		eq = find_char(entries[i], "=");
		if(eq < 1)
			continue;
		self add_member(getSubStr(entries[i], 0, eq), getSubStr(entries[i], eq + 1));
	}
}

store_party()
{
	self set_value("party_of", self.btd_pl);
	entries = [];
	if(self is_leader())
	{
		for(i = 0; i < self.btd_pmem.size; i++)
			entries[entries.size] = self.btd_pmem[i].key + "=" + self.btd_pmem[i].name;
	}
	self list_set("party_members", entries);
	self save_player();
}

in_party()
{
	return (isDefined(self.btd_pl) && self.btd_pl != "");
}

is_leader()
{
	return (isDefined(self.btd_pl) && self.btd_pl != "" && self.btd_pl == self.btd_key);
}

party_size()
{
	if(!self in_party())
		return 1;
	if(self is_leader())
		return 1 + self.btd_pmem.size;
	if(isDefined(self.btd_prec))
		return 1 + self.btd_prec.keys.size;
	return 1;
}

add_member(key, name)
{
	for(i = 0; i < self.btd_pmem.size; i++)
	{
		if(self.btd_pmem[i].key == key)
			return false;
	}
	m = spawnStruct();
	m.key = key;
	m.name = name;
	m.absent = 0;
	m.mismatch = 0;
	m.zone = true;		// on a safe zone right now (checked by check_members)
	self.btd_pmem[self.btd_pmem.size] = m;
	self.btd_pinv[key] = undefined;
	return true;
}

//================================================================================================
// Messages
//================================================================================================

send_msg(to_key, type, arg)
{
	m = spawnStruct();
	m.to = to_key;
	m.type = type;
	m.arg = arg;
	m.ts = getRealTime();
	self.btd_out_n++;
	m.id = "" + getRealTime() + "x" + self.btd_out_n;
	self.btd_out[self.btd_out.size] = m;
	self flush_out();
}

flush_out()
{
	now = getRealTime();
	keep = [];
	for(i = 0; i < self.btd_out.size; i++)
	{
		if(now - self.btd_out[i].ts <= level.btd_social_msg_ttl)
			keep[keep.size] = self.btd_out[i];
	}
	while(keep.size > 20)
	{
		shorter = [];
		for(i = 1; i < keep.size; i++)
			shorter[shorter.size] = keep[i];
		keep = shorter;
	}
	self.btd_out = keep;

	data = [];
	data["count"] = "" + keep.size;
	for(i = 0; i < keep.size; i++)
	{
		data["to" + i] = keep[i].to;
		data["type" + i] = keep[i].type;
		data["id" + i] = keep[i].id;
		data["ts" + i] = "" + keep[i].ts;
		data["name" + i] = clean_name(self.name);
		data["arg" + i] = keep[i].arg;
	}
	write_kv_file(social_path("out/" + self.btd_key), data);
}

inbox_loop()
{
	self endon("disconnect");

	wait (2 + randomFloat(2));
	while(1)
	{
		self read_inbox();
		self check_party();
		if(self is_leader())
			self check_members();
		self expire_requests();
		wait 3;
	}
}

read_inbox()
{
	data = read_kv_file(social_path("in/" + self.btd_key));
	if(!isDefined(data))
		return;

	now = getRealTime();
	count = to_int(data["count"]);
	for(i = 0; i < count; i++)
	{
		if(!isDefined(data["id" + i]) || !isDefined(data["from" + i]) || !isDefined(data["type" + i]))
			continue;
		from = data["from" + i];
		type = data["type" + i];
		if(now - to_int(data["ts" + i]) > level.btd_social_msg_ttl)
			continue;
		// Requests are answered in the safe zone; on a game server they stay in the file until the
		// player is back (while they are still valid).
		if(!is_lobby() && (type == "freq" || type == "pinv"))
			continue;
		token = from + data["id" + i];
		if(isDefined(self.btd_seen[token]))
			continue;
		self.btd_seen[token] = true;

		name = "Player";
		if(isDefined(data["name" + i]) && data["name" + i] != "")
			name = data["name" + i];
		arg = "";
		if(isDefined(data["arg" + i]))
			arg = data["arg" + i];
		self handle_msg(from, type, name, arg);
	}
}

handle_msg(from, type, name, arg)
{
	if(type == "freq")
	{
		if(self is_friend(from))
		{
			self send_msg(from, "fok", "");	// already friends: let them complete their side
			return;
		}
		friends = self list_get("friends");
		if(friends.size >= level.btd_friends_max)
			return;
		self add_request("freq", from, name);
		self iPrintLnBold("^3" + name + " ^7sent you a friend request. Open ^3Party and Friends^7 (key 0, or the lobby list).");
	}
	else if(type == "fok")
	{
		if(self has_pending(from))
		{
			if(self add_friend(from, name))
				self iPrintLnBold("^2" + name + " ^7is now your friend.");
		}
	}
	else if(type == "fdel")
	{
		if(self is_friend(from))
		{
			self remove_friend(from);
			self iPrintLn("^3" + name + " ^7removed you from their friends.");
		}
	}
	else if(type == "pinv")
	{
		if(self in_party() || from != arg)
			return;
		self add_request("pinv", from, name);
		self iPrintLnBold("^3" + name + " ^7invites you to a party. Open ^3Party and Friends^7 (key 0, or the lobby list).");
	}
	else if(type == "pjoin")
	{
		if(self is_leader() && isDefined(self.btd_pinv[from]) && self.btd_pmem.size + 1 < level.btd_party_max)
		{
			if(self add_member(from, name))
			{
				self iPrintLnBold("^2" + name + " ^7joined your party.");
				self store_party();
			}
		}
	}
	else if(type == "pleave")
	{
		if(self is_leader())
			self remove_member(from, "^3" + name + " ^7left the party.");
	}
	else if(type == "pkick")
	{
		if(self in_party() && !self is_leader() && self.btd_pl == from)
			self clear_party("^3You were removed from the party.");
	}
}

add_request(type, from, name)
{
	for(i = 0; i < self.btd_in.size; i++)
	{
		if(self.btd_in[i].type == type && self.btd_in[i].from == from)
			return;
	}
	r = spawnStruct();
	r.type = type;
	r.from = from;
	r.name = name;
	r.exp = getRealTime() + level.btd_social_msg_ttl;
	self.btd_in[self.btd_in.size] = r;
}

expire_requests()
{
	now = getRealTime();
	keep = [];
	for(i = 0; i < self.btd_in.size; i++)
	{
		if(self.btd_in[i].exp >= now)
			keep[keep.size] = self.btd_in[i];
	}
	self.btd_in = keep;
}

//================================================================================================
// Friends
//================================================================================================

is_friend(key)
{
	return contains(self list_get("friends"), key);
}

// "key:time" entry of fpend -> key
pend_key(entry)
{
	colon = find_char(entry, ":");
	if(colon < 1)
		return entry;
	return getSubStr(entry, 0, colon);
}

has_pending(key)
{
	pend = self list_get("fpend");
	for(i = 0; i < pend.size; i++)
	{
		if(pend_key(pend[i]) == key)
			return true;
	}
	return false;
}

drop_pending(key)
{
	pend = self list_get("fpend");
	out = [];
	for(i = 0; i < pend.size; i++)
	{
		if(pend_key(pend[i]) != key)
			out[out.size] = pend[i];
	}
	self list_set("fpend", out);
}

add_friend(key, name)
{
	friends = self list_get("friends");
	if(contains(friends, key))
	{
		self drop_pending(key);
		return false;
	}
	if(friends.size >= level.btd_friends_max)
	{
		self iPrintLnBold("^1Your friend list is full.");
		return false;
	}
	friends[friends.size] = key;
	self list_set("friends", friends);
	self set_value("fn_" + key, clean_name(name));
	self drop_pending(key);
	self save_player();
	return true;
}

remove_friend(key)
{
	friends = without(self list_get("friends"), key);
	self list_set("friends", friends);
	self set_value("fn_" + key, "");
	self drop_pending(key);
	self.btd_fcache[key] = undefined;
	self save_player();
}

friend_name(key)
{
	name = self get_str("fn_" + key);
	if(name == "")
		return "?";
	return name;
}

send_friend_request(key, name)
{
	if(key == self.btd_key)
		return;
	if(self is_friend(key))
	{
		self set_pmsg("^3" + name + " ^7is already your friend.");
		return;
	}
	friends = self list_get("friends");
	if(friends.size >= level.btd_friends_max)
	{
		self set_pmsg("^1Your friend list is full.");
		return;
	}
	if(!self has_pending(key))
	{
		pend = self list_get("fpend");
		pend[pend.size] = key + ":" + getRealTime();
		self list_set("fpend", pend);
		self save_player();
	}
	self send_msg(key, "freq", "");
	self set_pmsg("Friend request sent to ^3" + name + "^7.");
}

// Once when a player connects to a safe zone: finish friendships that were answered while this
// player was away, and drop friends who removed this player. Reads the other player files (read
// only) one by one, so there is no hitch.
reconcile_friends()
{
	self endon("disconnect");

	wait 6;
	pend = self list_get("fpend");
	for(i = 0; i < pend.size; i++)
	{
		wait 0.2;
		colon = find_char(pend[i], ":");
		if(colon < 1)
			continue;
		key = getSubStr(pend[i], 0, colon);
		since = int(getSubStr(pend[i], colon + 1));
		data = read_kv_file(player_path(key));
		if(isDefined(data) && isDefined(data["friends"]) && contains(strTok(data["friends"], ","), self.btd_key))
		{
			name = "Player";
			if(isDefined(data["name"]))
				name = data["name"];
			self add_friend(key, name);
		}
		else if(getRealTime() - since > 604800)
			self drop_pending(key);
	}

	friends = self list_get("friends");
	dropped = false;
	for(i = 0; i < friends.size; i++)
	{
		wait 0.2;
		data = read_kv_file(player_path(friends[i]));
		// Only a complete file counts (version is always in it); a half written one is skipped.
		if(!isDefined(data) || !isDefined(data["version"]))
			continue;
		theirs = [];
		if(isDefined(data["friends"]))
			theirs = strTok(data["friends"], ",");
		if(!contains(theirs, self.btd_key) && !self has_pending(friends[i]))
		{
			self remove_friend(friends[i]);
			dropped = true;
		}
	}
	if(dropped)
		self iPrintLn("^3Your friend list was updated.");
}

//================================================================================================
// Party
//================================================================================================

invite_to_party(key, name)
{
	if(key == self.btd_key)
		return;
	if(self in_party() && !self is_leader())
	{
		self set_pmsg("^1Only the party leader can invite.");
		return;
	}
	if(self is_leader() && contains(self member_keys(), key))
	{
		self set_pmsg("^3" + name + " ^7is already in your party.");
		return;
	}
	pending = 0;
	keys = getArrayKeys(self.btd_pinv);
	for(i = 0; i < keys.size; i++)
	{
		if(isDefined(self.btd_pinv[keys[i]]) && self.btd_pinv[keys[i]] >= getRealTime())
			pending++;
	}
	if(self.btd_pmem.size + 1 + pending >= level.btd_party_max && !isDefined(self.btd_pinv[key]))
	{
		self set_pmsg("^1The party is full (" + level.btd_party_max + " players).");
		return;
	}

	if(!self in_party())
	{
		self.btd_pl = self.btd_key;
		self.btd_pmem = [];
		self store_party();
	}
	self.btd_pinv[key] = getRealTime() + level.btd_social_msg_ttl;
	self send_msg(key, "pinv", self.btd_key);
	self set_pmsg("Party invite sent to ^3" + name + "^7.");
}

member_keys()
{
	keys = [];
	for(i = 0; i < self.btd_pmem.size; i++)
		keys[keys.size] = self.btd_pmem[i].key;
	return keys;
}

accept_party(r)
{
	if(self in_party())
	{
		self set_pmsg("^1Leave your party first.");
		return;
	}
	self.btd_pl = r.from;
	self.btd_pjoined = getRealTime();
	self.btd_plisted = false;
	self.btd_prec = undefined;
	self.btd_pskip = undefined;
	self.btd_pfollow = undefined;
	self store_party();
	self send_msg(r.from, "pjoin", r.from);
	self set_pmsg("You joined the party of ^3" + r.name + "^7.");
}

// Leader: take a member out (left, kicked, or gone for good).
remove_member(key, message)
{
	out = [];
	found = false;
	for(i = 0; i < self.btd_pmem.size; i++)
	{
		if(self.btd_pmem[i].key == key)
			found = true;
		else
			out[out.size] = self.btd_pmem[i];
	}
	if(!found)
		return;
	self.btd_pmem = out;
	if(isDefined(message))
		self iPrintLn(message);
	self store_party();
}

clear_party(message)
{
	self.btd_pl = "";
	self.btd_pmem = [];
	self.btd_pinv = [];
	self.btd_prec = undefined;
	self.btd_pfollow = undefined;
	self.btd_pskip = undefined;
	if(isDefined(message))
	{
		self iPrintLnBold(message);
		self set_pmsg(message);
	}
	self store_party();
}

leave_party()
{
	if(!self in_party())
		return;
	if(self is_leader())
	{
		// The party ends: tell every member, and close the record so they don't wait for it.
		for(i = 0; i < self.btd_pmem.size; i++)
			self send_msg(self.btd_pmem[i].key, "pkick", self.btd_key);
		self write_party_record(true);
		self clear_party(undefined);
		self set_pmsg("The party was disbanded.");
		return;
	}
	leader = self.btd_pl;
	self send_msg(leader, "pleave", leader);
	self clear_party(undefined);
	self set_pmsg("You left the party.");
}

kick_member(key, name)
{
	if(!self is_leader() || !contains(self member_keys(), key))
		return;
	self send_msg(key, "pkick", self.btd_key);
	self remove_member(key, undefined);
	self set_pmsg("^3" + name + " ^7was removed from the party.");
}

// Member side, every 3 s: read the leader's record, notice a party that ended or removed us.
check_party()
{
	if(!self in_party() || self is_leader())
		return;

	now = getRealTime();
	rec = read_party_record(self.btd_pl);
	if(!isDefined(rec))
	{
		if(now - self.btd_pjoined > 60)
			self clear_party("^3The party no longer exists.");
		return;
	}
	if(rec.closed)
	{
		self clear_party("^3The party was disbanded.");
		return;
	}
	if(now - rec.updated > 90)
	{
		// The leader's server stopped writing: they left the game (a change of server takes less).
		if(now - self.btd_pjoined > 90)
			self clear_party("^3The party leader is gone, the party ended.");
		return;
	}

	listed = contains(rec.keys, self.btd_key);
	if(listed)
		self.btd_plisted = true;
	else if(self.btd_plisted)
	{
		self clear_party("^3You were removed from the party.");
		return;
	}
	else if(now - self.btd_pjoined > 30)
	{
		self clear_party("^3The party leader did not accept you.");
		return;
	}
	self.btd_prec = rec;
}

// Leader side, every 3 s: members who are gone for good (or say they are in another party) are
// removed, an invited player who is already in our party (the join message got lost) is added,
// and each member's place (safe zone or not) is noted for the lobby.
check_members()
{
	now = getRealTime();
	changed = false;
	for(i = 0; i < self.btd_pmem.size; i++)
	{
		m = self.btd_pmem[i];
		o = lookup_online(m.key);
		m.zone = (o.on && o.kind == "zone");
		if(!o.on)
		{
			if(m.absent == 0)
				m.absent = now;
			continue;
		}
		m.absent = 0;
		if(o.party != self.btd_key)
		{
			if(m.mismatch == 0)
				m.mismatch = now;
		}
		else
			m.mismatch = 0;
	}

	for(i = 0; i < self.btd_pmem.size; i++)
	{
		m = self.btd_pmem[i];
		if((m.absent > 0 && now - m.absent > 120) || (m.mismatch > 0 && now - m.mismatch > 20))
		{
			self remove_member(m.key, "^3" + m.name + " ^7is no longer in the party.");
			return;
		}
	}

	keys = getArrayKeys(self.btd_pinv);
	for(i = 0; i < keys.size; i++)
	{
		exp = self.btd_pinv[keys[i]];
		if(!isDefined(exp))
			continue;
		if(exp < now)
		{
			self.btd_pinv[keys[i]] = undefined;
			continue;
		}
		if(self.btd_pmem.size + 1 >= level.btd_party_max)
			continue;
		o = lookup_online(keys[i]);
		if(o.on && o.party == self.btd_key && self add_member(keys[i], o.name))
		{
			self iPrintLnBold("^2" + o.name + " ^7joined your party.");
			changed = true;
		}
	}
	if(changed)
		self store_party();
}

//================================================================================================
// Party and lobbies (safe zone)
//================================================================================================

// Members join the lobby their leader is in, on this zone or another one, and leave it when the
// leader leaves it. A member who leaves the lobby by hand is not pulled back into that lobby.
party_follow_loop()
{
	self endon("disconnect");

	wait 6;
	while(1)
	{
		wait 2;
		if(!self in_party() || self is_leader() || !isDefined(self.btd_prec))
			continue;
		self follow_leader(self.btd_prec);
	}
}

follow_leader(rec)
{
	if(rec.lid == "")
	{
		if(isDefined(self.btd_pfollow))
		{
			self.btd_pfollow = undefined;
			self.btd_pskip = undefined;
			if(isDefined(self.btd_lobby))
			{
				l = btd_lobby\_lobbies::find_lobby(self.btd_lobby);
				if(isDefined(l) && !l.starting)
					self btd_lobby\_lobbies::leave_lobby(false);
			}
			else if(isDefined(self.btd_rlobby) && !isDefined(self.btd_wait_open))
				self btd_lobby\_lobbies::leave_lobby(false);
		}
		return;
	}

	token = rec.lz + ":" + rec.lid;
	if(isDefined(self.btd_pskip) && self.btd_pskip == token)
		return;
	if(isDefined(self.btd_pwait) && self.btd_pwait > getRealTime())
		return;

	if(rec.lz == level.btd_zone_id)
	{
		if(isDefined(self.btd_lobby) && ("" + self.btd_lobby) == rec.lid)
		{
			self.btd_pfollow = token;
			return;
		}
		l = btd_lobby\_lobbies::find_lobby(int(rec.lid));
		if(!isDefined(l) || (l.starting && !l.allow_join))
			return;
		self btd_lobby\_lobbies::join_lobby(l);
		if(isDefined(self.btd_lobby) && self.btd_lobby == l.id)
			self.btd_pfollow = token;
		else
			self.btd_pwait = getRealTime() + 8;
		return;
	}

	if(isDefined(self.btd_rlobby) && self.btd_rlobby.zone == rec.lz && self.btd_rlobby.id == rec.lid)
	{
		self.btd_pfollow = token;
		return;
	}
	for(i = 0; i < level.btd_remote_lobbies.size; i++)
	{
		r = level.btd_remote_lobbies[i];
		if(r.zone == rec.lz && r.id == rec.lid)
		{
			self btd_lobby\_zones::join_remote(r);
			if(isDefined(self.btd_rlobby) && self.btd_rlobby.zone == rec.lz && self.btd_rlobby.id == rec.lid)
				self.btd_pfollow = token;
			else
				self.btd_pwait = getRealTime() + 8;
			return;
		}
	}
}

// The lobby menu's Leave buttons call this first.
manual_leave()
{
	if(isDefined(self.btd_pfollow))
	{
		self.btd_pskip = self.btd_pfollow;
		self.btd_pfollow = undefined;
	}
}

// Owner side, every 2 s: which parties are in each lobby, and which of their members are still on
// their way (they keep their places and the match does not start without them).
lobby_party_loop()
{
	wait 8;
	while(1)
	{
		wait 2;
		for(i = 0; i < level.btd_lobbies.size; i++)
			refresh_lobby_party(level.btd_lobbies[i]);
	}
}

refresh_lobby_party(lobby)
{
	present = [];
	leaders = [];
	for(i = 0; i < lobby.members.size; i++)
	{
		m = lobby.members[i];
		if(!isDefined(m) || !isDefined(m.btd_key))
			continue;
		present[present.size] = m.btd_key;
		if(isDefined(m.btd_pl) && m.btd_pl != "" && !contains(leaders, m.btd_pl))
			leaders[leaders.size] = m.btd_pl;
	}
	for(i = 0; i < lobby.remote.size; i++)
	{
		present[present.size] = lobby.remote[i].key;
		if(isDefined(lobby.remote[i].party) && lobby.remote[i].party != "" && !contains(leaders, lobby.remote[i].party))
			leaders[leaders.size] = lobby.remote[i].party;
	}

	waiting = [];
	for(l = 0; l < leaders.size; l++)
	{
		rec = read_party_record(leaders[l]);
		if(!isDefined(rec) || rec.closed || getRealTime() - rec.updated > 30)
			continue;
		wanted = rec.keys;
		wanted[wanted.size] = leaders[l];
		for(k = 0; k < wanted.size; k++)
		{
			if(contains(present, wanted[k]) || contains(waiting, wanted[k]))
				continue;
			o = lookup_online(wanted[k]);
			if(o.on && o.kind == "zone")
				waiting[waiting.size] = wanted[k];
		}
	}

	names = [];
	for(i = 0; i < waiting.size; i++)
	{
		o = lookup_online(waiting[i]);
		names[names.size] = o.name;
	}
	lobby.party_leaders = leaders;
	lobby.party_waiting = waiting;
	lobby.party_wait = names;
	lobby.party_reserved = waiting.size;
}

// "" when the player may join this lobby, else the reason. The places of a party that is already in
// the lobby are kept for its members; a party leader needs room for the whole party.
join_block(lobby)
{
	if(!social_on() || !isDefined(self.btd_pl))
		return "";
	free = lobby.slots - btd_lobby\_lobbies::member_count(lobby);
	if(!self party_in(lobby.party_leaders))
		free -= lobby.party_reserved;
	need = 1;
	if(self is_leader())
		need = self party_need();
	if(free < need)
	{
		if(need > 1)
			return "^1This lobby has no room for your whole party (" + need + " players).";
		return "^1That lobby is full.";
	}
	return "";
}

// Same for a lobby on another zone (what its zone file says).
remote_block(r)
{
	if(!social_on() || !isDefined(self.btd_pl))
		return "";
	free = r.slots - r.members;
	if(!(self in_party() && contains(r.party_leaders, self.btd_pl)))
		free -= r.party_reserved;
	need = 1;
	if(self is_leader())
		need = self party_need();
	if(free < need)
	{
		if(need > 1)
			return "^1That lobby has no room for your whole party (" + need + " players).";
		return "^1That lobby is full.";
	}
	return "";
}

party_in(leaders)
{
	return (self in_party() && contains(leaders, self.btd_pl));
}

// Leader plus the members who are on a safe zone (the others can't come along anyway).
party_need()
{
	need = 1;
	for(i = 0; i < self.btd_pmem.size; i++)
	{
		if(self.btd_pmem[i].zone)
			need++;
	}
	return need;
}

// "" or the reason "Start match" has to wait.
start_block(lobby)
{
	if(!social_on() || !isDefined(lobby.party_wait) || !lobby.party_wait.size)
		return "";
	text = "";
	for(i = 0; i < lobby.party_wait.size; i++)
	{
		if(i > 0)
			text += ", ";
		text += lobby.party_wait[i];
	}
	return "^3Waiting for party members to join the lobby: ^7" + text;
}

// The remote members in the order they are accepted: members of a party that is already in the
// lobby come first, so a full lobby does not keep them out.
party_first(lobby, wanted)
{
	first = [];
	rest = [];
	for(i = 0; i < wanted.size; i++)
	{
		p = "";
		if(isDefined(wanted[i].party))
			p = wanted[i].party;
		if(p != "" && contains(lobby.party_leaders, p))
			first[first.size] = wanted[i];
		else
			rest[rest.size] = wanted[i];
	}
	for(i = 0; i < rest.size; i++)
		first[first.size] = rest[i];
	return first;
}

// Remote member (on another zone) may take a place that is not kept for a party.
remote_may_join(lobby, w, taken)
{
	reserve = lobby.party_reserved;
	if(isDefined(w.party) && w.party != "" && contains(lobby.party_leaders, w.party))
		reserve = 0;
	return (lobby.members.size + taken + reserve < lobby.slots);
}

//================================================================================================
// Back from a match (game server): the party goes to the same safe zone
//================================================================================================

// True when the player is in a party that must arrive in one zone (return_address picks it).
returns_with_party()
{
	return (social_on() && isDefined(self.btd_pl) && self.btd_pl != "");
}

return_address()
{
	if(!social_on() || !isDefined(self.btd_pl) || self.btd_pl == "")
		return lobby_return_address();

	key = self.btd_pl;
	if(isDefined(level.btd_party_return[key]))
		return level.btd_party_return[key];

	count = 0;
	for(i = 0; i < level.players.size; i++)
	{
		p = level.players[i];
		if(isDefined(p) && isDefined(p.btd_pl) && p.btd_pl == key && isDefined(p.btd_admitted) && p.btd_admitted)
			count++;
	}
	if(count < 1)
		count = 1;
	address = lobby_return_address(0, 0, count);
	level.btd_party_return[key] = address;
	return address;
}

//================================================================================================
// Jump to a friend
//================================================================================================

jump_to(key)
{
	if(!self is_friend(key))
		return;
	o = lookup_online(key);
	if(!o.on)
	{
		self set_pmsg("^3" + self friend_name(key) + " ^7is offline.");
		return;
	}
	if(o.server == level.btd_social_id)
	{
		self set_pmsg("^3" + self friend_name(key) + " ^7is on this safe zone already.");
		return;
	}
	if(!isDefined(o.addr) || o.addr == "")
	{
		self set_pmsg("^1Can't find that server.");
		return;
	}

	if(o.kind == "zone")
	{
		// Keep the places reserved for players coming back from a match free (btd_zone_reserve).
		if(zone_free(o.server) <= 0)
		{
			self set_pmsg("^1That safe zone is full, try again in a moment.");
			return;
		}
		self btd_lobby\_lobbies::leave_lobby(false);
		self thread redirect(o.addr, "^2Joining ^3" + self friend_name(key) + "^2 on " + o.where + "...");
		return;
	}

	// The friend is in a match: a ticket for the slot, like "join running match".
	hb = read_kv_file(server_path(o.server));
	if(!isDefined(hb) || !isDefined(hb["state"]) || hb["state"] != "in_match" || getRealTime() - to_int(hb["updated"]) > 20)
	{
		self set_pmsg("^1That match can't be joined right now.");
		return;
	}
	info = level.btd_match_info[o.server];
	if(isDefined(info) && !info.allow_join)
	{
		self set_pmsg("^1That match is closed for joining.");
		return;
	}
	slots = to_int(hb["slots"]);
	reserved = to_int(hb["reserved"]);
	local = btd_lobby\_lobbies::local_reserved(o.server);
	if(local > reserved)
		reserved = local;
	if(slots - to_int(hb["players"]) - reserved <= 0)
	{
		self set_pmsg("^1That match has no free slot.");
		return;
	}
	self btd_lobby\_lobbies::leave_lobby(false);
	self btd_lobby\_lobbies::send_with_ticket(o.server, o.addr, "^2Joining your friend's match! ^7You play from the next wave.");
}

//================================================================================================
// Menu (safe zone)
//================================================================================================

set_pmsg(text)
{
	self.btd_pmsg = text;
	self iPrintLn(text);
}

open_menu()
{
	if(!isDefined(self.btd_pl) || !isDefined(self.btd_prow))
	{
		self iPrintLnBold("^1Friends and party need a valid GUID.");
		return;
	}
	if(!isDefined(self.btd_ui))
		self.btd_ui = [];
	self update_ui();
	self openMenu(game["menu_btd_party"]);
}

on_menu_response(response)
{
	if(!isDefined(self.btd_pl) || !isDefined(self.btd_prow))
		return;

	if(response == "key")
	{
		self open_menu();
		return;
	}
	if(response == "open")
	{
		self.btd_pm_open = true;
		self thread menu_loop();
	}
	else if(response == "close")
	{
		self.btd_pm_open = undefined;
		return;
	}
	else if(getSubStr(response, 0, 3) == "tab")
	{
		self.btd_ptab = int(getSubStr(response, 3));
		self.btd_ppage = 0;
		self.btd_psel = "";
		self.btd_psel_name = "";
	}
	else if(response == "next")
		self.btd_ppage++;
	else if(response == "prev" && self.btd_ppage > 0)
		self.btd_ppage--;
	else if(getSubStr(response, 0, 3) == "sel")
	{
		row = int(getSubStr(response, 3));
		if(row < self.btd_prow.size)
		{
			self.btd_psel = self.btd_prow[row];
			self.btd_psel_name = self.btd_prown[row];
		}
	}
	else if(response == "addfriend" && self.btd_psel != "")
		self send_friend_request(self.btd_psel, self.btd_psel_name);
	else if(response == "rmfriend" && self.btd_psel != "" && self is_friend(self.btd_psel))
	{
		self send_msg(self.btd_psel, "fdel", "");
		self remove_friend(self.btd_psel);
		self set_pmsg("^3" + self.btd_psel_name + " ^7removed from your friends.");
		self.btd_psel = "";
	}
	else if(response == "invite" && self.btd_psel != "")
		self invite_to_party(self.btd_psel, self.btd_psel_name);
	else if(response == "jump" && self.btd_psel != "")
		self jump_to(self.btd_psel);
	else if(response == "kick" && self.btd_psel != "")
	{
		self kick_member(self.btd_psel, self.btd_psel_name);
		self.btd_psel = "";
	}
	else if(response == "leave")
		self leave_party();
	else if(response == "accept" || response == "decline")
		self answer_request(response == "accept");

	self update_ui();
}

answer_request(accept)
{
	self expire_requests();
	if(!self.btd_in.size)
		return;
	r = self.btd_in[0];
	rest = [];
	for(i = 1; i < self.btd_in.size; i++)
		rest[rest.size] = self.btd_in[i];
	self.btd_in = rest;

	if(!accept)
	{
		self set_pmsg("Declined.");
		return;
	}
	if(r.type == "freq")
	{
		if(self add_friend(r.from, r.name))
		{
			self send_msg(r.from, "fok", "");
			self set_pmsg("^2" + r.name + " ^7is now your friend.");
		}
	}
	else
		self accept_party(r);
}

// While the menu is open: looks up one friend at a time (one file per step, no hitch) and redraws.
menu_loop()
{
	self endon("disconnect");

	if(isDefined(self.btd_pm_loop))
		return;
	self.btd_pm_loop = true;
	step = 0;
	while(isDefined(self.btd_pm_open))
	{
		friends = self list_get("friends");
		if(friends.size)
		{
			key = friends[step % friends.size];
			self.btd_fcache[key] = lookup_online(key);
		}
		step++;
		if(step % 10 == 0)
			self update_ui();
		wait 0.1;
	}
	self.btd_pm_loop = undefined;
}

// One list row's text for a friend.
friend_row(key)
{
	name = self friend_name(key);
	o = self.btd_fcache[key];
	if(!isDefined(o))
		return name + " ^7...";
	if(!o.on)
		return name + " ^1offline";
	text = "^2" + name + "^7   ";
	if(o.server == level.btd_social_id)
		return text + "^2here, on this safe zone";
	if(o.kind == "zone")
		return text + "safe zone ^3" + o.where;
	return text + "in a match: ^3" + o.where;
}

// What the party line shows.
party_line()
{
	if(!self in_party())
		return "^7No party. Pick a player and press Invite to party.";
	names = [];
	if(self is_leader())
	{
		names[0] = "^2" + clean_name(self.name);
		for(i = 0; i < self.btd_pmem.size; i++)
			names[names.size] = "^7" + self.btd_pmem[i].name;
		return "^2Party ^7(" + names.size + "/" + level.btd_party_max + "): " + btd_lobby\_lobbies::members_text(names);
	}
	if(!isDefined(self.btd_prec))
		return "^3Joining the party...";
	names[0] = "^2" + self.btd_prec.leader_name;
	for(i = 0; i < self.btd_prec.names.size; i++)
		names[names.size] = "^7" + self.btd_prec.names[i];
	return "^2Party ^7(" + names.size + "/" + level.btd_party_max + "): " + btd_lobby\_lobbies::members_text(names);
}

update_ui()
{
	if(!isDefined(self.btd_ui))
		self.btd_ui = [];
	if(!isDefined(self.btd_prow))
		return;

	// The rows of the open tab: keys and names, then the visible page.
	keys = [];
	names = [];
	texts = [];
	if(self.btd_ptab == 0)
	{
		friends = self list_get("friends");
		for(phase = 0; phase < 2; phase++)
		{
			for(i = 0; i < friends.size; i++)
			{
				o = self.btd_fcache[friends[i]];
				online = (isDefined(o) && o.on);
				if((phase == 0 && !online) || (phase == 1 && online))
					continue;
				keys[keys.size] = friends[i];
				names[names.size] = self friend_name(friends[i]);
				texts[texts.size] = self friend_row(friends[i]);
			}
		}
	}
	else if(self.btd_ptab == 1)
	{
		players = level.players;
		for(i = 0; i < players.size; i++)
		{
			p = players[i];
			if(!isDefined(p) || p == self || !isDefined(p.btd_key) || !isDefined(p.btd_persist) || !p.btd_persist)
				continue;
			tag = "";
			if(self is_friend(p.btd_key))
				tag = "   ^2friend";
			else if(self has_pending(p.btd_key))
				tag = "   ^3request sent";
			if(isDefined(p.btd_pl) && p.btd_pl != "")
				tag += "   ^5in a party";
			keys[keys.size] = p.btd_key;
			names[names.size] = clean_name(p.name);
			texts[texts.size] = p btd_lobby\_progress::prestige_tag() + p.name + "^7" + tag;
		}
	}
	else if(self in_party())
	{
		if(self is_leader())
		{
			keys[0] = self.btd_key;
			names[0] = clean_name(self.name);
			texts[0] = "^2" + self.name + " ^7(leader)";
			for(i = 0; i < self.btd_pmem.size; i++)
			{
				keys[keys.size] = self.btd_pmem[i].key;
				names[names.size] = self.btd_pmem[i].name;
				texts[texts.size] = self.btd_pmem[i].name;
			}
		}
		else if(isDefined(self.btd_prec))
		{
			keys[0] = self.btd_pl;
			names[0] = self.btd_prec.leader_name;
			texts[0] = "^2" + self.btd_prec.leader_name + " ^7(leader)";
			for(i = 0; i < self.btd_prec.keys.size; i++)
			{
				keys[keys.size] = self.btd_prec.keys[i];
				names[names.size] = self.btd_prec.names[i];
				texts[texts.size] = self.btd_prec.names[i];
			}
		}
	}

	rows = 8;
	pages = int((keys.size + rows - 1) / rows);
	if(pages < 1)
		pages = 1;
	if(self.btd_ppage >= pages)
		self.btd_ppage = pages - 1;

	self.btd_prow = [];
	self.btd_prown = [];
	for(row = 0; row < rows; row++)
	{
		index = self.btd_ppage * rows + row;
		text = "";
		if(index < keys.size)
		{
			self.btd_prow[row] = keys[index];
			self.btd_prown[row] = names[index];
			text = texts[index];
			if(keys[index] == self.btd_psel)
				text = "^2> ^7" + text;
		}
		self set_ui_pf("ui_btd_pf" + row, text);
	}
	self set_ui_pf("ui_btd_pf_page", "Page " + (self.btd_ppage + 1) + "/" + pages);
	self set_ui_pf("ui_btd_pf_tab", "" + self.btd_ptab);

	sel = "";
	isf = "0";
	jump = "0";
	if(self.btd_psel != "")
	{
		sel = "Selected: ^3" + self.btd_psel_name;
		if(self is_friend(self.btd_psel))
		{
			isf = "1";
			o = self.btd_fcache[self.btd_psel];
			if(isDefined(o) && o.on && o.server != level.btd_social_id)
				jump = "1";
		}
	}
	self set_ui_pf("ui_btd_pf_sel", sel);
	self set_ui_pf("ui_btd_pf_isf", isf);
	self set_ui_pf("ui_btd_pf_jump", jump);
	self set_ui_pf("ui_btd_pf_party", self party_line());
	inparty = "0";
	leader = "0";
	if(self in_party())
		inparty = "1";
	if(self is_leader())
		leader = "1";
	self set_ui_pf("ui_btd_pf_inparty", inparty);
	self set_ui_pf("ui_btd_pf_leader", leader);

	req = "";
	self expire_requests();
	if(self.btd_in.size)
	{
		r = self.btd_in[0];
		if(r.type == "freq")
			req = "^3" + r.name + " ^7wants to be your friend";
		else
			req = "^3" + r.name + " ^7invites you to a party";
		if(self.btd_in.size > 1)
			req += "   (+" + (self.btd_in.size - 1) + " more)";
	}
	self set_ui_pf("ui_btd_pf_req", req);
	self set_ui_pf("ui_btd_pf_msg", self.btd_pmsg);
}

// Same idea as _lobbies::set_ui: a client dvar is only sent when its text changed.
set_ui_pf(name, value)
{
	self btd_lobby\_lobbies::set_ui(name, value);
}
