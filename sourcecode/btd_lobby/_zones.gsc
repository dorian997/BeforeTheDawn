//================================================================================================
// File Name  : _zones.gsc
// File Info  : Safe zone channels share their lobby lists.
//
//   Every safe zone writes its open lobbies to btd_data/zones/<zone>.txt every few seconds (only
//   that zone writes its file). The supervisor lists the zone files in btd_data/zones/index.txt,
//   because GSC can't list folders. Each zone reads the others and shows their lobbies in the
//   lobby browser, marked with the zone's name.
//
//   Joining a lobby on another zone: the player's file gets join_zone / join_lobby / join_expires,
//   is saved, and the player is sent to that zone. That zone puts the player into the lobby when
//   they connect. A lobby whose server is starting is not shown to other zones.
//
// Dvars:
//   btd_zone_address   ip:port of this safe zone as players see it (default btd_lobby_address)
//   btd_zone_name      name shown in other zones' lobby lists (default: sv_hostname)
//================================================================================================

#include btd_lobby\_common;

init_zones()
{
	level.btd_zone_id = "z" + getdvar("net_port");
	level.btd_zone_address = getdvar("btd_zone_address");
	if(level.btd_zone_address == "")
		level.btd_zone_address = level.btd_lobby_address;
	level.btd_zone_name = clean_text(getdvar("btd_zone_name"));
	if(level.btd_zone_name == "")
		level.btd_zone_name = clean_text(getdvar("sv_hostname"));
	if(level.btd_zone_name == "")
		level.btd_zone_name = "Safe Zone " + getdvar("net_port");

	level.btd_remote_lobbies = [];

	if(level.btd_zone_address == "")
	{
		logPrint("BTD zones: btd_zone_address / btd_lobby_address not set, lobbies are not shared\n");
		return;
	}
	thread publish_loop();
	thread read_loop();
}

// Color codes and characters that would break a key=value line.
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
		if(c == "=" || c == "|")
			continue;
		out += c;
	}
	if(out.size > 32)
		out = getSubStr(out, 0, 32);
	return out;
}

publish_loop()
{
	while(1)
	{
		data = [];
		data["updated"] = "" + getRealTime();
		data["name"] = level.btd_zone_name;
		data["address"] = level.btd_zone_address;
		data["players"] = "" + level.players.size;

		n = 0;
		for(i = 0; i < level.btd_lobbies.size; i++)
		{
			l = level.btd_lobbies[i];
			if(l.starting || !l.members.size || !isDefined(l.leader))
				continue;
			data["id" + n] = "" + l.id;
			data["leader" + n] = clean_text(l.leader.name);
			data["members" + n] = "" + l.members.size;
			data["slots" + n] = "" + l.slots;
			data["summary" + n] = btd_lobby\_match_settings::summary(l.settings);
			data["join" + n] = "" + l.allow_join;
			n++;
		}
		data["count"] = "" + n;
		write_kv_file(level.btd_data_dir + "/zones/" + level.btd_zone_id + ".txt", data);
		wait 3;
	}
}

read_loop()
{
	while(1)
	{
		wait 3;
		list = [];
		index = read_kv_file(level.btd_data_dir + "/zones/index.txt");
		zones = [];
		if(isDefined(index) && isDefined(index["zones"]))
			zones = strTok(index["zones"], ",");
		for(z = 0; z < zones.size; z++)
		{
			if(zones[z] == level.btd_zone_id)
				continue;
			data = read_kv_file(level.btd_data_dir + "/zones/" + zones[z] + ".txt");
			if(!isDefined(data) || !isDefined(data["address"]) || data["address"] == "")
				continue;
			if(getRealTime() - to_int(data["updated"]) > 15)
				continue;	// that zone stopped or hangs
			count = to_int(data["count"]);
			for(i = 0; i < count; i++)
			{
				if(!isDefined(data["id" + i]))
					continue;
				r = spawnStruct();
				r.zone = zones[z];
				r.zone_name = data["name"];
				r.address = data["address"];
				r.id = data["id" + i];
				r.leader = data["leader" + i];
				r.members = to_int(data["members" + i]);
				r.slots = to_int(data["slots" + i]);
				r.summary = data["summary" + i];
				r.allow_join = (data["join" + i] == "1");
				if(!isDefined(r.leader))
					r.leader = "?";
				if(!isDefined(r.summary))
					r.summary = "";
				if(!isDefined(r.zone_name))
					r.zone_name = zones[z];
				list[list.size] = r;
			}
		}
		level.btd_remote_lobbies = list;
	}
}

row_text(r)
{
	text = "^5[" + r.zone_name + "]^7 Lobby of " + r.leader + "^7   " + r.members + "/" + r.slots + "   " + r.summary;
	if(!r.allow_join)
		text += "   (closed after start)";
	return text;
}

// Player clicked a lobby on another zone: remember it in the player file and move there.
join_remote(r)
{
	if(!self.btd_persist)
	{
		self iPrintLnBold("^1You need a valid GUID to play matches.");
		return;
	}
	if(r.members >= r.slots)
	{
		self iPrintLnBold("^1That lobby is full.");
		return;
	}

	self btd_lobby\_lobbies::leave_lobby(false);
	self set_value("join_zone", r.zone);
	self set_value("join_lobby", r.id);
	self set_value("join_expires", getRealTime() + 60);
	if(!self save_player())
	{
		self iPrintLnBold("^1Could not save, please try again.");
		return;
	}
	logPrint("BTD zones: " + self.name + " moves to " + r.zone + " for lobby " + r.id + "\n");
	self thread redirect(r.address, "Moving to ^3" + r.zone_name + "^7 to join the lobby of " + r.leader + "...");
}

// Called (threaded on the player) when a player connects to this zone: joins the lobby they
// picked on another zone.
check_join()
{
	self endon("disconnect");

	zone = self get_str("join_zone");
	if(zone == "")
		return;
	id = self get_str("join_lobby");
	expires = self get_int("join_expires");
	self set_value("join_zone", "");
	self set_value("join_lobby", "");
	self set_value("join_expires", 0);
	self save_player();

	if(zone != level.btd_zone_id || expires < getRealTime())
		return;

	wait 2;	// let the player finish loading
	lobby = btd_lobby\_lobbies::find_lobby(int(id));
	if(!isDefined(lobby))
	{
		self iPrintLnBold("^3That lobby is gone. Open the lobby list at a gate.");
		return;
	}
	if(lobby.starting)
	{
		self iPrintLnBold("^3That lobby's match is already starting.");
		return;
	}
	self btd_lobby\_lobbies::join_lobby(lobby);
}
