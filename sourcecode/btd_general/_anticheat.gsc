//================================================================================================
// File Name  : _anticheat.gsc
// File Info  : Server side cheat detection. It only WATCHES: every suspicious event adds points to
//              the player and is written to btd_data/anticheat.log. The supervisor console shows
//              the list ("Sumnjivi" tab) and a moderator decides. Optional auto kick: btd_ac_autokick.
//              Nothing here runs on the player's computer, so it looks at what a cheat DOES:
//                snap     view jumps a big angle right before a hit (aimbot snap)
//                head     headshot share of the last N bullet hits is far too high
//                wall     bullet hit on a zombie that has no line of sight (wallbang or wallhack)
//                rate     too many bullet kills in one second
//                cur, xp  currency / XP gained too fast (broken trade or shop logic, memory edits)
//                flood    too many menu responses per second
//              Log line:  time|guid|server|kind|points|total|name|detail
//              Settings: docs/anticheat.md and btd_settings.cfg (btd_ac_*).
//================================================================================================

#include btd_general\_dvardef;

main()
{
	level.btd_ac = createdvar("btd_ac", 1, 0, 1, "int");
	level.btd_ac_snap_deg = createdvar("btd_ac_snap_deg", 70, 20, 180, "int");
	level.btd_ac_head_pct = createdvar("btd_ac_head_pct", 80, 30, 100, "int");
	level.btd_ac_head_hits = createdvar("btd_ac_head_hits", 40, 10, 500, "int");
	level.btd_ac_kills_per_sec = createdvar("btd_ac_kills_per_sec", 8, 2, 100, "int");
	level.btd_ac_max_currency = createdvar("btd_ac_max_currency", 50000, 1000, 0, "int");	// in 10 s
	level.btd_ac_max_xp = createdvar("btd_ac_max_xp", 20000, 1000, 0, "int");	// in 10 s
	level.btd_ac_menu_per_sec = createdvar("btd_ac_menu_per_sec", 30, 5, 1000, "int");
	level.btd_ac_autokick = createdvar("btd_ac_autokick", 0, 0, 0, "int");	// 0 = never, else kick at this many points
	level.btd_ac_dir = createdvar("btd_data_dir", "btd_data", 0, 0, "string");
}

enabled()
{
	return (isDefined(level.btd_ac) && level.btd_ac == 1 && getdvarint("btd_ac") == 1);
}

// Test clients and real bots are never judged.
skip()
{
	if(isDefined(self.pers) && isDefined(self.pers["isBot"]) && self.pers["isBot"])
		return true;
	if(self btd_lobby\_loadtest::is_bot())
		return true;
	return false;
}

onPlayerConnect()
{
	if(!enabled() || self skip())
		return;

	self.btd_ac_total = 0;
	self.btd_ac_last = [];
	self.btd_ac_hits = 0;
	self.btd_ac_heads = 0;
	self.btd_ac_kwin = 0;
	self.btd_ac_kstart = 0;
	self.btd_ac_gain = [];
	self.btd_ac_gstart = [];
	self.btd_ac_snap = 0;

	self thread track_view();
	self thread watch_menu();
}

//================================================================================================
// view tracking: how far the view turned in the last 3 samples (150 ms)
//================================================================================================
track_view()
{
	self endon("disconnect");

	d1 = 0;
	d2 = 0;
	d3 = 0;
	prev = undefined;
	while(1)
	{
		wait 0.05;
		if(!isAlive(self))
		{
			prev = undefined;
			self.btd_ac_snap = 0;
			continue;
		}

		ang = self getPlayerAngles();
		if(!isDefined(prev))
		{
			prev = ang;
			continue;
		}

		dy = angle_diff(ang[1], prev[1]);
		dp = angle_diff(ang[0], prev[0]);
		prev = ang;

		d3 = d2;
		d2 = d1;
		d1 = dy + dp;
		self.btd_ac_snap = d1 + d2 + d3;
	}
}

angle_diff(a, b)
{
	d = a - b;
	while(d > 180)
		d -= 360;
	while(d < -180)
		d += 360;
	if(d < 0)
		d = 0 - d;
	return d;
}

//================================================================================================
// hooks
//================================================================================================

// k3\_zombie.gsc: a player hit a zombie. mod is the damage type before it is changed to MOD_HEAD_SHOT.
on_hit(zom, mod, partName)
{
	if(!enabled() || !isDefined(self.btd_ac_total) || !isPlayer(self))
		return;
	if(!maps\mp\gametypes\_class::isPrimaryDamage(mod))
		return;

	head = (isDefined(partName) && partName == "tag_head");

	// 1. snap: the view turned a lot just before this hit
	if(self.btd_ac_snap >= level.btd_ac_snap_deg)
	{
		if(head)
			self flag("snap", 2, "turn " + int(self.btd_ac_snap) + " deg then head hit", 2000);
		else
			self flag("snap", 1, "turn " + int(self.btd_ac_snap) + " deg then hit", 2000);
	}

	// 2. headshot share
	self.btd_ac_hits++;
	if(head)
		self.btd_ac_heads++;
	if(self.btd_ac_hits >= level.btd_ac_head_hits)
	{
		pct = int(self.btd_ac_heads * 100 / self.btd_ac_hits);
		if(pct >= level.btd_ac_head_pct)
			self flag("head", 3, pct + "% head hits in " + self.btd_ac_hits, 0);
		self.btd_ac_hits = 0;
		self.btd_ac_heads = 0;
	}

	// 3. no line of sight to the zombie (a thin wall can be shot through, so only 1 point)
	if(isDefined(zom) && isAlive(self))
	{
		eye = 60;
		stance = self getStance();
		if(stance == "crouch")
			eye = 40;
		else if(stance == "prone")
			eye = 11;
		if(!bulletTracePassed(self.origin + (0, 0, eye), zom.origin + (0, 0, 40), false, self))
			self flag("wall", 1, "hit without line of sight", 5000);
	}
}

// k3\_zombie.gsc: a player killed a zombie.
on_kill(mod)
{
	if(!enabled() || !isDefined(self.btd_ac_total) || !isPlayer(self))
		return;
	if(mod != "MOD_HEAD_SHOT" && !maps\mp\gametypes\_class::isPrimaryDamage(mod))
		return;

	now = getTime();
	if(now - self.btd_ac_kstart > 1000)
	{
		self.btd_ac_kstart = now;
		self.btd_ac_kwin = 0;
	}
	self.btd_ac_kwin++;
	if(self.btd_ac_kwin > level.btd_ac_kills_per_sec)
		self flag("rate", 3, self.btd_ac_kwin + " bullet kills in 1 s", 5000);
}

// btd_lobby\_progress.gsc: kind is "cur" or "xp". Window of 10 s.
on_gain(kind, amount)
{
	if(!enabled() || !isDefined(self.btd_ac_total) || amount <= 0)
		return;

	limit = level.btd_ac_max_currency;
	if(kind == "xp")
		limit = level.btd_ac_max_xp;

	now = getTime();
	if(!isDefined(self.btd_ac_gstart[kind]) || now - self.btd_ac_gstart[kind] > 10000)
	{
		self.btd_ac_gstart[kind] = now;
		self.btd_ac_gain[kind] = 0;
	}
	self.btd_ac_gain[kind] += amount;
	if(self.btd_ac_gain[kind] > limit)
	{
		self flag(kind, 5, "+" + self.btd_ac_gain[kind] + " in 10 s (limit " + limit + ")", 10000);
		self.btd_ac_gstart[kind] = now;
		self.btd_ac_gain[kind] = 0;
	}
}

// Counts menu responses next to the real menu loops (a notify reaches every thread waiting for it).
watch_menu()
{
	self endon("disconnect");

	start = getTime();
	count = 0;
	while(1)
	{
		self waittill("menuresponse", menu, response);
		now = getTime();
		if(now - start > 1000)
		{
			start = now;
			count = 0;
		}
		count++;
		if(count > level.btd_ac_menu_per_sec)
		{
			self flag("flood", 2, count + " menu responses in 1 s", 10000);
			count = 0;
		}
	}
}

//================================================================================================
// points and log
//================================================================================================

// min_gap: ms between two events of the same kind for this player (0 = none).
flag(kind, points, detail, min_gap)
{
	now = getTime();
	if(min_gap > 0 && isDefined(self.btd_ac_last[kind]) && now - self.btd_ac_last[kind] < min_gap)
		return;
	self.btd_ac_last[kind] = now;
	self.btd_ac_total += points;

	guid = self getGuid();
	server = "";
	if(isDefined(level.btd_server_id))
		server = level.btd_server_id;

	line = getRealTime() + "|" + guid + "|" + clean(server) + "|" + kind + "|" + points + "|" + self.btd_ac_total + "|" + clean(self.name) + "|" + clean(detail);
	logPrint("BTD anticheat: " + line + "\n");

	f = FS_FOpen(level.btd_ac_dir + "/anticheat.log", "append");
	if(isDefined(f) && f > 0)
	{
		FS_WriteLine(f, line);
		FS_FClose(f);
	}

	if(level.btd_ac_autokick > 0 && self.btd_ac_total >= level.btd_ac_autokick && !isDefined(self.btd_ac_kicked))
	{
		self.btd_ac_kicked = true;
		iPrintLn(clean(self.name) + " ^1was removed by the anti cheat.");
		kick(self getEntityNumber());
	}
}

// Keeps '|' out of the fields so the supervisor can split the line.
clean(text)
{
	out = "";
	for(i = 0; i < text.size; i++)
	{
		c = text[i];
		if(c == "|")
			c = "/";
		out += c;
	}
	return out;
}
