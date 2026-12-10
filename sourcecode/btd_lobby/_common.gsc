//================================================================================================
// File Name  : _common.gsc
// File Info  : Safe zone (lobby) / game server roles. Shared helpers: role dvars, per-player data
//              files, server status files and the client redirect.
//              Needs a CoD4X server (FS_* file functions, getRealTime).
//
// Dvars (set in btd_lobby.cfg):
//   btd_server_role     ""      = normal BTD server (default, nothing changes)
//                       "lobby" = safe zone: no zombies, no damage, upgrades and queue
//                       "game"  = match server: only accepts players sent by the lobby
//   btd_server_id       id of this game server, set by the supervisor ("g<port>")
//   btd_lobby_address   ip:port of the safe zone, game servers send players back there (the
//                       fallback when the supervisor lists several zones in zones/return.txt)
//   btd_data_dir        folder (inside fs_game) shared by all servers, default "btd_data"
//   btd_ticket_time     seconds a match ticket stays valid, default 60
//   btd_test_name_id    1 = use the player name when there is no GUID (local tests only)
//================================================================================================

#include btd_general\_dvardef;

// Called once from _globallogic at gametype start, before any wait (precache happens here).
init()
{
	btd_lobby\_progress::setup(); // XP and currency settings, used on every server

	role = tolower(getdvar("btd_server_role"));
	if(role != "lobby" && role != "game")
		role = "";

	level.btd_role = role;
	if(level.btd_role == "")
		return;

	btd_lobby\_challenges::setup();	// daily / weekly challenges and login reward settings

	level.btd_server_id = getdvar("btd_server_id");
	level.btd_lobby_address = getdvar("btd_lobby_address");
	level.btd_data_dir = createdvar("btd_data_dir", "btd_data", 0, 0, "string");
	level.btd_ticket_time = createdvar("btd_ticket_time", 60, 10, 600, "int");

	game["menu_btd_redirect"] = "btd_redirect";
	precacheMenu(game["menu_btd_redirect"]);

	if(level.btd_role == "lobby")
		btd_lobby\_lobby::main();
	else
		btd_lobby\_game::main();

	btd_lobby\_social::setup();	// friends and party (after the zone name and lobbies exist)
}

// A short-lived effect. The glow, blink and afterburner effects are looping effects: playFx starts
// them and nothing ever stops them (they pile up until FX_ELEM_LIMIT, glare forever and make
// the client hitch). spawnFx gives a handle, so the effect is deleted again after `life` seconds.
// At most 150 live at once; beyond that the effect is skipped.
fx_pulse(fxid, pos, forward, life)
{
	if(!isDefined(fxid))
		return;
	if(!isDefined(level.btd_fx_live))
		level.btd_fx_live = 0;
	if(level.btd_fx_live >= 150)
		return;
	if(!isDefined(forward))
		forward = (0, 0, 1);
	if(!isDefined(life))
		life = 0.6;
	fx = spawnFx(fxid, pos, forward, anglesToUp(vectorToAngles(forward)));
	if(!isDefined(fx))
		return;
	triggerFx(fx);
	level.btd_fx_live++;
	level thread fx_expire(fx, life);
}

fx_expire(fx, life)
{
	wait life;
	if(isDefined(fx))
		fx delete();
	level.btd_fx_live--;
}

is_lobby()
{
	return (isDefined(level.btd_role) && level.btd_role == "lobby");
}

is_game()
{
	return (isDefined(level.btd_role) && level.btd_role == "game");
}

//================================================================================================
// key=value files
//================================================================================================

// Returns an array indexed by key, or undefined if the file does not exist or can't be opened.
read_kv_file(path)
{
	if(!FS_TestFile(path))
		return undefined;

	f = FS_FOpen(path, "read");
	if(!isDefined(f) || f <= 0)
		return undefined;

	data = [];
	while(1)
	{
		line = FS_ReadLine(f);
		if(!isDefined(line))
			break;

		eq = find_char(line, "=");
		if(eq < 1)
			continue;

		data[getSubStr(line, 0, eq)] = getSubStr(line, eq + 1);
	}

	FS_FClose(f);
	return data;
}

write_kv_file(path, data)
{
	f = FS_FOpen(path, "write");
	if(!isDefined(f) || f <= 0)
		return false;

	ok = true;
	keys = getArrayKeys(data);
	for(i = 0; i < keys.size; i++)
	{
		if(!FS_WriteLine(f, keys[i] + "=" + data[keys[i]]))
			ok = false;
	}

	FS_FClose(f);
	return ok;
}

find_char(str, c)
{
	for(i = 0; i < str.size; i++)
	{
		if(str[i] == c)
			return i;
	}
	return -1;
}

to_int(value)
{
	if(!isDefined(value) || value == "")
		return 0;
	return int(value);
}

//================================================================================================
// Player data: one file per GUID, btd_data/players/<guid>.txt
// Rule: a player is only on one server at a time, and only that server writes the file.
//================================================================================================

player_key()
{
	guid = tolower(self getGuid());
	allowed = "0123456789abcdefghijklmnopqrstuvwxyz";
	clean = "";
	for(i = 0; i < guid.size; i++)
	{
		if(isSubStr(allowed, guid[i]))
			clean += guid[i];
	}

	if(clean == "" || clean == "0")
	{
		// Local testing only: a LAN server may give no GUID, so fall back to the player name.
		// Never enable this on a public server, anyone could use someone else's name.
		if(getdvarint("btd_test_name_id") != 1)
			return undefined;

		name = tolower(self.name);
		clean = "";
		for(i = 0; i < name.size; i++)
		{
			if(isSubStr(allowed, name[i]))
				clean += name[i];
		}
		if(clean == "")
			return undefined;
		return "name_" + clean;
	}
	return clean;
}

player_path(key)
{
	return level.btd_data_dir + "/players/" + key + ".txt";
}

// Loads the player's data into self.btd_data. self.btd_persist is false when the player has no
// usable GUID; such players can stay in the lobby but can't save upgrades or join matches.
load_player()
{
	self.btd_data = [];
	self.btd_data["version"] = "1";
	self.btd_data["currency"] = "0";

	self.btd_key = self player_key();
	self.btd_persist = isDefined(self.btd_key);
	if(!self.btd_persist)
		return false;

	data = read_kv_file(player_path(self.btd_key));
	if(isDefined(data))
	{
		keys = getArrayKeys(data);
		for(i = 0; i < keys.size; i++)
			self.btd_data[keys[i]] = data[keys[i]];

		// Files from before the trader money was merged into currency (1 per kill then, 10 now):
		// scale the old balance up once so earlier play keeps its value.
		if(self get_str("cur_v") == "")
		{
			self set_value("currency", self get_int("currency") * 10);
			self set_value("cur_v", 2);
		}

		// A trade whose commit was cut short (crash, full disk) is finished here.
		self btd_lobby\_trade::recover();
	}
	else if(!FS_TestFile(player_path(self.btd_key)))
	{
		// Brand new player: enough currency for a first weapon at the trader.
		start = 1000;
		if(isDefined(level.btd_start_currency))
			start = level.btd_start_currency;
		self set_value("currency", start);
		self set_value("cur_v", 2);
	}

	return true;
}

save_player()
{
	if(!isDefined(self.btd_persist) || !self.btd_persist)
		return false;

	self.btd_data["version"] = "1";
	// A party is remembered for a few minutes, so it survives the change of server (_social.gsc).
	if(isDefined(self.btd_pl) && self.btd_pl != "")
		self.btd_data["party_seen"] = "" + getRealTime();
	return write_kv_file(player_path(self.btd_key), self.btd_data);
}

get_int(key)
{
	return to_int(self.btd_data[key]);
}

get_str(key)
{
	if(!isDefined(self.btd_data[key]))
		return "";
	return self.btd_data[key];
}

set_value(key, value)
{
	self.btd_data[key] = "" + value;
}

//================================================================================================
// Server status: btd_data/servers/<id>.txt, written only by that game server
//================================================================================================

server_path(id)
{
	return level.btd_data_dir + "/servers/" + id + ".txt";
}

//================================================================================================
// Redirect: the server can't move a client, so it sets a client dvar with the connect command and
// opens a menu whose onOpen runs "vstr ui_btd_target" on the client.
//================================================================================================

// Game servers are locked with a password (g_password, see tools/supervisor/btd_supervisor.py,
// lock_game_servers). The supervisor writes it to btd_data/secret/<server id>.txt; only the lobby
// side reads it, and only to put it into the connect command of a player it sends there.
// "" when the server is not locked, or the file is missing.
server_password(server_id)
{
	if(!isDefined(server_id) || server_id == "")
		return "";
	data = read_kv_file(level.btd_data_dir + "/secret/" + server_id + ".txt");
	if(!isDefined(data) || !isDefined(data["password"]))
		return "";	// not locked, or no file (a locked server then refuses the player)
	pw = data["password"];
	// GSC can't compare strings with < or > (the old range check was always false, so every
	// password was dropped and players got "Invalid Password"); look each character up instead.
	// == on strings ignores case, so lower case letters and digits cover the upper case ones too.
	allowed = "abcdefghijklmnopqrstuvwxyz0123456789";
	if(pw.size == 0)
		return "";
	for(i = 0; i < pw.size; i++)
	{
		if(find_char(allowed, pw[i]) < 0)
		{
			printLn("btd: password file of " + server_id + " has an unexpected character, not sending it");
			return "";	// not a password we wrote; never put it into a console command
		}
	}
	return pw;
}

// password: the game server's password (server_password), "" for a safe zone. The client keeps it in its
// "password" dvar, so it is also used when the player reconnects by hand after a dropped connection.
// Connecting to a safe zone clears it again.
redirect(address, message, password)
{
	self endon("disconnect");

	if(!isDefined(address) || address == "")
		return;

	if(isDefined(message))
		self iPrintLnBold(message);

	if(isDefined(password) && password != "")
		self setClientDvar("ui_btd_target", "set password " + password + "; connect " + address);
	else
		self setClientDvar("ui_btd_target", "reset password; connect " + address);
	wait 1;
	self openMenu(game["menu_btd_redirect"]);
}

send_to_lobby(message)
{
	address = self btd_lobby\_social::return_address();	// a party goes back together
	// Everyone else goes through the entry server when the supervisor lists one (return.txt "entry"):
	// it picks the zone from the live counts for all game servers together (_lobby::gate_player).
	if(!(self btd_lobby\_social::returns_with_party()))
	{
		entry = lobby_entry_address();
		if(entry != "")
			address = entry;
	}
	// Tell the safe zone that this player is coming back, so it keeps a slot for them (see
	// _lobby::playerConnected, btd_zone_reserve).
	if(self.btd_persist && isDefined(self.btd_key))
	{
		self set_value("return_until", getRealTime() + 120);
		self save_player();
	}
	if(address == "")
	{
		self iPrintLnBold("^1btd_lobby_address is not set on this server.");
		return;
	}
	self thread redirect(address, message);
}

// The safe zone a player goes back to. With several zones the supervisor lists them in
// zones/return.txt with their free slots (see tools/supervisor/btd_zonescale.py); the players are
// spread over them in proportion to the free slots, so an empty new zone fills first and a full
// zone gets nobody. Without that file (or when it is old, or every zone is full) it is
// btd_lobby_address.
// exclude_port > 0: for a safe zone that is nearly full and wants to send a new player elsewhere. The
// zone on that port is left out, only zones with more than min_free free slots are used, and there
// is no fallback (returns "" when nothing fits).
// need > 1: a party that must stay together; only zones with room for all of them are used (when
// there is none, the party is sent like single players).
lobby_return_address(exclude_port, min_free, need)
{
	if(!isDefined(exclude_port))
		exclude_port = 0;
	if(!isDefined(min_free))
		min_free = 0;
	if(!isDefined(need))
		need = 1;
	fallback = level.btd_lobby_address;
	if(exclude_port > 0)
		fallback = "";
	data = read_kv_file(level.btd_data_dir + "/zones/return.txt");
	if(!isDefined(data) || !isDefined(data["updated"]) || getRealTime() - to_int(data["updated"]) > 30)
		return fallback;

	// Players taken since the file was written count against the free slots of their zone.
	if(!isDefined(level.btd_return_version) || level.btd_return_version != data["updated"])
	{
		level.btd_return_version = data["updated"];
		level.btd_return_used = [];
	}

	count = to_int(data["count"]);
	total = 0;
	for(i = 0; i < count; i++)
	{
		free = return_free(data, i, exclude_port, min_free);
		if(free >= need)
			total += free;
	}
	if(total <= 0 && need > 1)
		return lobby_return_address(exclude_port, min_free, 1);
	if(total <= 0)
		return fallback;

	pick = randomInt(total);
	for(i = 0; i < count; i++)
	{
		free = return_free(data, i, exclude_port, min_free);
		if(free < need)
			continue;
		if(pick < free)
		{
			if(!isDefined(level.btd_return_used[i]))
				level.btd_return_used[i] = 0;
			level.btd_return_used[i] = level.btd_return_used[i] + need;
			return data["addr" + i];
		}
		pick -= free;
	}
	return fallback;
}

// The entry server's address from return.txt (written by the supervisor when "gate_port" is set), or "".
lobby_entry_address()
{
	data = read_kv_file(level.btd_data_dir + "/zones/return.txt");
	if(!isDefined(data) || !isDefined(data["updated"]) || getRealTime() - to_int(data["updated"]) > 30)
		return "";
	if(!isDefined(data["entry"]))
		return "";
	return data["entry"];
}

// Free slots of zone i in return.txt that a player may be sent to (0 = not this one).
return_free(data, i, exclude_port, min_free)
{
	if(!isDefined(data["addr" + i]))
		return 0;
	if(exclude_port > 0)
	{
		parts = strTok(data["addr" + i], ":");
		if(parts.size > 1 && int(parts[parts.size - 1]) == exclude_port)
			return 0;
	}
	free = to_int(data["free" + i]) - min_free;
	if(isDefined(level.btd_return_used[i]))
		free -= level.btd_return_used[i];
	return free;
}

// Parses "x y z" or "x y z yaw" (whole numbers). Returns a struct with origin and angles, or undefined.
parse_position(str)
{
	parts = strTok(str, " ");
	if(parts.size < 3)
		return undefined;

	pos = spawnStruct();
	pos.origin = (int(parts[0]), int(parts[1]), int(parts[2]));
	pos.angles = (0, 0, 0);
	if(parts.size > 3)
		pos.angles = (0, int(parts[3]), 0);
	return pos;
}

// Match difficulty 0 Easy, 1 Normal, 2 Hard, 3 Nightmare, 4 Insane. The leader only picks the tier
// (_match_settings.gsc), which sets btd_zombiehealth to 150 / 300 / 500 / 900 / 1500 on the game
// server, so the tier is read back from that dvar (nearest preset; a server without a preset
// counts as Normal).
difficulty_tier()
{
	h = getDvarInt("btd_zombiehealth");
	if(h <= 0 || h == 300)
		return 1;
	if(h <= 225)
		return 0;
	if(h <= 400)
		return 1;
	if(h <= 700)
		return 2;
	if(h <= 1200)
		return 3;
	return 4;
}
