//================================================================================================
// File Name  : _match_settings.gsc
// File Info  : Safe zone: match settings the lobby leader picks before the match starts.
//              They go into the lobby's request file as set_<dvar>=<value>; the supervisor
//              passes the allowed ones to the game server as +set on its command line, and
//              restarts the (still empty) game server when they change.
//
//              Rewards: currency and XP on the game server are multiplied by btd_reward_pct.
//              It comes from the difficulty tier the settings really reach: the highest preset
//              whose zombie health, damage and speed are all at or below the chosen values.
//              Picking "Hard" and then lowering zombie health therefore lowers the reward.
//
// Dvars: btd_match_maps  maps the leader can pick, separated by spaces ("" = no map choice,
//                        the supervisor's default_map is used)
//================================================================================================

init()
{
	level.btd_ms = [];
	//          id            label                    dvar                type    min  max   step default
	add_setting("difficulty", "Difficulty",            "",                 "list", 0,   3,    1,   1);
	add_setting("map",        "Map",                   "",                 "list", 0,   0,    1,   0);
	add_setting("waves",      "Waves",                 "btd_zombiewaves",  "int",  5,   50,   5,   15);
	add_setting("maxzombies", "Zombies at once",       "btd_maxzombies",   "int",  20,  50,   5,   40);
	add_setting("health",     "Zombie health",         "btd_zombiehealth", "int",  100, 2000, 50,  150);
	add_setting("damage",     "Zombie damage",         "btd_zomdmg",       "int",  1,   50,   1,   5);
	add_setting("speed",      "Zombie speed",          "btd_zomspeed",     "int",  1,   10,   1,   8);
	add_setting("grace",      "Break between waves",   "btd_grace_time",   "int",  10,  300,  10,  90);
	add_setting("night",      "Night",                 "btd_night",        "bool", 0,   1,    1,   1);
	add_setting("ammo",       "Ammo drops",            "btd_ammo_drops",   "bool", 0,   1,    1,   1);
	add_setting("trader",     "Trader in match",       "btd_trader",       "bool", 0,   1,    1,   1);
	add_setting("hardcore",   "Hardcore",              "scr_hardcore",     "bool", 0,   1,    1,   0);
	add_setting("pistols",    "Pistols only",          "scr_pistolonly",   "bool", 0,   1,    1,   0);

	// Difficulty presets: zombie health, damage, speed, and the reward in percent.
	level.btd_diff = [];
	add_difficulty("Easy",      100, 3,  6,  50);
	add_difficulty("Normal",    150, 5,  8,  100);
	add_difficulty("Hard",      300, 10, 9,  150);
	add_difficulty("Nightmare", 600, 20, 10, 200);

	level.btd_maps = strTok(getdvar("btd_match_maps"), " ");
	i = setting_index("map");
	level.btd_ms[i].max = level.btd_maps.size - 1;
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
	return "Rewards: x" + whole + "." + rest + " (" + d.name + ")";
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
		return level.btd_maps[v];
	}
	if(s.type == "bool")
	{
		if(v)
			return "On";
		return "Off";
	}
	if(s.id == "grace")
		return v + " s";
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
	return level.btd_diff[get_value(values, "difficulty")].name + ", " + get_value(values, "waves") + " waves";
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
		data["map"] = level.btd_maps[get_value(values, "map")];
	data["set_btd_reward_pct"] = "" + reward_pct(values);
	return data;
}
