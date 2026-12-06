//================================================================================================
// File Name  : _match_settings.gsc
// File Info  : Safe zone: match settings the lobby leader picks before the match starts.
//              They go into the lobby's request file as set_<dvar>=<value>; the supervisor
//              passes the allowed ones to the game server as +set on its command line when
//              it starts the server (Start match). They are locked from then on.
//
//              Rewards: currency and XP on the game server are multiplied by btd_reward_pct.
//              It comes from the difficulty tier the settings really reach: the highest preset
//              whose zombie health, damage and speed are all at or below the chosen values.
//              Picking "Hard" and then lowering zombie health therefore lowers the reward.
//              Hardcore mode (btd_hardcore) is a separate on/off modifier on top of the difficulty:
//              friendly fire, no healing, stronger zombies, less ammo, and a bigger reward
//              (btd_hc_reward_pct, applied on the game server). See btd_general\_hardcore.gsc.
//
// Dvars: btd_match_maps        maps the leader can pick, separated by spaces ("" = all stock
//                              CoD4 multiplayer maps)
//        btd_match_maps_extra  maps added after that list, e.g. custom maps: "mp_pval mp_btd_maze"
//        btd_match_map_names   display names for maps that are not stock, as map:Name pairs
//                              separated by commas: "mp_pval:Pavlov,mp_btd_maze:BTD Maze"
//        Custom maps must be on the game servers, and players need them too (usermaps folder
//        or download through sv_wwwBaseURL).
//================================================================================================

init()
{
	level.btd_ms = [];
	//          id            label                    dvar                type    min  max   step default
	add_setting("difficulty", "Difficulty",            "",                 "list", 0,   3,    1,   1);
	add_setting("map",        "Map",                   "",                 "list", 0,   0,    1,   0);
	add_setting("waves",      "Waves",                 "btd_zombiewaves",  "int",  5,   50,   5,   15);
	add_setting("health",     "Zombie health",         "btd_zombiehealth", "int",  100, 2000, 50,  150);
	add_setting("damage",     "Zombie damage",         "btd_zomdmg",       "int",  1,   50,   1,   5);
	add_setting("speed",      "Zombie speed",          "btd_zomspeed",     "int",  1,   10,   1,   8);
	add_setting("grace",      "Break between waves",   "btd_grace_time",   "int",  10,  300,  10,  90);
	add_setting("night",      "Night",                 "btd_night",        "bool", 0,   1,    1,   1);
	add_setting("ammo",       "Ammo drops",            "btd_ammo_drops",   "bool", 0,   1,    1,   1);
	add_setting("trader",     "Trader in match",       "btd_trader",       "bool", 0,   1,    1,   1);
	add_setting("hardcore",   "Hardcore HUD (stock)",  "scr_hardcore",     "bool", 0,   1,    1,   0);
	add_setting("pistols",    "Pistols only",          "scr_pistolonly",   "bool", 0,   1,    1,   0);
	add_setting("boss",       "Boss wave every",       "btd_boss_interval","int",  0,   10,   1,   3);
	add_setting("bosshealth", "Boss health %",         "btd_boss_health",  "int",  50,  500,  25,  100);
	add_setting("bossdmg",    "Boss damage %",         "btd_boss_dmg",     "int",  50,  500,  25,  100);
	// Last on purpose: the menu rows follow this order, and this one is new. See btd_general\_hardcore.gsc.
	add_setting("hcmode",     "Hardcore mode",         "btd_hardcore",     "bool", 0,   1,    1,   0);

	// Difficulty presets: zombie health, damage, speed, and the reward in percent.
	level.btd_diff = [];
	add_difficulty("Easy",      100, 3,  6,  50);
	add_difficulty("Normal",    150, 5,  8,  100);
	add_difficulty("Hard",      300, 10, 9,  150);
	add_difficulty("Nightmare", 600, 20, 10, 200);

	// Stock maps in the order the -/+ buttons step through them (by display name).
	level.btd_map_names = [];
	level.btd_stock_maps = [];
	add_map_name("mp_convoy", "Ambush");
	add_map_name("mp_backlot", "Backlot");
	add_map_name("mp_bloc", "Bloc");
	add_map_name("mp_bog", "Bog");
	add_map_name("mp_broadcast", "Broadcast");
	add_map_name("mp_carentan", "Chinatown");
	add_map_name("mp_countdown", "Countdown");
	add_map_name("mp_crash", "Crash");
	add_map_name("mp_creek", "Creek");
	add_map_name("mp_crossfire", "Crossfire");
	add_map_name("mp_citystreets", "District");
	add_map_name("mp_farm", "Downpour");
	add_map_name("mp_killhouse", "Killhouse");
	add_map_name("mp_overgrown", "Overgrown");
	add_map_name("mp_pipeline", "Pipeline");
	add_map_name("mp_shipment", "Shipment");
	add_map_name("mp_showdown", "Showdown");
	add_map_name("mp_strike", "Strike");
	add_map_name("mp_vacant", "Vacant");
	add_map_name("mp_cargoship", "Wet Work");
	add_map_name("mp_crash_snow", "Winter Crash");

	level.btd_base_maps = strTok(getdvar("btd_match_maps"), " ");
	if(!level.btd_base_maps.size)
		level.btd_base_maps = level.btd_stock_maps;
	extra = strTok(getdvar("btd_match_maps_extra"), " ");
	for(m = 0; m < extra.size; m++)
		level.btd_base_maps[level.btd_base_maps.size] = extra[m];
	level.btd_maps = level.btd_base_maps;

	pairs = strTok(getdvar("btd_match_map_names"), ",");
	for(m = 0; m < pairs.size; m++)
	{
		kv = strTok(pairs[m], ":");
		if(kv.size == 2)
			level.btd_map_names[trim(kv[0])] = trim(kv[1]);
	}

	refresh_installed_maps();
	thread watch_installed_maps();

	i = setting_index("map");
	level.btd_ms[i].def = 0;
	for(m = 0; m < level.btd_maps.size; m++)
	{
		if(level.btd_maps[m] == "mp_crash")
			level.btd_ms[i].def = m;
	}
}

// Maps installed from GameBanana by the supervisor (btd_data/maps/installed.txt) come after the
// configured ones. New installs are appended, so the index a lobby has picked stays the same.
refresh_installed_maps()
{
	maps = level.btd_base_maps;
	data = btd_lobby\_common::read_kv_file(level.btd_data_dir + "/maps/installed.txt");
	if(isDefined(data))
	{
		count = btd_lobby\_common::to_int(data["count"]);
		for(i = 0; i < count; i++)
		{
			map = data["map" + i];
			if(!isDefined(map) || map == "" || map_index_in(maps, map) >= 0)
				continue;
			maps[maps.size] = map;
			if(isDefined(data["name" + i]) && data["name" + i] != "")
				level.btd_map_names[map] = data["name" + i];
		}
	}
	level.btd_maps = maps;
	level.btd_ms[setting_index("map")].max = level.btd_maps.size - 1;
}

watch_installed_maps()
{
	while(1)
	{
		wait 10;
		refresh_installed_maps();
	}
}

map_index_in(maps, map)
{
	for(i = 0; i < maps.size; i++)
	{
		if(maps[i] == map)
			return i;
	}
	return -1;
}

map_index(map)
{
	return map_index_in(level.btd_maps, map);
}

// Picks a map by file name in a lobby's settings. Returns false if the map is not in the list.
set_map(values, map)
{
	i = map_index(map);
	if(i < 0)
		return values;
	values[setting_index("map")] = i;
	return values;
}

// The lobby's map index, kept inside the list in case a map went away.
map_value(values)
{
	v = get_value(values, "map");
	if(v >= level.btd_maps.size)
		v = 0;
	return v;
}

add_map_name(map, name)
{
	level.btd_map_names[map] = name;
	level.btd_stock_maps[level.btd_stock_maps.size] = map;
}

// Drops spaces at both ends.
trim(text)
{
	first = 0;
	last = text.size - 1;
	while(first <= last && text[first] == " ")
		first++;
	while(last >= first && text[last] == " ")
		last--;
	if(first > last)
		return "";
	return getSubStr(text, first, last + 1);
}

map_name(map)
{
	if(isDefined(level.btd_map_names[map]))
		return level.btd_map_names[map];
	return map;
}


add_setting(id, label, dvar, type, min, max, step, def)
{
	s = spawnStruct();
	s.id = id;
	s.label = label;
	s.dvar = dvar;
	s.type = type;
	s.min = min;
	s.max = max;
	s.step = step;
	s.def = def;
	level.btd_ms[level.btd_ms.size] = s;
}

add_difficulty(name, health, damage, speed, reward)
{
	d = spawnStruct();
	d.name = name;
	d.health = health;
	d.damage = damage;
	d.speed = speed;
	d.reward = reward;
	level.btd_diff[level.btd_diff.size] = d;
}

setting_index(id)
{
	for(i = 0; i < level.btd_ms.size; i++)
	{
		if(level.btd_ms[i].id == id)
			return i;
	}
	return -1;
}

// Default values for a new lobby, indexed like level.btd_ms.
new_settings()
{
	values = [];
	for(i = 0; i < level.btd_ms.size; i++)
		values[i] = level.btd_ms[i].def;
	return values;
}

get_value(values, id)
{
	return values[setting_index(id)];
}

// dir is 1 or -1. Returns the changed array.
change(values, index, dir)
{
	if(index < 0 || index >= level.btd_ms.size)
		return values;

	s = level.btd_ms[index];
	if(s.max < s.min)
		return values;	// e.g. no maps to pick from

	v = values[index];
	if(s.type == "bool")
	{
		v = 1 - v;
	}
	else if(s.type == "list")
	{
		v += dir;
		if(v > s.max)
			v = s.min;
		if(v < s.min)
			v = s.max;
	}
	else
	{
		v += dir * s.step;
		if(v > s.max)
			v = s.max;
		if(v < s.min)
			v = s.min;
	}
	values[index] = v;

	// Picking a difficulty sets zombie health, damage and speed to its preset.
	if(s.id == "difficulty")
	{
		d = level.btd_diff[v];
		values[setting_index("health")] = d.health;
		values[setting_index("damage")] = d.damage;
		values[setting_index("speed")] = d.speed;
	}
	return values;
}

// Index into level.btd_diff of the tier the settings really reach (0 = Easy).
effective_tier(values)
{
	health = get_value(values, "health");
	damage = get_value(values, "damage");
	speed = get_value(values, "speed");

	tier = 0;
	for(i = 0; i < level.btd_diff.size; i++)
	{
		d = level.btd_diff[i];
		if(health >= d.health && damage >= d.damage && speed >= d.speed)
			tier = i;
	}
	return tier;
}

reward_pct(values)
{
	return level.btd_diff[effective_tier(values)].reward;
}

reward_text(values)
{
	d = level.btd_diff[effective_tier(values)];
	pct = d.reward;
	whole = int(pct / 100);
	rest = int((pct - whole * 100) / 10);
	text = "Rewards: x" + whole + "." + rest + " (" + d.name + ")";
	if(get_value(values, "hcmode"))
	{
		// The game server applies btd_hc_reward_pct on top; it is read here from the lobby's own config.
		hc = getDvarInt("btd_hc_reward_pct");
		if(hc < 100)
			hc = 150;
		total = int(pct * hc / 100);
		text = "Rewards: x" + int(total / 100) + "." + int((total - int(total / 100) * 100) / 10) + " (" + d.name + " + Hardcore)";
	}
	return text;
}

value_text(values, index)
{
	s = level.btd_ms[index];
	v = values[index];

	if(s.id == "difficulty")
		return level.btd_diff[v].name;
	if(s.id == "map")
	{
		if(!level.btd_maps.size)
			return "";
		return map_name(level.btd_maps[map_value(values)]);
	}
	if(s.type == "bool")
	{
		if(v)
			return "On";
		return "Off";
	}
	if(s.id == "grace")
		return v + " s";
	if(s.id == "boss")
	{
		if(v == 0)
			return "Off";
		if(v == 1)
			return "wave";
		return v + " waves";
	}
	return "" + v;
}

// Row text for the settings menu; "" hides the row.
row_text(values, index)
{
	s = level.btd_ms[index];
	if(s.id == "map" && !level.btd_maps.size)
		return "";
	return s.label + ":   ^3" + value_text(values, index);
}

// Short line for the lobby browser, e.g. "Hard, 20 waves".
summary(values)
{
	text = level.btd_diff[get_value(values, "difficulty")].name + ", " + get_value(values, "waves") + " waves";
	if(get_value(values, "hcmode"))
		text += ", Hardcore";
	if(level.btd_maps.size)
		text = map_name(level.btd_maps[map_value(values)]) + ", " + text;
	return text;
}

// Adds the settings to a request file's data.
add_to_request(data, values)
{
	for(i = 0; i < level.btd_ms.size; i++)
	{
		s = level.btd_ms[i];
		if(s.dvar != "")
			data["set_" + s.dvar] = "" + values[i];
	}
	if(level.btd_maps.size)
		data["map"] = level.btd_maps[map_value(values)];
	data["set_btd_reward_pct"] = "" + reward_pct(values);
	return data;
}
