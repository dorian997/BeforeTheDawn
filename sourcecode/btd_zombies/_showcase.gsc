//================================================================================================
// File Name  : _showcase.gsc
// File Info  : Model viewer for testing: puts the normal zombie and every boss in a row in front
//              of a player. They stand still, play their walk animation, can't be hurt and have
//              no AI. Look at one to see its name at the bottom of the screen.
//
// Use (server console or rcon, works on the safe zone and on game servers):
//   rcon set btd_showcase 1    show the row in front of the first player (again = move it)
//   rcon set btd_showcase 0    remove it
//
// Class viewer: puts a class's player model on the first player, in third person, and prints the
// class card (unlock level, abilities with levels, class weapons) in the chat.
//   rcon set btd_showcase_class medic   one class (soldier medic scout assassin sniper engineer
//                                       demolisher tank gunner shock)
//   rcon set btd_showcase_class all     every class in turn, 6 seconds each
//   rcon set btd_showcase_class 0       back to the player's own class model, first person
//================================================================================================

main()
{
	level.showcase = [];
	thread class_viewer();
	setDvar("btd_showcase", "0");
	last = "0";

	while(1)
	{
		wait 0.5;
		value = getDvar("btd_showcase");
		if(value == last)
			continue;
		last = value;

		remove_showcase();
		if(value != "0" && value != "")
		{
			player = first_player();
			if(isDefined(player))
				player thread spawn_showcase();
			else
				iPrintLn("btd_showcase: no player in game");
		}
	}
}

first_player()
{
	players = getentarray("player","classname");
	for(i=0;i<players.size;i++)
	{
		if(players[i].sessionstate == "playing")
			return players[i];
	}
	return undefined;
}

spawn_showcase()
{
	entries = [];
	entries[0] = entry("Zombie", "zombie", undefined);
	if(isDefined(level.boss_defs))
	{
		for(i=0;i<level.boss_defs.size;i++)
			entries[entries.size] = entry("BOSS " + (i + 1) + ": " + level.boss_defs[i].name, level.boss_defs[i].model, level.boss_defs[i]);
	}

	angles = self getPlayerAngles();
	yaw = angles[1];
	forward = anglesToForward((0, yaw, 0));
	right = anglesToRight((0, yaw, 0));
	// room per model, big bosses need more
	widths = [];
	total = 0;
	maxwidth = 90;
	for(i=0;i<entries.size;i++)
	{
		widths[i] = 90;
		if(isDefined(entries[i].def) && isDefined(entries[i].def.width))
			widths[i] = entries[i].def.width;
		if(widths[i] > maxwidth)
			maxwidth = widths[i];
		total += widths[i];
	}
	center = self.origin + forward * (220 + (maxwidth - 90));
	facing = (0, yaw + 180, 0);
	used = 0;

	names = "";
	for(i=0;i<entries.size;i++)
	{
		offset = used + widths[i] / 2.0 - total / 2.0;
		used += widths[i];
		pos = center + right * offset;
		trace = bulletTrace(pos + (0,0,100), pos + (0,0,-300), false, undefined);
		if(trace["fraction"] < 1)
			pos = trace["position"];

		model = spawn("script_model", pos);
		model setModel(entries[i].model);
		model.angles = facing;
		model.showcasename = entries[i].name;
		if(isDefined(entries[i].def))
		{
			// same parts as the real boss, so a custom model walks here too
			for(w=0;w<entries[i].def.walkparts.size;w++)
				model thread btd_zombies\_boss::start_walkpart(entries[i].def.walkparts[w]);
		}
		else
		{
			model thread k3\_zombie::moveparts("tag_l_arm_", 12);
			model thread k3\_zombie::moveparts("tag_r_arm_", 12);
			model thread k3\_zombie::moveparts("tag_l_leg_", 11);
			model thread k3\_zombie::moveparts("tag_r_leg_", 11);
		}
		level.showcase[level.showcase.size] = model;

		if(i > 0)
			names = names + ", ";
		names = names + entries[i].name;
	}

	iPrintLnBold("Showcase: " + entries.size + " models");
	iPrintLn("Left to right: " + names);

	players = getentarray("player","classname");
	for(i=0;i<players.size;i++)
		players[i] thread look_label();
}

entry(name, model, def)
{
	e = spawnStruct();
	e.name = name;
	e.model = model;
	e.def = def;
	return e;
}

remove_showcase()
{
	level notify("showcase_removed");
	for(i=0;i<level.showcase.size;i++)
	{
		if(!isDefined(level.showcase[i]))
			continue;
		level.showcase[i] notify("death");
		level.showcase[i] delete();
	}
	level.showcase = [];
}

// shows the name of the model the player is looking at
look_label()
{
	self endon("disconnect");
	level endon("showcase_removed");

	label = newClientHudElem(self);
	label.alignX = "center";
	label.alignY = "middle";
	label.horzAlign = "fullscreen";
	label.vertAlign = "fullscreen";
	label.x = 320;
	label.y = 330;
	label.fontscale = 1.8;
	label.alpha = 1;
	label.sort = 10;
	label.hideWhenInMenu = true;
	self thread destroy_label(label);

	shown = "";
	while(1)
	{
		best = undefined;
		bestdot = 0.97;
		eye = self getEye();
		forward = anglesToForward(self getPlayerAngles());
		for(i=0;i<level.showcase.size;i++)
		{
			if(!isDefined(level.showcase[i]))
				continue;
			dir = VectorNormalize((level.showcase[i].origin + (0,0,40)) - eye);
			dot = vectorDot(forward, dir);
			if(dot > bestdot)
			{
				bestdot = dot;
				best = level.showcase[i];
			}
		}

		text = "";
		if(isDefined(best))
			text = best.showcasename;
		if(text != shown)
		{
			label setText(text);
			shown = text;
		}
		wait 0.1;
	}
}

destroy_label(label)
{
	self waittill_any_showcase();
	label destroy();
}

waittill_any_showcase()
{
	self endon("disconnect");
	level waittill("showcase_removed");
}

//================================================================================================
// Class viewer
//================================================================================================

class_viewer()
{
	setDvar("btd_showcase_class", "0");
	last = "0";

	while(1)
	{
		wait 0.5;
		value = getDvar("btd_showcase_class");
		if(value == last)
			continue;
		last = value;

		level notify("class_viewer_stop");
		player = first_player();
		if(!isDefined(player))
		{
			if(value != "0" && value != "")
				iPrintLn("btd_showcase_class: no player in game");
			continue;
		}

		if(value == "0" || value == "")
			player class_preview_end();
		else if(value == "all")
			player thread class_preview_all();
		else if(isDefined(btd_lobby\_classes::find_class(value)))
			player class_preview(value);
		else
			iPrintLn("btd_showcase_class: unknown class " + value);
	}
}

class_preview_all()
{
	self endon("disconnect");
	level endon("class_viewer_stop");

	while(1)
	{
		for(i = 0; i < level.btd_classes.size; i++)
		{
			self class_preview(level.btd_classes[i].id);
			wait 6;
		}
	}
}

class_preview(id)
{
	c = btd_lobby\_classes::find_class(id);
	self.btd_preview_class = id;
	self setClientDvar("cg_thirdperson", 1);
	self detachAll();
	self btd_lobby\_classes::apply_model();

	iPrintLnBold(c.name + ": " + c.desc);
	iPrintLn("^3" + c.name + " ^7(" + c.model_team + " " + c.model_type + " body)");
	lines = btd_lobby\_abilities::describe(id, 0);
	for(i = 0; i < lines.size; i++)
		iPrintLn(lines[i]);
}

class_preview_end()
{
	self.btd_preview_class = undefined;
	self setClientDvar("cg_thirdperson", 0);
	self btd_lobby\_classes::refresh_model();
}
