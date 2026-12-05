//================================================================================================
// File Name  : _maps.gsc
// File Info  : Safe zone: browser for custom maps from GameBanana (CoD4 maps category).
//
//   The supervisor (tools/supervisor/btd_maps.py) keeps the list in btd_data/maps/catalog.txt.
//   When the lobby leader picks a map that is not installed yet, a request goes to
//   btd_data/maps/requests/gb<id>.txt; the supervisor downloads it, checks the files, test loads
//   it and installs it into usermaps/. Progress comes back in btd_data/maps/status.txt, and the
//   map is picked for the lobby as soon as it is ready. Only installed maps can be played.
//
//   Clicking a map only selects it: the preview (picture, name, author, size, short description)
//   comes from btd_data/maps/info/gb<id>.txt, which the supervisor writes after a request in
//   maps/info_requests/. Downloading starts only with the "Download & use" button.
//================================================================================================

#include btd_lobby\_common;

init_maps()
{
	game["menu_btd_maps"] = "btd_maps";
	precacheMenu(game["menu_btd_maps"]);

	level.btd_gb = [];			// struct per GameBanana map: id, name, author
	level.btd_gb_status = [];	// gb id -> struct: state, map, message
	level.btd_gb_rows = 10;		// rows in btd_maps.menu

	// Map pictures (TEST, 2 slots): materials btd_mapthumb_00/01 are in mod.ff, their pictures come
	// from zz_btd_thumbs.iwd written by the supervisor. thumbs.txt says which map has which slot;
	// it is read once, because the iwd is also only loaded at map start.
	precacheShader("btd_mapthumb_00");
	precacheShader("btd_mapthumb_01");
	level.btd_gb_thumbs = read_kv_file(level.btd_data_dir + "/maps/thumbs.txt");
	if(!isDefined(level.btd_gb_thumbs))
		level.btd_gb_thumbs = [];

	thread read_catalog();
	thread read_status();
}

read_catalog()
{
	while(1)
	{
		data = read_kv_file(level.btd_data_dir + "/maps/catalog.txt");
		if(isDefined(data))
		{
			list = [];
			count = to_int(data["count"]);
			for(i = 0; i < count; i++)
			{
				if(!isDefined(data["id" + i]))
					continue;
				e = spawnStruct();
				e.id = data["id" + i];
				e.name = data["name" + i];
				e.author = data["author" + i];
				if(!isDefined(e.name))
					e.name = "Map " + e.id;
				if(!isDefined(e.author))
					e.author = "";
				list[list.size] = e;
			}
			level.btd_gb = list;
		}
		wait 60;
	}
}

read_status()
{
	while(1)
	{
		data = read_kv_file(level.btd_data_dir + "/maps/status.txt");
		if(isDefined(data))
		{
			status = [];
			keys = getArrayKeys(data);
			for(i = 0; i < keys.size; i++)
			{
				parts = strTokKeepEmpty(data[keys[i]]);
				st = spawnStruct();
				st.state = parts[0];
				st.map = parts[1];
				st.message = parts[2];
				status[getSubStr(keys[i], 2)] = st;
			}
			level.btd_gb_status = status;
		}
		wait 2;
	}
}

// "state|map|message" -> 3 strings; strTok would drop the empty middle field.
strTokKeepEmpty(text)
{
	parts = [];
	parts[0] = "";
	parts[1] = "";
	parts[2] = "";
	n = 0;
	for(i = 0; i < text.size; i++)
	{
		if(text[i] == "|" && n < 2)
			n++;
		else
			parts[n] += text[i];
	}
	return parts;
}

get_status(id)
{
	if(isDefined(level.btd_gb_status[id]))
		return level.btd_gb_status[id];
	return undefined;
}

request_info(id)
{
	data = [];
	data["requested"] = "" + getRealTime();
	write_kv_file(level.btd_data_dir + "/maps/info_requests/gb" + id + ".txt", data);
}

read_info(id)
{
	return read_kv_file(level.btd_data_dir + "/maps/info/gb" + id + ".txt");
}

selected_entry()
{
	if(!isDefined(self.btd_gb_sel))
		return undefined;
	for(i = 0; i < level.btd_gb.size; i++)
	{
		if(level.btd_gb[i].id == self.btd_gb_sel)
			return level.btd_gb[i];
	}
	return undefined;
}

request_download(id)
{
	data = [];
	data["requested"] = "" + getRealTime();
	write_kv_file(level.btd_data_dir + "/maps/requests/gb" + id + ".txt", data);
}

//================================================================================================
// Menu
//================================================================================================

open_browser()
{
	self.btd_gb_page = 0;
	self.btd_gb_msg = "";
	self update_ui();
	self openMenu(game["menu_btd_maps"]);
}

onMapsMenuResponse(response)
{
	if(response == "open")
		self.btd_gb_open = true;
	else if(response == "close")
	{
		self.btd_gb_open = undefined;
		return;
	}
	else if(response == "next")
		self.btd_gb_page++;
	else if(response == "prev" && self.btd_gb_page > 0)
		self.btd_gb_page--;
	else if(getSubStr(response, 0, 3) == "map")
	{
		index = self.btd_gb_page * level.btd_gb_rows + int(getSubStr(response, 3));
		if(index < level.btd_gb.size)
		{
			// Only the preview; nothing is downloaded until "Download & use".
			self.btd_gb_sel = level.btd_gb[index].id;
			self.btd_gb_msg = "";
			request_info(self.btd_gb_sel);
		}
	}
	else if(response == "get")
	{
		entry = self selected_entry();
		if(isDefined(entry))
			self pick(entry);
	}
	self update_ui();
}

pick(entry)
{
	lobby = undefined;
	if(isDefined(self.btd_lobby))
		lobby = btd_lobby\_lobbies::find_lobby(self.btd_lobby);
	if(!isDefined(lobby) || lobby.leader != self)
	{
		self.btd_gb_msg = "^1Only the lobby leader can pick the map.";
		return;
	}
	if(lobby.starting)
	{
		self.btd_gb_msg = "^1The settings are locked while the server starts.";
		return;
	}

	st = get_status(entry.id);
	if(isDefined(st) && st.state == "ready")
	{
		self use_map(lobby, entry.id, st.map, entry.name);
		return;
	}
	if(isDefined(st) && st.state == "failed")
	{
		self.btd_gb_msg = "^1Map rejected: " + st.message;
		request_download(entry.id);	// the supervisor only retries after a while
		return;
	}

	lobby.pending_gb = entry.id;
	if(!isDefined(st))
		request_download(entry.id);
	self.btd_gb_msg = "^3Downloading and checking " + entry.name + "^3... it is picked when ready.";
	lobby btd_lobby\_lobbies::notify_members("The leader picked ^3" + entry.name + "^7 from GameBanana, downloading...");
}

use_map(lobby, id, map, name)
{
	if(btd_lobby\_match_settings::map_index(map) < 0)
		btd_lobby\_match_settings::refresh_installed_maps();
	if(btd_lobby\_match_settings::map_index(map) < 0)
	{
		self.btd_gb_msg = "^3" + name + " ^3is installed, it shows up in a few seconds.";
		lobby.pending_gb = id;	// check_pending picks it up
		return;
	}
	lobby.settings = btd_lobby\_match_settings::set_map(lobby.settings, map);
	lobby.pending_gb = undefined;
	self.btd_gb_msg = "^2Map set to " + name;
	lobby btd_lobby\_lobbies::notify_members("Map: ^3" + name);
}

// Called by the lobby manager every second: picks a downloaded map once it is ready.
check_pending(lobby)
{
	if(!isDefined(lobby.pending_gb))
		return;
	st = get_status(lobby.pending_gb);
	if(!isDefined(st))
		return;
	if(st.state == "failed")
	{
		lobby btd_lobby\_lobbies::notify_members("^1The map was rejected: " + st.message);
		lobby.pending_gb = undefined;
		return;
	}
	if(st.state != "ready" || lobby.starting)
		return;
	if(btd_lobby\_match_settings::map_index(st.map) < 0)
		btd_lobby\_match_settings::refresh_installed_maps();
	if(btd_lobby\_match_settings::map_index(st.map) < 0)
		return;
	lobby.settings = btd_lobby\_match_settings::set_map(lobby.settings, st.map);
	lobby.pending_gb = undefined;
	lobby btd_lobby\_lobbies::notify_members("^2Map ready: ^7" + btd_lobby\_match_settings::map_name(st.map));
}

state_text(st)
{
	if(!isDefined(st))
		return "";
	if(st.state == "ready")
		return "   ^2installed";
	if(st.state == "queued")
		return "   ^3waiting";
	if(st.state == "downloading")
		return "   ^3downloading";
	if(st.state == "checking")
		return "   ^3checking files";
	if(st.state == "testing")
		return "   ^3test loading";
	if(st.state == "failed")
		return "   ^1rejected";
	return "";
}

update_ui()
{
	if(!isDefined(self.btd_ui))
		self.btd_ui = [];
	if(!isDefined(self.btd_gb_page))
		self.btd_gb_page = 0;
	if(!isDefined(self.btd_gb_msg))
		self.btd_gb_msg = "";

	pages = int((level.btd_gb.size + level.btd_gb_rows - 1) / level.btd_gb_rows);
	if(pages < 1)
		pages = 1;
	if(self.btd_gb_page >= pages)
		self.btd_gb_page = pages - 1;

	for(row = 0; row < level.btd_gb_rows; row++)
	{
		index = self.btd_gb_page * level.btd_gb_rows + row;
		text = "";
		if(index < level.btd_gb.size)
		{
			e = level.btd_gb[index];
			text = e.name;
			if(isDefined(self.btd_gb_sel) && self.btd_gb_sel == e.id)
				text = "^3> ^7" + e.name;
			text += state_text(get_status(e.id));
		}
		self btd_lobby\_lobbies::set_ui("ui_btd_gb" + row, text);
	}

	page = "Page " + (self.btd_gb_page + 1) + "/" + pages;
	if(!level.btd_gb.size)
		page = "No map list yet (the supervisor loads it from GameBanana)";
	self btd_lobby\_lobbies::set_ui("ui_btd_gb_page", page);
	self btd_lobby\_lobbies::set_ui("ui_btd_gb_msg", self.btd_gb_msg);

	current = "";
	if(isDefined(self.btd_lobby))
	{
		lobby = btd_lobby\_lobbies::find_lobby(self.btd_lobby);
		if(isDefined(lobby))
			current = "Lobby map: ^3" + btd_lobby\_match_settings::map_name(level.btd_maps[btd_lobby\_match_settings::map_value(lobby.settings)]);
	}
	self btd_lobby\_lobbies::set_ui("ui_btd_gb_cur", current);

	// Picture of the last clicked map, if it has one ("" hides the picture).
	img = "";
	if(isDefined(self.btd_gb_sel) && isDefined(level.btd_gb_thumbs["gb" + self.btd_gb_sel]))
		img = level.btd_gb_thumbs["gb" + self.btd_gb_sel];
	self btd_lobby\_lobbies::set_ui("ui_btd_gb_img", img);

	self update_preview();
}

// Preview box of the selected map. All texts are short (the supervisor cuts the description).
update_preview()
{
	name = "";
	author = "";
	facts = "";
	desc = "";
	action = "";
	entry = self selected_entry();
	if(isDefined(entry))
	{
		name = entry.name;
		if(entry.author != "")
			author = "by " + entry.author;
		info = read_info(entry.id);
		if(!isDefined(info))
			desc = "^7Loading details...";
		else if(isDefined(info["error"]))
			desc = "^1" + info["error"];
		else
		{
			if(isDefined(info["size_mb"]) && info["size_mb"] != "")
				facts = info["size_mb"] + " MB";
			if(isDefined(info["downloads"]) && info["downloads"] != "")
				facts += "   " + info["downloads"] + " downloads";
			if(isDefined(info["date"]) && info["date"] != "")
				facts += "   " + info["date"];
			if(isDefined(info["desc"]) && info["desc"] != "")
				desc = info["desc"];
			else
				desc = "^7No description.";
		}

		st = get_status(entry.id);
		action = "Download & use";
		if(isDefined(st))
		{
			if(st.state == "ready")
				action = "Use this map";
			else if(st.state == "failed")
				action = "Rejected - try again";
			else
				action = "Downloading...";
		}
	}
	self btd_lobby\_lobbies::set_ui("ui_btd_gb_name", name);
	self btd_lobby\_lobbies::set_ui("ui_btd_gb_author", author);
	self btd_lobby\_lobbies::set_ui("ui_btd_gb_facts", facts);
	self btd_lobby\_lobbies::set_ui("ui_btd_gb_desc", desc);
	self btd_lobby\_lobbies::set_ui("ui_btd_gb_act", action);
}
