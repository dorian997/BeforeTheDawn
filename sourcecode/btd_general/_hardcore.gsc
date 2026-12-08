//================================================================================================
// File Name  : _hardcore.gsc
// File Info  : Hardcore match modifier. The lobby leader switches it on in the match settings
//              (btd_hardcore, passed to the game server by the supervisor). It is NOT the stock
//              CoD4 hardcore HUD (scr_hardcore), which is a separate setting.
//
//              With btd_hardcore 1 every modifier below applies. Each one has its own dvar, so an
//              admin can drop or tune one in btd_settings.cfg (all default to the hardcore values).
//
// Dvars: btd_hardcore             0 = off, 1 = on (default 0)
//        btd_hc_friendlyfire      players damage each other (1 = on, default 1)
//        btd_hc_nohealing         no medpacks, no healing abilities (Medic regen, wards, Revive
//                                 Pulse, Rally, Field Care, medpack crate), 1 = on, default 1
//        btd_hc_zomhealth_pct     zombie health in percent of btd_zombiehealth (default 150)
//        btd_hc_zomdmg_pct        zombie damage in percent of btd_zomdmg (default 150)
//        btd_hc_ammo_pct          reserve ammo in percent of a full supply from ammo drops, the
//                                 trader, supply drops and spawn weapons (10 to 100, default 50)
//        btd_hc_reward_pct        XP and currency in percent on top of the difficulty reward,
//                                 btd_reward_pct (100 to 400, default 150)
//================================================================================================

#include btd_general\_dvardef;

init()
{
	level.btd_hardcore = createdvar("btd_hardcore", 0, 0, 1, "int");

	// Neutral values, so the rest of the code can read them without checking btd_hardcore.
	level.btd_hc_nohealing = 0;
	level.btd_hc_ammo_pct = 100;
	level.btd_hc_reward_pct = 100;

	if(!level.btd_hardcore)
		return;

	ff = createdvar("btd_hc_friendlyfire", 1, 0, 1, "int");
	level.btd_hc_nohealing = createdvar("btd_hc_nohealing", 1, 0, 1, "int");
	health_pct = createdvar("btd_hc_zomhealth_pct", 150, 10, 1000, "int");
	dmg_pct = createdvar("btd_hc_zomdmg_pct", 150, 10, 1000, "int");
	level.btd_hc_ammo_pct = createdvar("btd_hc_ammo_pct", 50, 10, 100, "int");
	level.btd_hc_reward_pct = createdvar("btd_hc_reward_pct", 150, 100, 400, "int");

	// k3\_zombie::main reads level.zombiehealth right after this, level.zomdmg when zombies hit.
	level.zombiehealth = int(level.zombiehealth * health_pct / 100);
	level.zomdmg = int(level.zomdmg * dmg_pct / 100);
	if(level.zomdmg < 1)
		level.zomdmg = 1;

	if(ff)
		thread friendly_fire();
}

// The gametype sets level.friendlyfire from scr_team_fftype, and it may do that again later, so it
// is put back every second. 1 = the friendly takes the damage.
friendly_fire()
{
	while(1)
	{
		level.friendlyfire = 1;
		wait 1;
	}
}

// Gives a player a full ammo supply for a weapon, cut down to btd_hc_ammo_pct in hardcore.
give_ammo(weapon)
{
	self giveMaxAmmo(weapon);
	self limit_ammo(weapon);
	self btd_lobby\_training::extra_ammo(weapon);	// Training: Deep Pockets
}

// Cuts the reserve ammo of a weapon to btd_hc_ammo_pct. Does nothing outside hardcore.
limit_ammo(weapon)
{
	if(!isDefined(level.btd_hc_ammo_pct) || level.btd_hc_ammo_pct >= 100)
		return;
	stock = self getWeaponAmmoStock(weapon);
	self setWeaponAmmoStock(weapon, int(stock * level.btd_hc_ammo_pct / 100));
}

// True when healing is switched off for this match.
no_healing()
{
	return isDefined(level.btd_hc_nohealing) && level.btd_hc_nohealing;
}
