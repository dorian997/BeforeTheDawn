//================================================================================================
// File Name  : _weapon_table.gsc
// File Info  : Every weapon the shop sells: weapon file, name in the menu, category, price and the
//              level that unlocks it. Edit this list to change prices or unlocks; the order inside
//              a category is the order in the menu. Categories: pistol, smg, shotgun, assault, lmg,
//              sniper, launcher. Only weapons that load in CoD4 multiplayer (AW50 and AT4 failed
//              to load on the test server and crashed it when precached). The custom weapons
//              (the five old ones are retired, see custom_weapons/README.md) need their models
//              in mod.ff. They are sold unless btd_custom_weapons is 0; set it to 0
//              on a server whose mod.ff lacks them, because precaching a missing weapon crashes it.
//              Class weapons (add_class) can only be bought and used by that class, see
//              btd_lobby\_classes.gsc. They are stock or existing custom weapons moved out of the
//              open shop on purpose: CoD4 loads at most 128 weapon files, so new weapon files are
//              not free.
//================================================================================================

build()
{
	level.btd_weapons = [];

	// pistol
	add("beretta_mp", "Beretta M9", "pistol", 200, 1);
	add("usp_mp", "USP .45", "pistol", 200, 1);
	add("colt45_mp", "M1911 .45", "pistol", 250, 2);
	add_class("beretta_silencer_mp", "Beretta M9 Silenced", "pistol", 350, 6, "medic");
	add("usp_silencer_mp", "USP .45 Silenced", "pistol", 500, 11);
	add("deserteagle_mp", "Desert Eagle", "pistol", 650, 18);
	add("colt45_silencer_mp", "M1911 .45 Silenced", "pistol", 850, 26);
	add_class("deserteaglegold_mp", "Gold Desert Eagle", "pistol", 2700, 100, "tank");

	// smg
	add("mp5_mp", "MP5", "smg", 500, 1);
	add("skorpion_mp", "Skorpion", "smg", 600, 3);
	add("uzi_mp", "Mini-Uzi", "smg", 600, 5);
	add("mp5_reflex_mp", "MP5 Red Dot", "smg", 700, 7);
	add("ak74u_mp", "AK-74u", "smg", 700, 8);
	add_class("skorpion_reflex_mp", "Skorpion Red Dot", "smg", 800, 12, "scout");
	add("uzi_reflex_mp", "Mini-Uzi Red Dot", "smg", 850, 14);
	add("p90_mp", "P90", "smg", 900, 17);
	add_class("mp5_silencer_mp", "MP5 Silenced", "smg", 1050, 22, "medic");
	add("ak74u_reflex_mp", "AK-74u Red Dot", "smg", 1100, 25);
	add("skorpion_silencer_mp", "Skorpion Silenced", "smg", 1300, 31);
	add("uzi_silencer_mp", "Mini-Uzi Silenced", "smg", 1350, 34);
	add("p90_reflex_mp", "P90 Red Dot", "smg", 1400, 36);
	add("ak74u_silencer_mp", "AK-74u Silenced", "smg", 1600, 44);
	add_class("p90_silencer_mp", "P90 Silenced", "smg", 1900, 56, "medic");

	// assault
	add("m16_mp", "M16A4", "assault", 1000, 9);
	add("m4_mp", "M4 Carbine", "assault", 1100, 13);
	add("mp44_mp", "MP44", "assault", 1200, 16);
	add("ak47_mp", "AK-47", "assault", 1300, 21);
	add_class("m16_reflex_mp", "M16A4 Red Dot", "assault", 1400, 23, "soldier");
	add("g3_mp", "G3", "assault", 1500, 27);
	add_class("m4_reflex_mp", "M4 Carbine Red Dot", "assault", 1500, 29, "scout");
	add("g36c_mp", "G36C", "assault", 1600, 32);
	add("ak47_reflex_mp", "AK-47 Red Dot", "assault", 1700, 35);
	add("m14_mp", "M14", "assault", 1700, 37);
	add("m16_silencer_mp", "M16A4 Silenced", "assault", 1800, 40);
	add("g3_reflex_mp", "G3 Red Dot", "assault", 1900, 43);
	add("m4_silencer_mp", "M4 Carbine Silenced", "assault", 1950, 46);
	add("g36c_reflex_mp", "G36C Red Dot", "assault", 2000, 48);
	add("ak47_silencer_mp", "AK-47 Silenced", "assault", 2100, 52);
	add("m14_reflex_mp", "M14 Red Dot", "assault", 2150, 54);
	add("g3_silencer_mp", "G3 Silenced", "assault", 2200, 57);
	add("g36c_silencer_mp", "G36C Silenced", "assault", 2350, 62);
	add("m14_silencer_mp", "M14 Silenced", "assault", 2450, 66);

	// shotgun
	add("winchester1200_mp", "W1200", "shotgun", 500, 1);
	add("m1014_mp", "M1014", "shotgun", 600, 4);
	add("winchester1200_reflex_mp", "W1200 Red Dot", "shotgun", 750, 10);
	add("m1014_reflex_mp", "M1014 Red Dot", "shotgun", 1000, 19);
	add_class("winchester1200_grip_mp", "W1200 Grip", "shotgun", 1200, 28, "tank");
	add_class("m1014_grip_mp", "M1014 Grip", "shotgun", 1450, 38, "tank");

	// lmg
	add("saw_mp", "M249 SAW", "lmg", 1700, 20);
	add("rpd_mp", "RPD", "lmg", 1950, 30);
	add("saw_reflex_mp", "M249 SAW Red Dot", "lmg", 2200, 39);
	add_class("m60e4_mp", "M60E4", "lmg", 2300, 45, "gunner");
	add("rpd_reflex_mp", "RPD Red Dot", "lmg", 2400, 49);
	add("saw_grip_mp", "M249 SAW Grip", "lmg", 2600, 55);
	add("m60e4_reflex_mp", "M60E4 Red Dot", "lmg", 2700, 60);
	add("rpd_grip_mp", "RPD Grip", "lmg", 2800, 63);
	add_class("m60e4_grip_mp", "M60E4 Grip", "lmg", 3000, 71, "gunner");

	// sniper
	add("m40a3_mp", "M40A3", "sniper", 1400, 15);
	add("remington700_mp", "R700", "sniper", 1600, 24);
	add("m21_mp", "M21", "sniper", 1800, 33);
	add_class("dragunov_mp", "Dragunov", "sniper", 2050, 42, "sniper");
	add_class("barrett_mp", "Barrett .50cal", "sniper", 3000, 80, "sniper");

	// launcher
	add("rpg_mp", "RPG-7", "launcher", 3300, 51);

	// BEGIN class weapons (generated by tools/weapons/class_weapons.py, do not edit by hand)
	// soldier
	add_class_weapon("ironcladbattlerifle_mp", "Ironclad Battle Rifle", "assault", 1200, 21, "soldier");
	add_class_weapon("vanguardrifle_mp", "Vanguard Rifle", "assault", 1500, 29, "soldier");
	add_class_weapon("grenadierar_mp", "Grenadier AR", "assault", 2100, 46, "soldier");
	// medic
	add_class_weapon("menderpistol_mp", "Mender Pistol", "pistol", 1200, 21, "medic");
	add_class_weapon("fieldsurgeonsmg_mp", "Field Surgeon SMG", "smg", 2100, 46, "medic");
	add_class_weapon("syringerifle_mp", "Syringe Rifle", "assault", 3000, 71, "medic");
	// scout
	add_class_weapon("dualmachinepistols_mp", "Dual Machine Pistols", "pistol", 1200, 21, "scout");
	add_class_weapon("sprintersmg_mp", "Sprinter SMG", "smg", 2100, 46, "scout");
	add_class_weapon("couriercarbine_mp", "Courier Carbine", "assault", 3000, 71, "scout");
	// assassin
	add_class_weapon("shadowfangpistol_mp", "Shadow Fang Pistol", "pistol", 1800, 37, "assassin");
	add_class_weapon("silentvipersmg_mp", "Silent Viper SMG", "smg", 2400, 54, "assassin");
	add_class_weapon("crossbowpistol_mp", "Crossbow Pistol", "pistol", 2700, 63, "assassin");
	// sniper
	add_class_weapon("hawkeyedmr_mp", "Hawkeye DMR", "sniper", 900, 12, "sniper");
	add_class_weapon("stormbreakerrailgun_mp", "Stormbreaker Railgun", "sniper", 3300, 79, "sniper");
	add_class_weapon("longshotamr_mp", "Longshot AMR", "sniper", 3600, 88, "sniper");
	// engineer
	add_class_weapon("drilllauncher_mp", "Drill Launcher", "launcher", 600, 4, "engineer");
	add_class_weapon("scrapcannon_mp", "Scrap Cannon", "shotgun", 900, 12, "engineer");
	add_class_weapon("wrenchpistol_mp", "Wrench Pistol", "pistol", 1200, 21, "engineer");
	add_class_weapon("rivetgun_mp", "Rivet Gun", "smg", 1500, 29, "engineer");
	add_class_weapon("nailgunpro_mp", "Nail Gun Pro", "smg", 1800, 37, "engineer");
	add_class_weapon("teslapistol_mp", "Tesla Pistol", "smg", 2400, 54, "engineer");
	add_class_weapon("gearrifle_mp", "Gear Rifle", "assault", 2700, 63, "engineer");
	add_class_weapon("arcwelderrifle_mp", "Arc Welder Rifle", "assault", 3000, 71, "engineer");
	add_class_weapon("pneumaticcarbine_mp", "Pneumatic Carbine", "assault", 3300, 79, "engineer");
	add_class_weapon("boltthrower_mp", "Bolt Thrower", "sniper", 3900, 96, "engineer");
	// demolisher
	add_class_weapon("grenademachinegun_mp", "Grenade Machine Gun", "launcher", 600, 4, "demolisher");
	add_class_weapon("rocketbarragepod_mp", "Rocket Barrage Pod", "launcher", 1500, 29, "demolisher");
	add_class_weapon("mortarlauncher_mp", "Mortar Launcher", "launcher", 3300, 79, "demolisher");
	// tank
	add_class_weapon("juggernautdoublebarrel_mp", "Juggernaut Double Barrel", "shotgun", 1200, 21, "tank");
	add_class_weapon("breacherautoshotgun_mp", "Breacher Auto Shotgun", "shotgun", 2100, 46, "tank");
	add_class_weapon("handcannonrevolver_mp", "Hand Cannon Revolver", "pistol", 3900, 96, "tank");
	// gunner
	add_class_weapon("drumsupportgun_mp", "Drum Support Gun", "lmg", 1200, 21, "gunner");
	add_class_weapon("beltfedheavymg_mp", "Belt-Fed Heavy MG", "lmg", 1800, 37, "gunner");
	add_class_weapon("gatlingminigun_mp", "Gatling Minigun", "lmg", 2400, 54, "gunner");
	// shock
	add_class_weapon("thundercannon_mp", "Thunder Cannon", "launcher", 900, 12, "shock");
	add_class_weapon("voltaicshotgun_mp", "Voltaic Shotgun", "shotgun", 1200, 21, "shock");
	add_class_weapon("stormpistol_mp", "Storm Pistol", "pistol", 1500, 29, "shock");
	add_class_weapon("overloadrevolver_mp", "Overload Revolver", "pistol", 1800, 37, "shock");
	add_class_weapon("ionsmg_mp", "Ion SMG", "smg", 2400, 54, "shock");
	add_class_weapon("chainlightninggun_mp", "Chain Lightning Gun", "smg", 3000, 71, "shock");
	add_class_weapon("capacitorrifle_mp", "Capacitor Rifle", "assault", 3300, 79, "shock");
	add_class_weapon("arccaster_mp", "Arc Caster", "assault", 3600, 88, "shock");
	// END class weapons
}

// Class weapons (tools/weapons/class_weapons.py, custom_weapons/CLASS_WEAPONS.md): their weapon files live in
// mod.ff. Sold unless btd_class_weapons is 0; set it to 0 on a server whose mod.ff is older than these weapon
// files, because precaching a missing weapon crashes the server.
add_class_weapon(weapon, name, category, price, unlock_level, class_id)
{
	if(getDvar("btd_class_weapons") == "0")
		return;
	// btd_class_weapon_list "drilllauncher_mp,scrapcannon_mp": only these weapons (CoD4 loads at most 128 weapon assets)
	only = getDvar("btd_class_weapon_list");
	if(only != "" && !isSubStr("," + only + ",", "," + weapon + ","))
		return;
	add_class(weapon, name, category, price, unlock_level, class_id);
}

// Custom weapons whose models live in mod.ff. On unless btd_custom_weapons is 0.
add_custom(weapon, name, category, price, unlock_level)
{
	add_custom_class(weapon, name, category, price, unlock_level, "");
}

add_custom_class(weapon, name, category, price, unlock_level, class_id)
{
	if(getDvar("btd_custom_weapons") == "0")
		return;
	add_class(weapon, name, category, price, unlock_level, class_id);
}

add(weapon, name, category, price, unlock_level)
{
	add_class(weapon, name, category, price, unlock_level, "");
}

// class_id: class id from btd_lobby\_classes.gsc, or "" for a weapon everyone can buy.
add_class(weapon, name, category, price, unlock_level, class_id)
{
	w = spawnStruct();
	w.weapon = weapon;
	w.name = name;
	w.category = category;
	w.base_price = price;
	w.price = shop_price(price, unlock_level);
	w.unlock = unlock_level;
	w.class = class_id;
	level.btd_weapons[level.btd_weapons.size] = w;
}

// What the trader asks for a weapon. Everything that uses w.price (buying, salvage payback, trade value)
// follows from here, so this is the one place for weapon prices.
//   btd_weapon_price_mult  (default 3)  multiplier on the old price scale
//   btd_weapon_price_mode  (default 1)  1 = price rises with the unlock level, same for every weapon of that
//                                       level: mult * (200 + 37.5 * (level - 1)) rounded to 50, level 1 = 600,
//                                       level 100 = 11750 with mult 3. A higher level always costs more.
//                                       0 = the price column of the table times the multiplier (not monotone)
shop_price(table_price, unlock_level)
{
	mult = getDvarInt("btd_weapon_price_mult");
	if(getDvar("btd_weapon_price_mult") == "")
		mult = 3;
	if(mult < 1)
		mult = 1;

	if(getDvar("btd_weapon_price_mode") == "0")
		return table_price * mult;

	// mult * (400 + 75 * (level - 1)) / 2, to the nearest 50
	raw = mult * (400 + 75 * (unlock_level - 1));
	return int((raw + 50) / 100) * 50;
}
