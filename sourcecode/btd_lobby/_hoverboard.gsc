//================================================================================================
// File Name  : _hoverboard.gsc
// File Info  : Hoverboard: a prestige item. Bought once at the upgrade bench (prestige rank 1 or
//              higher, 20 000 currency, saved in the player file as upg_hoverboard). In a match the
//              owner turns it on from the Abilities menu (V menu) or with key 8, and then flies
//              for btd_hoverboard_time seconds and can shoot the whole time.
//
// How it works (vanilla script, no noclip): the player is linked to an invisible script_origin
// and that origin is moved every server frame. A linked player can still look around and fire,
// which spectator / ufo mode can not do. Controls:
//     hold USE (default F)   fly forward where you look (look up = climb, look down = dive)
//     release                hover in place
// Why USE and not WASD: GSC in CoD4 cannot read the movement keys. If a CoD4X build offers a
// button query for them, only fly_loop() has to change.
//
// Collisions: the flight path is checked with playerPhysicsTrace, so the board stops at walls and
// ceilings. Walls are NOT ignored on purpose: with a real noclip the player can end up inside
// geometry when it runs out. A frame that would place the player in a wall is simply not taken.
//
// Landing: when the time is up (or the player presses key 8 / the menu button again) the board
// glides down to the floor below, unlinks the player on the ground, so
// the landing does no damage (the player never falls). Death and disconnect just clean up.
//
// Dvars (all optional):
//   btd_hoverboard           1 = item on, 0 = off (not sold, not usable)
//   btd_hoverboard_price     currency price at the bench (20000)
//   btd_hoverboard_prestige  prestige rank needed to buy and use it (1)
//   btd_hoverboard_time      seconds of flight per use (20)
//   btd_hoverboard_cooldown  seconds until it can be used again (60)
//   btd_hoverboard_speed     flight speed, units per second (350)
//   btd_hoverboard_model     xmodel shown under the player, "" = nothing (placeholder). Put the
//                            Meshy model name here once it is in mod.ff (see MODEL below).
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

// Called from btd_lobby\_abilities::setup (every server, before the first wait).
setup()
{
	level.btd_hoverboard = createdvar("btd_hoverboard", 1, 0, 1, "int");
	level.btd_hoverboard_price = createdvar("btd_hoverboard_price", 20000, 0, 100000000, "int");
	level.btd_hoverboard_prestige = createdvar("btd_hoverboard_prestige", 1, 0, 100, "int");
	level.btd_hoverboard_time = createdvar("btd_hoverboard_time", 20, 1, 300, "int");
	level.btd_hoverboard_cooldown = createdvar("btd_hoverboard_cooldown", 60, 0, 3600, "int");
	level.btd_hoverboard_speed = createdvar("btd_hoverboard_speed", 350, 50, 1500, "int");

	// MODEL: xmodel under the player's feet. The Meshy hoverboard (custom_weapons, in mod.ff) is the
	// default; with btd_custom_weapons 0 (old mod.ff) there is no model. "" = invisible.
	model = "btd_hoverboard";
	if(getDvar("btd_custom_weapons") == "0")
		model = "";
	level.btd_hoverboard_model = createdvar("btd_hoverboard_model", model, 0, 0, "string");
	if(level.btd_hoverboard_model != "" && !btd_lobby\_common::is_lobby())
		precacheModel(level.btd_hoverboard_model);
}

// True when the player has bought it and still meets the prestige rank.
owned()
{
	if(!level.btd_hoverboard || !isDefined(self.btd_data))
		return false;
	if(self get_int("upg_hoverboard") < 1)
		return false;
	return (self btd_lobby\_progress::get_prestige() >= level.btd_hoverboard_prestige);
}

// Seconds of cooldown left.
cooldown_left()
{
	if(!isDefined(self.btd_hover_ready))
		return 0;
	left = self.btd_hover_ready - getTime();
	if(left <= 0)
		return 0;
	return int((left + 999) / 1000);
}

// Text of the Abilities menu button ("" hides it).
menu_text()
{
	if(!level.btd_hoverboard || !self owned())
		return "";
	if(isDefined(self.btd_hover_active))
		return "^5Hoverboard  ^3flying (click to land)";
	left = self cooldown_left();
	if(left > 0)
		return "^3Hoverboard  " + left + " s";
	return "Hoverboard [8]  ^2READY";
}

// Key 8 and the menu button: start, or land early when already flying.
toggle()
{
	if(!isAlive(self) || self.sessionstate != "playing")
		return;
	if(isDefined(self.btd_hover_active))
	{
		self notify("btd_hover_stop");
		return;
	}
	if(!level.btd_hoverboard)
		return;
	if(!self owned())
	{
		self iPrintLn("^3Hoverboard: ^7prestige " + level.btd_hoverboard_prestige + " item, buy it at the upgrade bench");
		return;
	}
	if(btd_lobby\_common::is_lobby())
	{
		self iPrintLn("^3Hoverboard ^7works in matches");
		return;
	}
	left = self cooldown_left();
	if(left > 0)
	{
		self iPrintLn("^3Hoverboard ^7is ready in " + left + " s");
		return;
	}
	self thread fly();
}

fly()
{
	self endon("disconnect");

	self.btd_hover_active = true;
	mover = spawn("script_origin", self.origin);
	mover.angles = self.angles;
	self linkTo(mover);

	board = undefined;
	if(level.btd_hoverboard_model != "")
	{
		// Linked to the player (not the mover) so the board turns with the player's yaw. The model
		// origin is the middle of the top face, so it sits exactly under the feet.
		board = spawn("script_model", self.origin);
		board setModel(level.btd_hoverboard_model);
		board linkTo(self, "", (0, 0, 0), (0, 0, 0));
	}

	self thread hud(level.btd_hoverboard_time);
	self iPrintLnBold("^5Hoverboard: ^7hold USE to fly where you look, you can shoot");

	self thread cleanup_on_disconnect(mover, board);

	self fly_loop(mover);	// returns on timeout, early stop or death
	if(isAlive(self))
		self land(mover);
	self cleanup(mover, board);
}

// Flight: every frame move the mover by speed * dt, stopped by walls.
fly_loop(mover)
{
	self endon("btd_hover_stop");

	speed = level.btd_hoverboard_speed;
	end = getTime() + level.btd_hoverboard_time * 1000;
	dt = 0.05;
	while(getTime() < end && isAlive(self))
	{
		wait dt;
		if(self useButtonPressed())
		{
			fwd = anglesToForward(self getPlayerAngles());
			from = mover.origin;
			to = from + fwd * (speed * dt);
			// playerPhysicsTrace uses the player's collision box: no stepping into walls.
			hit = playerPhysicsTrace(from, to);
			if(hit != from)
				mover moveTo(hit, dt, 0, 0);
		}
	}
}

// Landing: glide down to the floor and unlink there, so there is no fall and no fall damage.
land(mover)
{
	if(!isAlive(self))
		return;
	floor = playerPhysicsTrace(mover.origin, mover.origin - (0, 0, 20000));
	drop = mover.origin[2] - floor[2];
	if(drop > 4)
	{
		t = drop / 400;	// 400 units/s descent
		if(t < 0.3)
			t = 0.3;
		mover moveTo(floor, t, 0, t * 0.4);
		wait t + 0.05;
	}
	self unlink();
}

// A player who leaves while flying must not leave the mover behind.
cleanup_on_disconnect(mover, board)
{
	self endon("btd_hover_done");
	self waittill("disconnect");
	if(isDefined(board))
		board delete();
	if(isDefined(mover))
		mover delete();
}

cleanup(mover, board)
{
	self notify("btd_hover_done");
	if(isDefined(board))
		board delete();
	if(isDefined(mover))
		mover delete();
	self.btd_hover_active = undefined;
	self.btd_hover_ready = getTime() + level.btd_hoverboard_cooldown * 1000;
}

// Seconds left on the screen under the ability lines.
hud(seconds)
{
	self endon("disconnect");

	h = newClientHudElem(self);
	h.x = 320;
	h.y = 120;
	h.alignX = "center";
	h.alignY = "middle";
	h.horzAlign = "fullscreen";
	h.vertAlign = "fullscreen";
	h.fontscale = 1.8;
	h.archived = false;
	h.color = (0.4, 0.8, 1);
	h.label = level.btd_ability_labels["hover0"];
	end = getTime() + seconds * 1000;
	while(isDefined(self.btd_hover_active))
	{
		left = int((end - getTime() + 999) / 1000);
		if(left < 0)
			left = 0;
		h setValue(left);
		if(left <= 5)
			h.color = (1, 0.4, 0.4);
		wait 0.2;
	}
	h destroy();
}
