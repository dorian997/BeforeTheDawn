//================================================================================================
// File Name  : _ev_toxic.gsc
// File Info  : Random event "Toxic Fog" (registered in _events.gsc). Several round patches of the
//              map fill with poison for a number of seconds. The whole map gets a green fog, every
//              patch is marked with a ring and rising puffs, and a player standing in one gets a
//              green screen tint, a "POISON" warning and loses health slowly (every second).
//              Zombies are drawn to players who stand in the poison (the distance the zombie uses
//              to pick its target counts as btd_toxic_pull percent), so the patches become a
//              dangerous gathering place. The poison hurts players only, and nobody gets kill
//              credit for it.
//
//              FX budget: the server already hit "too many FX sounds 32", so only the one-shot,
//              sound-free rocket smoke puff (level.boss_fx_trail) is used, through fx_pulse with a
//              short life and a small count (about 6 live per patch). No looping fx, no entities
//              other than one HUD overlay per player standing in the poison.
//
// Dvars (btd_settings.cfg), tier values are "Easy Normal Hard Nightmare Insane":
//   btd_toxic_zones    number of patches                                  default "2 2 3 3 4"
//   btd_toxic_time     seconds the poison lasts                           default "35 40 45 50 60"
//   btd_toxic_dmg      health lost per second inside                      default "2 3 4 5 6"
//   btd_toxic_radius   patch radius in units                              default 320
//   btd_toxic_pull     zombie target distance in percent for a player in the poison (lower = more pull)   default 50
//   btd_toxic_fog      green fog "near far r g b"                         default "100 2200 0.05 0.3 0.05"
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.tx_zones = createdvar("btd_toxic_zones", "2 2 3 3 4", "", "", "string");
	level.tx_time = createdvar("btd_toxic_time", "35 40 45 50 60", "", "", "string");
	level.tx_dmg = createdvar("btd_toxic_dmg", "2 3 4 5 6", "", "", "string");
	level.tx_radius = createdvar("btd_toxic_radius", 320, 100, 1000, "int");
	level.tx_pull = createdvar("btd_toxic_pull", 50, 10, 100, "int");
	level.tx_fog = createdvar("btd_toxic_fog", "100 2200 0.05 0.3 0.05", "", "", "string");
	level.toxic_on = false;
}

run(wave)
{
	players = btd_zombies\_events::playing_players();
	n = int(btd_zombies\_events::tier_value(level.tx_zones));
	secs = int(btd_zombies\_events::tier_value(level.tx_time));
	dmg = int(btd_zombies\_events::tier_value(level.tx_dmg));

	level.toxic_zones = [];
	for(i = 0; i < n; i++)
	{
		pos = undefined;
		if(players.size)
		{
			// patches start near the players so the poison matters, but not right on top of them
			p = players[i % players.size];
			a = randomInt(360);
			d = 250 + randomInt(300);
			o = p.origin + (cos(a) * d, sin(a) * d, 100);
			trace = bulletTrace(o, o + (0, 0, -400), false, undefined);
			pos = trace["position"];
		}
		else
			pos = btd_zombies\_events::random_ground_point();
		if(!isDefined(pos))
			continue;
		z = spawnstruct();
		z.origin = pos;
		level.toxic_zones[level.toxic_zones.size] = z;
	}
	if(!level.toxic_zones.size)
		return;

	iPrintlnBold("^2TOXIC FOG! ^7Poison patches are spreading. Stay out of the green, the zombies gather in it!");
	level.toxic_on = true;
	btd_zombies\_events::set_fog(level.tx_fog, 3);

	level thread toxic_stop(secs);
	level thread marks();
	level thread poison(dmg);
	level waittill("toxic_stop");

	level.toxic_on = false;
	level.toxic_zones = [];
	btd_zombies\_events::restore_fog(3);
	wait 1.2;
	iPrintlnBold("^2The poison has cleared.");
}

toxic_stop(secs)
{
	level endon("toxic_stop");
	level thread toxic_wave_end();
	wait secs;
	level notify("toxic_stop");
}

toxic_wave_end()
{
	level endon("toxic_stop");
	level waittill("wave_end");
	level notify("toxic_stop");
}

// the patch a player stands in, or undefined
zone_of(player)
{
	for(i = 0; i < level.toxic_zones.size; i++)
	{
		o = level.toxic_zones[i].origin;
		d = distance((player.origin[0], player.origin[1], 0), (o[0], o[1], 0));
		if(d < level.tx_radius && abs(player.origin[2] - o[2]) < 200)
			return level.toxic_zones[i];
	}
	return undefined;
}

// used by PeZBOT target picking: players in the poison look nearer to the zombies
target_mult(player)
{
	if(isDefined(zone_of(player)))
		return level.tx_pull / 100.0;
	return 1;
}

// ring and puffs on every patch, small fixed number of one-shot fx
marks()
{
	level endon("toxic_stop");
	while(1)
	{
		for(i = 0; i < level.toxic_zones.size; i++)
		{
			o = level.toxic_zones[i].origin;
			base = randomInt(360);
			for(k = 0; k < 6; k++)
			{
				a = base + k * 60;
				btd_lobby\_common::fx_pulse(level.boss_fx_trail, o + (cos(a) * level.tx_radius * 0.9, sin(a) * level.tx_radius * 0.9, 10), (0, 0, 1), 1.5);
			}
			a = randomInt(360);
			r = randomInt(int(level.tx_radius * 0.6));
			btd_lobby\_common::fx_pulse(level.boss_fx_trail, o + (cos(a) * r, sin(a) * r, 10), (0, 0, 1), 1.5);
		}
		wait 1.5;
	}
}

// damage and the green screen of every player in the poison
poison(dmg)
{
	level endon("toxic_stop");
	while(1)
	{
		players = btd_zombies\_events::playing_players();
		for(i = 0; i < players.size; i++)
		{
			p = players[i];
			if(isDefined(zone_of(p)))
			{
				p show_poison();
				p thread [[level.callbackPlayerDamage]](p, p, dmg, 0, "MOD_TRIGGER_HURT", "", p.origin, (0, 0, 1), "none", 0);
			}
			else
				p hide_poison();
		}
		wait 1;
	}
}

show_poison()
{
	if(!isDefined(self.tx_hud))
	{
		h = newClientHudElem(self);
		h.x = 0;
		h.y = 0;
		h.horzAlign = "fullscreen";
		h.vertAlign = "fullscreen";
		h.sort = -10;
		h.color = (0.2, 0.9, 0.1);
		h.alpha = 0;
		h setShader("white", 640, 480);
		h fadeOverTime(0.4);
		h.alpha = 0.3;
		self.tx_hud = h;

		t = newClientHudElem(self);
		t.horzAlign = "center";
		t.vertAlign = "middle";
		t.alignX = "center";
		t.alignY = "middle";
		t.y = -90;
		t.fontScale = 2;
		t.color = (0.3, 1, 0.2);
		t setText("POISON! GET OUT OF THE GREEN");
		self.tx_text = t;
		self thread cleanup_on_death();
	}
}

hide_poison()
{
	if(!isDefined(self.tx_hud))
		return;
	self.tx_hud destroy();
	self.tx_text destroy();
	self.tx_hud = undefined;
	self.tx_text = undefined;
}

// the overlay must not outlive the event or the player
cleanup_on_death()
{
	self endon("disconnect");
	level waittill_either_stop(self);
	self hide_poison();
}

waittill_either_stop(player)
{
	player endon("death");
	level waittill("toxic_stop");
}
