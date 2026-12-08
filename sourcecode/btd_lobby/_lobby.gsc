//================================================================================================
// File Name  : _lobby.gsc
// File Info  : Safe zone (lobby) server. No zombies and no damage. Players buy weapons at the
//              trader to try them, spend persistent currency at the upgrade bench (also where the
//              class is picked, btd_lobby\_classes.gsc), and open the
//              lobby browser at a gate to create or join a lobby, or join a running match
//              (btd_lobby\_lobbies.gsc).
//
// Map entities (from the safe zone map plan), with dvar fallbacks for testing on any map:
//   script_origin  targetname "btd_trader"                     or  btd_lobby_trader  "x y z yaw"
//   trigger_use*   targetname "btd_upgrade"                    or  btd_lobby_upgrade "x y z"
//   trigger_*      targetname "btd_queue"                      or  btd_lobby_gates  "id x y z;id x y z"
//                  (every gate opens the same lobby browser; the id is only a label now)
//
// Game servers are started on demand by tools/supervisor/btd_supervisor.py.
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

main()
{
	define_upgrades();

	game["menu_btd_upgrade"] = "btd_upgrade";
	precacheMenu(game["menu_btd_upgrade"]);
	game["menu_btd_class"] = "btd_class";	// class picker, btd_lobby\_classes.gsc
	precacheMenu(game["menu_btd_class"]);
	btd_lobby\_stats::init_menu();	// statistics and leaderboard, btd_lobby\_stats.gsc
	btd_lobby\_challenges::init_menu();	// daily and weekly challenges, btd_lobby\_challenges.gsc
	precacheModel("body_trader");
	precacheShader("waypoint_trader");
	precacheShader("compass_waypoint_defend");
	precacheShader("compass_waypoint_target");
	precacheShader("compass_objpoint_satallite");
	level.btd_next_objective = 0;

	level.btd_gate = (getdvar("btd_zone_gate") == "1");	// the fixed entry server, see gate_player
	level.btd_gate_waiting = 0;

	btd_lobby\_lobbies::main();
	btd_lobby\_trade::setup();	// player to player trading, btd_lobby\_trade.gsc

	thread setup_trader();
	thread setup_upgrade_bench();
	thread setup_gates();
	thread onPlayerConnect();
	if(level.btd_gate)
		thread gate_publish_loop();
}

//================================================================================================
// Upgrades, paid with currency. Level n costs cost * n. Armor is applied in _game.gsc, Bounty in
// btd_lobby\_progress::earn_kill_currency. Bounty keeps the id "cash" (upg_cash in the player
// file) because it replaced the old Start cash upgrade.
//================================================================================================

define_upgrades()
{
	level.btd_upgrades = [];
	add_upgrade("armor", "Armor", 5, 400);	// +10 max health per level (6,000 for all 5)
	add_upgrade("cash", "Bounty", 5, 500);	// +10% currency per kill per level (7,500 for all 5)
	add_upgrade("slot2", "Second Primary Slot", 1, 15000);	// carry 2 main weapons, from level 70
	level.btd_upgrades[2].unlock = 70;

	// Hoverboard (btd_lobby\_hoverboard.gsc): prestige item, bought once, used in matches.
	if(createdvar("btd_hoverboard", 1, 0, 1, "int"))
	{
		add_upgrade("hoverboard", "Hoverboard", 1, createdvar("btd_hoverboard_price", 20000, 0, 100000000, "int"));
		level.btd_upgrades[3].prestige = createdvar("btd_hoverboard_prestige", 1, 0, 100, "int");
		level.btd_upgrades[3].bought_msg = "fly for " + createdvar("btd_hoverboard_time", 20, 1, 300, "int") + " s in matches (Abilities menu or key 8) and keep shooting.";
	}
}

add_upgrade(id, name, maxlevel, cost)
{
	u = spawnStruct();
	u.unlock = 0;
	u.prestige = 0;	// prestige rank needed to buy it
	u.bought_msg = "you can carry two main weapons.";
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

	if(self btd_lobby\_progress::get_level() < u.unlock)
	{
		self iPrintLnBold("^1" + u.name + " ^7unlocks at level ^3" + u.unlock);
		return;
	}

	if(self btd_lobby\_progress::get_prestige() < u.prestige)
	{
		self iPrintLnBold("^1" + u.name + " ^7needs prestige rank ^3" + u.prestige);
		return;
	}

	current = self get_int("upg_" + id);
	if(current >= u.maxlevel)
	{
		self iPrintLnBold(u.name + " ^7is already at max level.");
		return;
	}

	price = self btd_lobby\_abilities::upgrade_price(u.cost * (current + 1));	// Engineer: Thrifty
	if(self btd_lobby\_progress::get_currency() < price)
	{
		self iPrintLnBold("^1Not enough currency. ^7" + u.name + " costs " + btd_lobby\_progress::format_currency(price) + ".");
		return;
	}

	// The level goes into the same save as the payment; roll it back if that save fails, so the
	// player never pays for something that wasn't saved.
	self set_value("upg_" + id, current + 1);
	if(!self btd_lobby\_progress::spend_currency(price))
	{
		self set_value("upg_" + id, current);
		self iPrintLnBold("^1Saving failed, nothing was bought.");
		return;
	}

	if(u.maxlevel == 1)
		self iPrintLnBold("^2" + u.name + " bought: ^7" + u.bought_msg);
	else
		self iPrintLnBold("^2" + u.name + " upgraded to level " + (current + 1) + ".");
	self update_upgrade_dvars();
}

update_upgrade_dvars()
{
	self setClientDvar("ui_btd_currency", btd_lobby\_progress::format_currency(self btd_lobby\_progress::get_currency()));
	self setClientDvar("ui_btd_prestige", self btd_lobby\_progress::prestige_status());
	for(i = 0; i < level.btd_upgrades.size; i++)
	{
		u = level.btd_upgrades[i];
		lvl = self get_int("upg_" + u.id);
		if(u.maxlevel == 1 && lvl >= 1)
			text = u.name + ": bought";
		else if(lvl >= u.maxlevel)
			text = u.name + ": level " + lvl + " (max)";
		else if(self btd_lobby\_progress::get_prestige() < u.prestige)
			text = u.name + ": needs prestige " + u.prestige;
		else if(self btd_lobby\_progress::get_level() < u.unlock)
			text = u.name + ": unlocks at level " + u.unlock;
		else if(u.maxlevel == 1)
			text = u.name + ": costs " + btd_lobby\_progress::format_currency(self btd_lobby\_abilities::upgrade_price(u.cost));
		else
			text = u.name + ": level " + lvl + ", next costs " + btd_lobby\_progress::format_currency(self btd_lobby\_abilities::upgrade_price(u.cost * (lvl + 1)));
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

	if(level.btd_gate)
	{
		self gate_player();
		return;
	}

	self load_player();
	self.btd_lobby = undefined;

	if(self zone_nearly_full())
		return;

	// A player coming back from a match is free; clear any ticket that was never used.
	if(self.btd_persist && self get_str("ticket_server") != "")
	{
		self set_value("ticket_server", "");
		self set_value("ticket_expires", 0);
		self save_player();
	}

	self btd_lobby\_stats::on_connect();	// name for the leaderboard
	self btd_lobby\_progress::create_level_hud();	// the currency HUD is the buy menu's, on every server
	self thread btd_lobby\_progress::apply_prestige_badge();
	self update_upgrade_dvars();
	self thread onMenuResponse();
	self thread btd_menus\buy_menu\_shop::saved_loadout_loop();	// weapons bought earlier
	self thread btd_lobby\_abilities::player_init();	// class ability keys and HUD
	self thread btd_lobby\_cosmetics::player_init();	// trail and title
	self thread btd_lobby\_trade::player_init();	// trade requests and cleanup
	self thread btd_lobby\_social::player_connected();	// friends and party

	if(!self.btd_persist)
		self iPrintLnBold("^1No valid GUID: you can look around, but upgrades and matches need one.");
}

//================================================================================================
// Entry server (btd_zone_gate "1"): the one fixed address players connect to. It is a safe zone
// server that never keeps a player: it sends every new player at once to a zone from
// zones/return.txt (written by the supervisor from the live player counts) that has room for new
// players, i.e. more than btd_zone_reserve free slots. Players only stay here for a second or two,
// so give it sv_maxclients 64 and it can't be "full" before this script runs (a full CoD4X server
// rejects the client in the engine). When every zone is full the player waits here while the
// supervisor starts a new zone (it reads zones/gate.txt, see publish below). It doesn't write a
// zone file, so it is never listed as a zone or counted as free space.
//================================================================================================

gate_player()
{
	self endon("disconnect");

	self.btd_persist = false;	// nothing is saved on this visit
	reserve = int(getdvar("btd_zone_reserve"));
	// A player coming back from a match may use the reserved slots (send_to_lobby marks them).
	self load_player();
	if(self.btd_persist && self get_int("return_until") > getRealTime())
		reserve = 0;
	self.btd_persist = false;
	max_wait = createdvar("btd_gate_wait", 120, 5, 3600, "int");
	port = int(getdvar("net_port"));
	waited = 0;
	counted = false;

	while(1)
	{
		address = lobby_return_address(port, reserve);	// never ourselves, no fallback
		if(address != "")
		{
			if(counted)
				level.btd_gate_waiting--;
			self thread redirect(address, "^2Welcome! ^7Taking you to a safe zone...");
			return;
		}

		if(!counted)
		{
			counted = true;
			level.btd_gate_waiting++;
		}
		if(waited >= max_wait)
		{
			// Waited long enough: try the fixed fallback address, if there is one.
			level.btd_gate_waiting--;
			if(level.btd_lobby_address != "")
				self thread redirect(level.btd_lobby_address, "^3Still looking for a free safe zone...");
			return;
		}
		self iPrintLnBold("^3All safe zones are full. ^7A new one is starting, please wait...");
		wait 5;
		waited += 5;
	}
}

// Tells the supervisor how many players wait here, so it starts a zone for them (btd_zonescale.py).
gate_publish_loop()
{
	wait 1;
	while(1)
	{
		data = [];
		data["updated"] = "" + getRealTime();
		data["waiting"] = "" + level.btd_gate_waiting;
		write_kv_file(level.btd_data_dir + "/zones/gate.txt", data);
		wait 2;
	}
}

// The last btd_zone_reserve slots of a zone are kept for players coming back from a match. A new
// player who connects into one of them is sent to another zone that has room (zones/return.txt,
// written by the supervisor). The engine itself rejects clients only when every slot is taken, so
// this is the soonest a zone can redirect. Returns true when the player is being sent away.
zone_nearly_full()
{
	reserve = int(getdvar("btd_zone_reserve"));
	if(reserve <= 0)
		return false;
	maxclients = int(getdvar("sv_maxclients"));
	if(level.players.size <= maxclients - reserve)
		return false;
	if(self.btd_persist && self get_int("return_until") > getRealTime())
		return false;	// coming back from a match: that is what the slots are for

	// Only zones with more than the reserve free, or they would send the player back to us.
	address = lobby_return_address(int(getdvar("net_port")), reserve);
	if(address == "")
		return false;	// nowhere else has room: stay, the engine rejects when really full

	self.btd_persist = false;	// nothing to save on this visit
	self thread redirect(address, "^3This safe zone is almost full. ^7Moving you to another one...");
	return true;
}

onMenuResponse()
{
	self endon("disconnect");

	while(1)
	{
		self waittill("menuresponse", menu, response);
		if(menu == game["menu_btd_upgrade"] && response == "weapons")
			self btd_menus\buy_menu\_shop::open_owned();	// pick from the unlocked weapons
		else if(menu == game["menu_btd_upgrade"] && response == "cosmetics")
			self btd_lobby\_cosmetics::open_menu();	// name colors, titles, trails, skins
		else if(menu == game["menu_btd_upgrade"] && response == "class")
			self btd_lobby\_classes::open_menu();	// pick a class
		else if(menu == game["menu_btd_upgrade"] && response == "training")
			self btd_lobby\_training::open_menu();	// permanent stat upgrades (btd_shop_items)
		else if(menu == game["menu_btd_upgrade"] && response == "pitems")
			self btd_lobby\_prestige_items::open_menu();	// prestige 2-10 items
		else if(menu == game["menu_btd_upgrade"] && response == "craft")
			self btd_lobby\_crafting::open_menu();	// salvage weapons, craft upgrades and rare weapons
		else if(menu == game["menu_btd_upgrade"] && response == "stats")
			self btd_lobby\_stats::open_menu();	// my statistics and the top lists
		else if(menu == game["menu_btd_upgrade"] && response == "challenges")
			self btd_lobby\_challenges::open_menu();	// daily and weekly challenges, login reward
		else if(menu == game["menu_btd_challenges"])
			self btd_lobby\_challenges::on_menu_response(response);
		else if(menu == game["menu_btd_stats"])
			self btd_lobby\_stats::on_menu_response(response);
		else if(menu == game["menu_btd_class"] && response == "back")
		{
			self closeMenu();
			self open_upgrade_menu();
		}
		else if(menu == game["menu_btd_class"])
			self btd_lobby\_classes::on_menu_response(response);
		else if(menu == game["menu_btd_upgrade"] && response == "prestige")
		{
			self btd_lobby\_progress::prestige_request();
			self update_upgrade_dvars();
		}
		else if(menu == game["menu_btd_upgrade"])
			self buy_upgrade(response);
		else if(menu == game["menu_btd_lobbies"])
			self btd_lobby\_lobbies::onLobbyMenuResponse(response);
		else if(menu == game["menu_btd_match_settings"])
			self btd_lobby\_lobbies::onSettingsMenuResponse(response);
		else if(menu == game["menu_btd_party"])
			self btd_lobby\_social::on_menu_response(response);
		else if(menu == game["menu_btd_maps"])
			self btd_lobby\_maps::onMapsMenuResponse(response);
		else if(menu == game["menu_btd_match_wait"])
			self btd_lobby\_lobbies::onWaitMenuResponse(response);
	}
}

//================================================================================================
// Trader (paid with currency; the weapons bought here stay unlocked and are given in matches, see _shop.gsc)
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
		player open_upgrade_menu();
	}
}

open_upgrade_menu()
{
	self update_upgrade_dvars();
	self openMenu(game["menu_btd_upgrade"]);
}

use_cooldown()
{
	self endon("disconnect");
	self.btd_use_cooldown = true;
	wait 1;
	self.btd_use_cooldown = undefined;
}

//================================================================================================
// Gates: open the lobby browser (btd_lobby\_lobbies.gsc)
//================================================================================================

setup_gates()
{
	gates = getEntArray("btd_queue", "targetname");
	for(i = 0; i < gates.size; i++)
	{
		gates[i] thread gate_trigger();
		add_marker(gates[i].origin + (0, 0, 60), "compass_waypoint_target");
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
		trig thread gate_trigger();
		add_marker(trig.origin + (0, 0, 60), "compass_waypoint_target");
	}
}

gate_trigger()
{
	is_use = (self.classname == "trigger_use" || self.classname == "trigger_use_touch");
	if(is_use)
		self setHintString("Press ^3F^7 to open the lobby list"); // plain string, see trader_loop

	while(1)
	{
		self waittill("trigger", player);
		if(!isPlayer(player) || isDefined(player.btd_use_cooldown))
			continue;
		if(!is_use && !player useButtonPressed())
			continue;

		player thread use_cooldown();
		player btd_lobby\_lobbies::open_browser();
	}
}
