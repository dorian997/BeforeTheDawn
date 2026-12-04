//================================================================================================
// File Name  : _lobby.gsc
// File Info  : Safe zone (lobby) server. No zombies and no damage. Players buy weapons at the
//              trader to try them, spend persistent currency at the upgrade bench, and join the
//              queue for a game server at its gate. When a group is ready the lobby writes a
//              ticket to each player's file and redirects them.
//
// Map entities (from the safe zone map plan), with dvar fallbacks for testing on any map:
//   script_origin  targetname "btd_trader"                     or  btd_lobby_trader  "x y z yaw"
//   trigger_use*   targetname "btd_upgrade"                    or  btd_lobby_upgrade "x y z"
//   trigger_*      targetname "btd_queue", script_noteworthy id or btd_lobby_gates  "id x y z;id x y z"
//
// Other dvars:
//   btd_game_servers  "id ip:port size;id ip:port size"  e.g. "survival1 1.2.3.4:28962 4"
//   btd_queue_wait    seconds the first player in a queue waits before a smaller group is sent (45)
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

main()
{
	level.btd_queue_wait = createdvar("btd_queue_wait", 45, 5, 600, "int");

	define_upgrades();

	game["menu_btd_upgrade"] = "btd_upgrade";
	precacheMenu(game["menu_btd_upgrade"]);
	precacheModel("body_trader");
	precacheShader("waypoint_trader");
	precacheShader("compass_waypoint_defend");
	precacheShader("compass_waypoint_target");
	precacheShader("compass_objpoint_satallite");
	level.btd_next_objective = 0;
	precacheString(&"Currency: ");
	precacheString(&"Queue position: ");

	parse_servers();

	thread setup_trader();
	thread setup_upgrade_bench();
	thread setup_gates();
	thread read_server_status();
	thread dispatcher();
	thread onPlayerConnect();
}

//================================================================================================
// Upgrades. Level n costs cost * n. Game servers apply them in _game.gsc.
//================================================================================================

define_upgrades()
{
	level.btd_upgrades = [];
	add_upgrade("armor", "Armor", 5, 100);	// +10 max health per level
	add_upgrade("cash", "Start cash", 5, 150);	// +250 starting money per level
}

add_upgrade(id, name, maxlevel, cost)
{
	u = spawnStruct();
	u.id = id;
	u.name = name;
	u.maxlevel = maxlevel;
	u.cost = cost;
	level.btd_upgrades[level.btd_upgrades.size] = u;
}

get_upgrade(id)
{
	for(i = 0; i < level.btd_upgrades.size; i++)
	{
		if(level.btd_upgrades[i].id == id)
			return level.btd_upgrades[i];
	}
	return undefined;
}

buy_upgrade(id)
{
	u = get_upgrade(id);
	if(!isDefined(u))
		return;

	if(!self.btd_persist)
	{
		self iPrintLnBold("^1Your GUID is missing, upgrades can't be saved.");
		return;
	}

	current = self get_int("upg_" + id);
	if(current >= u.maxlevel)
	{
		self iPrintLnBold(u.name + " ^7is already at max level.");
		return;
	}

	price = u.cost * (current + 1);
	currency = self get_int("currency");
	if(currency < price)
	{
		self iPrintLnBold("^1Not enough currency. ^7" + u.name + " costs " + price + ".");
		return;
	}

	self set_value("currency", currency - price);
	self set_value("upg_" + id, current + 1);

	if(!self save_player())
	{
		// Roll back so the player never pays for something that wasn't saved.
		self set_value("currency", currency);
		self set_value("upg_" + id, current);
		self iPrintLnBold("^1Saving failed, nothing was bought.");
		return;
	}

	self iPrintLnBold("^2" + u.name + " upgraded to level " + (current + 1) + ".");
	self update_upgrade_dvars();
	self.btd_currency_hud setValue(self get_int("currency"));
}

update_upgrade_dvars()
{
	self setClientDvar("ui_btd_currency", self get_int("currency"));
	for(i = 0; i < level.btd_upgrades.size; i++)
	{
		u = level.btd_upgrades[i];
		lvl = self get_int("upg_" + u.id);
		if(lvl >= u.maxlevel)
			text = u.name + ": level " + lvl + " (max)";
		else
			text = u.name + ": level " + lvl + ", next costs " + (u.cost * (lvl + 1));
		self setClientDvar("ui_btd_upg" + i, text);
	}
}

//================================================================================================
// Players
//================================================================================================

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

	self load_player();
	self.btd_queue = undefined;

	// A player coming back from a match is free; clear any ticket that was never used.
	if(self.btd_persist && self get_str("ticket_server") != "")
	{
		self set_value("ticket_server", "");
		self set_value("ticket_expires", 0);
		self save_player();
	}

	self create_hud();
	self btd_lobby\_progress::create_level_hud();
	self update_upgrade_dvars();
	self thread onMenuResponse();

	if(!self.btd_persist)
		self iPrintLnBold("^1No valid GUID: you can look around, but upgrades and matches need one.");
}

onMenuResponse()
{
	self endon("disconnect");

	while(1)
	{
		self waittill("menuresponse", menu, response);
		if(menu == game["menu_btd_upgrade"])
			self buy_upgrade(response);
	}
}

create_hud()
{
	self.btd_currency_hud = newClientHudElem(self);
	self.btd_currency_hud.x = 40;
	self.btd_currency_hud.y = 367;
	self.btd_currency_hud.alignX = "left";
	self.btd_currency_hud.alignY = "middle";
	self.btd_currency_hud.horzAlign = "left";
	self.btd_currency_hud.vertAlign = "top";
	self.btd_currency_hud.fontscale = 1.4;
	self.btd_currency_hud.archived = false;
	self.btd_currency_hud.label = &"Currency: ";
	self.btd_currency_hud setValue(self get_int("currency"));

	self.btd_queue_hud = newClientHudElem(self);
	self.btd_queue_hud.x = 40;
	self.btd_queue_hud.y = 330;
	self.btd_queue_hud.alignX = "left";
	self.btd_queue_hud.alignY = "middle";
	self.btd_queue_hud.horzAlign = "left";
	self.btd_queue_hud.vertAlign = "top";
	self.btd_queue_hud.fontscale = 1.4;
	self.btd_queue_hud.archived = false;
	self.btd_queue_hud.color = (0.4, 1, 0.4);
	self.btd_queue_hud.label = &"Queue position: ";
	self.btd_queue_hud.alpha = 0;
}

//================================================================================================
// Trader (weapons to try at the range; money is per visit, as on normal servers)
//================================================================================================

setup_trader()
{
	pos = undefined;
	ent = getEnt("btd_trader", "targetname");
	if(isDefined(ent))
	{
		pos = spawnStruct();
		pos.origin = ent.origin;
		pos.angles = ent.angles;
	}
	else
	{
		pos = parse_position(getdvar("btd_lobby_trader"));
	}

	if(!isDefined(pos))
	{
		println("^3BTD lobby: no trader position (btd_trader entity or btd_lobby_trader dvar)");
		return;
	}

	// Put the trader on the floor, like the normal trader does.
	origin = pos.origin;
	trace = bulletTrace(pos.origin + (0, 0, 40), pos.origin - (0, 0, 300), false, undefined);
	if(trace["fraction"] < 1)
		origin = trace["position"];

	trader = spawn("script_model", origin + (0, 0, 2));
	trader.angles = pos.angles;
	trader setModel("body_trader");
	add_marker(origin + (0, 0, 80), "compass_objpoint_satallite");

	thread trader_loop(origin);
	logPrint("BTD lobby: trader at " + int(origin[0]) + " " + int(origin[1]) + " " + int(origin[2]) + "\n");
}

// Opens the shop when a player stands near the trader and presses use. This checks the distance
// itself instead of using a trigger entity, so it doesn't depend on trigger sizes or heights.
trader_loop(origin)
{
	while(1)
	{
		wait 0.1;

		players = getEntArray("player", "classname");
		for(i = 0; i < players.size; i++)
		{
			p = players[i];
			if(!isDefined(p) || !isAlive(p) || p.sessionstate != "playing")
				continue;

			near = (distance(p.origin, origin) < 110);
			if(!near)
			{
				p.btd_near_trader = undefined;
				continue;
			}

			if(!isDefined(p.btd_near_trader))
			{
				p.btd_near_trader = true;
				p iPrintLn("Press ^3F^7 to open the trader shop");
			}

			// Open only on a fresh press (rising edge). While a menu is open the key release can be
			// swallowed, so a held/stuck key would re-send openMenu and toggle the window shut.
			if(!p useButtonPressed())
			{
				p.btd_use_held = undefined;
				continue;
			}
			if(isDefined(p.btd_use_held) || isDefined(p.btd_use_cooldown))
				continue;

			p.btd_use_held = true;
			p thread use_cooldown();
			logPrint("BTD lobby: " + p.name + " opened the trader shop (t=" + getTime() + ")\n");
			p btd_menus\buy_menu\_shop::open_shop();
		}
	}
}

// Waypoint icon visible through walls, plus an icon on the minimap / compass, so players can
// find the trader, bench and gates. compass_shader is the minimap icon.
add_marker(origin, compass_shader)
{
	if(level.btd_next_objective < 16)	// the engine has 16 objective slots
	{
		objective_add(level.btd_next_objective, "active", origin, compass_shader);
		level.btd_next_objective++;
	}

	marker = newHudElem();
	marker.x = origin[0];
	marker.y = origin[1];
	marker.z = origin[2];
	marker.alpha = 0.8;
	marker.archived = true;
	marker setShader("waypoint_trader", 8, 8);
	marker setWayPoint(true, "waypoint_trader");
}

//================================================================================================
// Upgrade bench
//================================================================================================

setup_upgrade_bench()
{
	triggers = getEntArray("btd_upgrade", "targetname");
	if(!triggers.size)
	{
		pos = parse_position(getdvar("btd_lobby_upgrade"));
		if(!isDefined(pos))
		{
			println("^3BTD lobby: no upgrade bench (btd_upgrade trigger or btd_lobby_upgrade dvar)");
			return;
		}
		triggers[0] = spawn("trigger_radius", pos.origin, 0, 80, 80);
	}

	for(i = 0; i < triggers.size; i++)
		add_marker(triggers[i].origin + (0, 0, 60), "compass_waypoint_defend");

	for(i = 0; i < triggers.size; i++)
		triggers[i] thread upgrade_trigger();
}

upgrade_trigger()
{
	is_use = (self.classname == "trigger_use" || self.classname == "trigger_use_touch");
	if(is_use)
		self setHintString("Press ^3F^7 to open upgrades");

	while(1)
	{
		self waittill("trigger", player);
		if(!isPlayer(player) || isDefined(player.btd_use_cooldown))
			continue;
		if(!is_use && !player useButtonPressed())
			continue;

		player thread use_cooldown();
		player update_upgrade_dvars();
		player openMenu(game["menu_btd_upgrade"]);
	}
}

use_cooldown()
{
	self endon("disconnect");
	self.btd_use_cooldown = true;
	wait 1;
	self.btd_use_cooldown = undefined;
}

//================================================================================================
// Game servers and queue
//================================================================================================

parse_servers()
{
	level.btd_servers = [];
	entries = strTok(getdvar("btd_game_servers"), ";");
	for(i = 0; i < entries.size; i++)
	{
		parts = strTok(entries[i], " ");
		if(parts.size < 2)
			continue;

		s = spawnStruct();
		s.id = parts[0];
		s.address = parts[1];
		s.slots = 4;
		if(parts.size > 2 && int(parts[2]) > 0)
			s.slots = int(parts[2]);
		s.queue = [];
		s.state = "unknown";
		s.players = 0;
		s.updated = 0;
		s.reserved_until = 0;
		level.btd_servers[level.btd_servers.size] = s;
	}

	if(!level.btd_servers.size)
		println("^3BTD lobby: btd_game_servers is empty, queues won't send anyone");
}

get_server(id)
{
	for(i = 0; i < level.btd_servers.size; i++)
	{
		if(level.btd_servers[i].id == id)
			return level.btd_servers[i];
	}
	return undefined;
}

setup_gates()
{
	gates = getEntArray("btd_queue", "targetname");
	for(i = 0; i < gates.size; i++)
	{
		if(isDefined(gates[i].script_noteworthy))
		{
			gates[i] thread gate_trigger(gates[i].script_noteworthy);
			add_marker(gates[i].origin + (0, 0, 60), "compass_waypoint_target");
		}
	}

	if(gates.size)
		return;

	entries = strTok(getdvar("btd_lobby_gates"), ";");
	for(i = 0; i < entries.size; i++)
	{
		parts = strTok(entries[i], " ");
		if(parts.size < 4)
			continue;
		pos = parse_position(parts[1] + " " + parts[2] + " " + parts[3]);
		trig = spawn("trigger_radius", pos.origin, 0, 64, 96);
		trig thread gate_trigger(parts[0]);
		add_marker(trig.origin + (0, 0, 60), "compass_waypoint_target");
	}
}

gate_trigger(id)
{
	is_use = (self.classname == "trigger_use" || self.classname == "trigger_use_touch");
	if(is_use)
		self setHintString("Press ^3F^7 to join or leave the queue");

	if(!isDefined(get_server(id)))
		println("^3BTD lobby: gate '" + id + "' has no entry in btd_game_servers");

	while(1)
	{
		self waittill("trigger", player);
		if(!isPlayer(player) || isDefined(player.btd_use_cooldown))
			continue;
		if(!is_use && !player useButtonPressed())
			continue;

		player thread use_cooldown();
		player toggle_queue(id);
	}
}

toggle_queue(id)
{
	s = get_server(id);
	if(!isDefined(s))
	{
		self iPrintLnBold("^1This gate is not connected to a server.");
		return;
	}

	if(isDefined(self.btd_queue) && self.btd_queue == id)
	{
		self leave_queue();
		self iPrintLnBold("You left the queue for ^3" + id);
		return;
	}

	if(!self.btd_persist)
	{
		self iPrintLnBold("^1You need a valid GUID to join matches.");
		return;
	}

	if(isDefined(self.btd_queue))
		self leave_queue();

	self.btd_queue = id;
	self.btd_queue_since = getTime();
	s.queue[s.queue.size] = self;
	self iPrintLnBold("You joined the queue for ^3" + id + " ^7(" + s.queue.size + "/" + s.slots + ")");
}

leave_queue()
{
	s = get_server(self.btd_queue);
	self.btd_queue = undefined;
	if(isDefined(self.btd_queue_hud))
		self.btd_queue_hud.alpha = 0;
	if(isDefined(s))
		s.queue = remove_player(s.queue, self);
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

// Drops players who disconnected or left this queue.
prune_queue(s)
{
	out = [];
	for(i = 0; i < s.queue.size; i++)
	{
		p = s.queue[i];
		if(isDefined(p) && isDefined(p.btd_queue) && p.btd_queue == s.id)
			out[out.size] = p;
	}
	s.queue = out;
}

read_server_status()
{
	while(1)
	{
		for(i = 0; i < level.btd_servers.size; i++)
		{
			s = level.btd_servers[i];
			data = read_kv_file(server_path(s.id));
			if(!isDefined(data))
			{
				s.state = "offline";
				continue;
			}
			if(isDefined(data["state"]))
				s.state = data["state"];
			s.players = to_int(data["players"]);
			s.updated = to_int(data["updated"]);
		}
		wait 2;
	}
}

server_available(s)
{
	now = getRealTime();
	if(s.state != "idle")
		return false;
	if(now - s.updated > 20)	// heartbeat is every 5 s, older means the server is down
		return false;
	if(now < s.reserved_until)	// a group is already on its way there
		return false;
	return true;
}

dispatcher()
{
	while(1)
	{
		wait 1;
		for(i = 0; i < level.btd_servers.size; i++)
		{
			s = level.btd_servers[i];
			prune_queue(s);

			for(q = 0; q < s.queue.size; q++)
			{
				s.queue[q].btd_queue_hud.alpha = 1;
				s.queue[q].btd_queue_hud setValue(q + 1);
			}

			if(!s.queue.size || !server_available(s))
				continue;

			waited = (getTime() - s.queue[0].btd_queue_since) / 1000;
			if(s.queue.size >= s.slots || waited >= level.btd_queue_wait)
				send_group(s);
		}
	}
}

send_group(s)
{
	count = s.slots;
	if(s.queue.size < count)
		count = s.queue.size;

	expires = getRealTime() + level.btd_ticket_time;
	s.reserved_until = expires;

	group = [];
	for(i = 0; i < count; i++)
		group[i] = s.queue[i];

	for(i = 0; i < group.size; i++)
	{
		p = group[i];
		p leave_queue();

		p set_value("ticket_server", s.id);
		p set_value("ticket_expires", expires);
		if(!p save_player())
		{
			p set_value("ticket_server", "");
			p iPrintLnBold("^1Could not save your match ticket, please queue again.");
			continue;
		}

		p thread redirect(s.address, "^2Match found! ^7Joining ^3" + s.id + "^7...");
	}
}
