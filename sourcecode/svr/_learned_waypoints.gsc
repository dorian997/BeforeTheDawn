//================================================================================================
// File Name  : _learned_waypoints.gsc
// File Info  : Waypoints that learn the map from the players (for custom maps).
//
//   PeZBOT zombies find their way with a waypoint graph (waypoints/PeZBOT_WP_*.csv), but that only
//   exists for the stock maps. On any other map this script builds the graph while people play:
//   where players walk, waypoints are added about every 96 units, and two waypoints a player walked
//   between are linked (both ways when it is level or a step, one way when the player dropped down).
//   The graph is the same level.waypoints PeZBOT already uses (A* search), so zombies follow
//   corridors and stairs instead of walking into walls.
//
//   It is saved to <btd_data_dir>/waypoints/<mapname>.txt every minute and loaded at the next map
//   start, so a map gets better every time it is played (on every game server, they share btd_data).
//
//   Dvars:
//     btd_learn_waypoints   1 = learn on maps without PeZBOT waypoints (default), 0 = off
//     btd_learned_wp_max    most waypoints per map (default 600; PeZBOT checks all of them often)
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.btd_wp_learn = createdvar("btd_learn_waypoints", 1, 0, 1, "int");
	level.btd_wp_max = createdvar("btd_learned_wp_max", 600, 100, 1500, "int");
	level.btd_wp_spacing = 96;		// a new waypoint when no other one is this close
	level.btd_wp_link_max = 220;	// longer jumps between samples are teleports / respawns
	level.btd_wp_step = 44;			// zombies step up this much (ClampToGround traces 50 up)
	level.btd_wp_cell = 256;
	level.btd_wp_grid = [];
	level.btd_wp_dirty = false;
	level.btd_wp_learning = false;

	// Maps with real PeZBOT waypoints keep them.
	if(isDefined(level.waypointCount) && level.waypointCount > 0)
		return;
	if(!level.btd_wp_learn)
		return;

	dir = getdvar("btd_data_dir");
	if(dir == "")
		dir = "btd_data";
	level.btd_wp_file = dir + "/waypoints/" + tolower(getdvar("mapname")) + ".txt";

	level.waypoints = [];
	level.waypointCount = 0;
	load();
	level.btd_wp_learning = true;
	logPrint("BTD waypoints: learning " + getdvar("mapname") + ", " + level.waypointCount + " waypoints loaded\n");

	thread record_loop();
	thread save_loop();
}

//================================================================================================
// Graph
//================================================================================================

cell_key(pos)
{
	return int(pos[0] / level.btd_wp_cell) + "," + int(pos[1] / level.btd_wp_cell);
}

add_to_grid(index)
{
	key = cell_key(level.waypoints[index].origin);
	if(!isDefined(level.btd_wp_grid[key]))
		level.btd_wp_grid[key] = [];
	level.btd_wp_grid[key][level.btd_wp_grid[key].size] = index;
}

// Nearest waypoint within maxdist (and a similar height, so floors stay apart), or -1.
nearest(pos, maxdist)
{
	best = -1;
	bestdist = maxdist * maxdist;
	cx = int(pos[0] / level.btd_wp_cell);
	cy = int(pos[1] / level.btd_wp_cell);
	for(x = cx - 1; x <= cx + 1; x++)
	{
		for(y = cy - 1; y <= cy + 1; y++)
		{
			list = level.btd_wp_grid[x + "," + y];
			if(!isDefined(list))
				continue;
			for(i = 0; i < list.size; i++)
			{
				o = level.waypoints[list[i]].origin;
				if(abs_f(o[2] - pos[2]) > 60)
					continue;
				d = distanceSquared(o, pos);
				if(d < bestdist)
				{
					bestdist = d;
					best = list[i];
				}
			}
		}
	}
	return best;
}

add_waypoint(pos)
{
	i = level.waypointCount;
	level.waypoints[i] = spawnstruct();
	level.waypoints[i].origin = pos;
	level.waypoints[i].type = "stand";
	level.waypoints[i].children = [];
	level.waypoints[i].childCount = 0;
	level.waypointCount++;
	add_to_grid(i);
	level.btd_wp_dirty = true;
	return i;
}

has_child(from, to)
{
	wp = level.waypoints[from];
	for(i = 0; i < wp.childCount; i++)
	{
		if(wp.children[i] == to)
			return true;
	}
	return false;
}

add_child(from, to)
{
	if(from == to || has_child(from, to))
		return;
	wp = level.waypoints[from];
	wp.children[wp.childCount] = to;
	wp.childCount++;
	level.btd_wp_dirty = true;
}

// A player walked from a to b: zombies can go b->a too unless b is much lower (a drop).
link(a, b)
{
	pa = level.waypoints[a].origin;
	pb = level.waypoints[b].origin;
	if(distance(pa, pb) > level.btd_wp_link_max)
		return;
	// Nothing solid in between (a player could have jumped a gap or a fence zombies can't).
	if(!bulletTracePassed(pa + (0,0,40), pb + (0,0,40), false, undefined))
		return;

	dz = pb[2] - pa[2];
	if(dz <= level.btd_wp_step)
		add_child(a, b);		// level, a step up, or a drop down
	if(0 - dz <= level.btd_wp_step)	// GSC has no unary minus on variables
		add_child(b, a);		// the way back, unless that is a climb
}

abs_f(v)
{
	if(v < 0)
		return 0 - v;
	return v;
}

//================================================================================================
// Learning from players
//================================================================================================

record_loop()
{
	level endon("game_ended");
	while(1)
	{
		wait 0.25;
		players = getentarray("player", "classname");
		for(i = 0; i < players.size; i++)
		{
			p = players[i];
			if(!isDefined(p) || p.sessionstate != "playing" || (isDefined(p.bIsBot) && p.bIsBot))
			{
				if(isDefined(p))
					p.btd_last_wp = undefined;
				continue;
			}
			if(!p isOnGround())
				continue;		// mid-jump positions make bad waypoints
			p record(p.origin);
		}
	}
}

record(pos)
{
	cur = nearest(pos, level.btd_wp_spacing / 2);
	if(cur < 0)
	{
		near = nearest(pos, level.btd_wp_spacing);
		if(near >= 0)
			cur = near;		// close enough, don't crowd the map
		else if(level.waypointCount < level.btd_wp_max)
			cur = add_waypoint(pos);
	}
	if(cur < 0)
		return;

	if(isDefined(self.btd_last_wp) && self.btd_last_wp != cur && self.btd_last_wp < level.waypointCount)
		link(self.btd_last_wp, cur);
	self.btd_last_wp = cur;
}

//================================================================================================
// Saving and loading:  w<i>=x,y,z;child,child,...
//================================================================================================

save_loop()
{
	while(1)
	{
		wait 60;
		if(level.btd_wp_dirty)
			save();
	}
}

save()
{
	f = FS_FOpen(level.btd_wp_file, "write");
	if(!isDefined(f) || f <= 0)
	{
		logPrint("BTD waypoints: can't write " + level.btd_wp_file + "\n");
		return;
	}
	FS_WriteLine(f, "count=" + level.waypointCount);
	for(i = 0; i < level.waypointCount; i++)
	{
		wp = level.waypoints[i];
		o = wp.origin;
		line = "w" + i + "=" + int(o[0]) + "," + int(o[1]) + "," + int(o[2]) + ";";
		for(c = 0; c < wp.childCount; c++)
		{
			if(c > 0)
				line += ",";
			line += wp.children[c];
		}
		FS_WriteLine(f, line);
	}
	FS_FClose(f);
	level.btd_wp_dirty = false;
}

load()
{
	if(!FS_TestFile(level.btd_wp_file))
		return;
	f = FS_FOpen(level.btd_wp_file, "read");
	if(!isDefined(f) || f <= 0)
		return;

	links = [];
	while(1)
	{
		line = FS_ReadLine(f);
		if(!isDefined(line))
			break;
		if(line.size < 4 || line[0] != "w")
			continue;
		parts = strTok(line, "=");
		if(parts.size < 2)
			continue;
		halves = strTok(parts[1] + " ", ";");		// the space keeps an empty child list
		xyz = strTok(halves[0], ",");
		if(xyz.size != 3 || level.waypointCount >= level.btd_wp_max)
			continue;
		i = add_waypoint((int(xyz[0]), int(xyz[1]), int(xyz[2])));
		links[i] = "";
		if(halves.size > 1)
			links[i] = halves[1];
	}
	FS_FClose(f);

	// Children after all waypoints exist; indexes past the end are dropped.
	for(i = 0; i < level.waypointCount; i++)
	{
		if(!isDefined(links[i]))
			continue;
		kids = strTok(links[i], ", ");
		for(k = 0; k < kids.size; k++)
		{
			c = int(kids[k]);
			if(c >= 0 && c < level.waypointCount)
				add_child(i, c);
		}
	}
	level.btd_wp_dirty = false;
}
