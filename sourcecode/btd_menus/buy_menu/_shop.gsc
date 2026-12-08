//================================================================================================
// File Name  : _shop.gsc
// File Info  : Trader shop. Two menus: btd_shop (categories) and btd_shop_items (8 weapons per
//              page, text from client dvars ui_btd_shop0..7). Weapons, prices and unlock levels come
//              from _weapon_table.gsc. Pistols go in the pistol slot, everything else replaces the
//              main weapon. On lobby and game servers a weapon needs the player's level; on a normal
//              server every weapon is unlocked.
//              Everything is paid with currency (btd_lobby\_progress.gsc), the one money of the mod.
//              Weapons bought in the safe zone are saved in the player's file (ld_main, ld_pistol)
//              and given again at every spawn, in the safe zone and in matches. A bought weapon
//              stays unlocked ("owned"), also when it was bought at the trader in a match, so it can
//              be picked again for free at the trader or under "My weapons" at the upgrade bench.
//              Class weapons (btd_lobby\_classes.gsc) are only sold to, given to and kept by
//              players of that class; the "Class" category lists the player's own.
//================================================================================================

init()
{
	btd_lobby\_classes::setup();
	btd_lobby\_abilities::setup();
	btd_lobby\_cosmetics::setup();
	btd_lobby\_crafting::setup();	// recipes, materials, btd_craft_only
	btd_menus\buy_menu\_weapon_table::build();

	for(i = 0; i < level.btd_weapons.size; i++)
		precacheItem(level.btd_weapons[i].weapon);

	game["menu_btd_shop"] = "btd_shop";
	game["menu_btd_shop_items"] = "btd_shop_items";
	precacheMenu(game["menu_btd_shop"]);
	precacheMenu(game["menu_btd_shop_items"]);

	level.btd_shop_page_size = 8;

	level.btd_shop_titles = [];
	level.btd_shop_titles["pistol"] = "Pistols";
	level.btd_shop_titles["smg"] = "Sub Machine Guns";
	level.btd_shop_titles["shotgun"] = "Shotguns";
	level.btd_shop_titles["assault"] = "Assault Rifles";
	level.btd_shop_titles["lmg"] = "Light Machine Guns";
	level.btd_shop_titles["sniper"] = "Sniper Rifles";
	level.btd_shop_titles["launcher"] = "Launchers";
	level.btd_shop_titles["class"] = "Class weapons";
	level.btd_shop_titles["supplies"] = "Supplies";

	thread onPlayerConnect();
}

onPlayerConnect()
{
	while(1)
	{
		level waittill("connecting", player);
		player thread onMenuResponse();
	}
}

// Opens the category menu. Called by the trader.
open_shop()
{
	self setClientDvar("ui_btd_shop_info", self shop_info(self btd_lobby\_progress::get_level()));
	self openMenu(game["menu_btd_shop"]);
}

shop_info(lvl)
{
	info = "Level " + self btd_lobby\_progress::get_display_level() + "    Currency " + btd_lobby\_progress::format_currency(self btd_lobby\_progress::get_currency());
	if(self btd_lobby\_progress::has_levels())
		info = info + "    " + btd_lobby\_classes::class_name(self btd_lobby\_classes::get_class());
	return info;
}

onMenuResponse()
{
	self endon("disconnect");

	while(1)
	{
		self waittill("menuresponse", menu, response);

		if(menu == game["menu_btd_shop"])
		{
			if(response == "trade")
			{
				if(isDefined(level.btd_trade) && level.btd_trade)
					self btd_lobby\_trade::open();	// safe zone only, btd_lobby\_trade.gsc
			}
			else if(isDefined(level.btd_shop_titles[response]))
			{
				self.btd_shop_cat = response;
				self.btd_shop_page = 0;
				self show_page();
			}
		}
		else if(menu == game["menu_btd_shop_items"] && isDefined(self.btd_shop_cat) && self.btd_shop_cat == "trade")
			self btd_lobby\_trade::on_response(response);	// opened from the trader, btd_lobby\_trade.gsc
		else if(menu == game["menu_btd_shop_items"] && isDefined(self.btd_shop_cat) && self.btd_shop_cat == "cosmetic")
			self btd_lobby\_cosmetics::on_response(response);	// opened from the upgrade bench
		else if(menu == game["menu_btd_shop_items"] && isDefined(self.btd_shop_cat) && self.btd_shop_cat == "training")
			self btd_lobby\_training::on_response(response);	// opened from the upgrade bench
		else if(menu == game["menu_btd_shop_items"] && isDefined(self.btd_shop_cat) && self.btd_shop_cat == "craft")
			self btd_lobby\_crafting::on_response(response);	// opened from the upgrade bench
		else if(menu == game["menu_btd_shop_items"])
		{
			if(response == "next")
			{
				self.btd_shop_page++;
				self show_page();
			}
			else if(response == "prev")
			{
				self.btd_shop_page--;
				self show_page();
			}
			else if(response == "back")
			{
				self closeMenu();
				if(self.btd_shop_cat == "owned")
					self btd_lobby\_lobby::open_upgrade_menu();	// "My weapons" came from the bench
				else
					self open_shop();
			}
			else if(response.size > 4 && getSubStr(response, 0, 4) == "item")
			{
				self buy_slot(int(getSubStr(response, 4)));
			}
		}
	}
}

category_weapons(cat)
{
	list = [];
	if(cat == "owned")
	{
		// The player's unlocked weapons, pistols first, in shop order.
		for(i = 0; i < level.btd_weapons.size; i++)
		{
			if(level.btd_weapons[i].category == "pistol" && self is_owned(level.btd_weapons[i].weapon))
				list[list.size] = level.btd_weapons[i];
		}
		for(i = 0; i < level.btd_weapons.size; i++)
		{
			if(level.btd_weapons[i].category != "pistol" && self is_owned(level.btd_weapons[i].weapon))
				list[list.size] = level.btd_weapons[i];
		}
		return list;
	}

	if(cat == "supplies")
	{
		// Not weapons: a struct with category "supply" is bought by buy_supply().
		item = spawnStruct();
		item.name = "Medpack";
		item.category = "supply";
		item.price = 300;
		list[0] = item;
		return list;
	}

	if(cat == "class")
	{
		// Weapons of the player's class, in shop order.
		current = self btd_lobby\_classes::get_class();
		for(i = 0; i < level.btd_weapons.size; i++)
		{
			if(current != "" && level.btd_weapons[i].class == current && !self btd_lobby\_crafting::hidden_in_shop(level.btd_weapons[i]))
				list[list.size] = level.btd_weapons[i];
		}
		return list;
	}

	for(i = 0; i < level.btd_weapons.size; i++)
	{
		if(level.btd_weapons[i].category == cat && !self btd_lobby\_crafting::hidden_in_shop(level.btd_weapons[i]))
			list[list.size] = level.btd_weapons[i];
	}
	return list;
}

show_page()
{
	list = self category_weapons(self.btd_shop_cat);
	page_size = level.btd_shop_page_size;
	pages = int((list.size + page_size - 1) / page_size);
	if(pages < 1)
		pages = 1;

	if(self.btd_shop_page >= pages)
		self.btd_shop_page = pages - 1;
	if(self.btd_shop_page < 0)
		self.btd_shop_page = 0;

	lvl = self btd_lobby\_progress::get_level();
	self.btd_shop_slots = [];

	for(i = 0; i < page_size; i++)
	{
		index = self.btd_shop_page * page_size + i;
		text = "";
		if(index < list.size)
		{
			w = list[index];
			self.btd_shop_slots[i] = w;
			if(w.category == "supply")
				text = w.name + " (" + self btd_lobby\_abilities::medpacks() + "/2, key 7)  ^2" + btd_lobby\_progress::format_currency(w.price);
			else if(!self btd_lobby\_classes::can_use(w))
				text = "^5" + w.name + "  (" + btd_lobby\_classes::class_name(w.class) + " only)";
			else if(self is_equipped(w))
				text = "^3" + w.name + "  (equipped)";
			else if(self is_owned(w.weapon))
				text = w.name + "  ^2OWNED";
			else if(lvl >= w.unlock)
				text = w.name + "  ^2" + btd_lobby\_progress::format_currency(w.price);
			else
				text = "^1" + w.name + "  (Level " + w.unlock + ")";
		}
		self setClientDvar("ui_btd_shop" + i, text);
	}

	if(self.btd_shop_cat == "owned")
		title = "My weapons";
	else
		title = level.btd_shop_titles[self.btd_shop_cat];
	if(list.size == 0 && self.btd_shop_cat == "owned")
		self setClientDvar("ui_btd_shop0", "^1Nothing unlocked yet, buy weapons at the trader");
	if(list.size == 0 && self.btd_shop_cat == "class")
	{
		if(!self btd_lobby\_progress::has_levels())
			self setClientDvar("ui_btd_shop0", "^1This server has no classes");
		else if(self btd_lobby\_classes::get_class() == "")
			self setClientDvar("ui_btd_shop0", "^1Pick a class at the upgrade bench in the safe zone");
		else
			self setClientDvar("ui_btd_shop0", "^1No weapons for your class yet");
	}
	if(pages > 1)
		title = title + "  " + (self.btd_shop_page + 1) + "/" + pages;
	self setClientDvar("ui_btd_shop_title", title);
	self setClientDvar("ui_btd_shop_info", self shop_info(lvl));
	self setClientDvar("ui_btd_shop_prev", (self.btd_shop_page > 0));
	self setClientDvar("ui_btd_shop_next", (self.btd_shop_page < pages - 1));

	self openMenu(game["menu_btd_shop_items"]);
}

buy_slot(slot)
{
	if(!isDefined(self.btd_shop_slots) || !isDefined(self.btd_shop_slots[slot]))
		return;

	w = self.btd_shop_slots[slot];

	if(w.category == "supply")
	{
		self buy_supply(w);
		return;
	}

	if(!self btd_lobby\_classes::can_use(w))
	{
		self class_refusal(w);
		return;
	}

	// Unlocked weapons are free to pick again (safe zone only).
	if(self is_owned(w.weapon))
	{
		self equip_owned(w);
		if(self.btd_shop_cat == "owned")
			self show_page();	// refresh the "(equipped)" marks
		return;
	}

	if(self btd_lobby\_crafting::hidden_in_shop(w))
	{
		self iPrintLnBold("^3" + w.name + " ^7can only be crafted at the upgrade bench");
		self playLocalSound("error_btd");
		return;
	}

	if(self btd_lobby\_progress::get_level() < w.unlock)
	{
		self iPrintLnBold("^1" + w.name + " ^7unlocks at level ^3" + w.unlock);
		self playLocalSound("error_btd");
		return;
	}

	if(self btd_lobby\_progress::get_currency() < w.price)
	{
		self iPrintLnBold("^1Not enough currency. ^7" + w.name + " costs " + btd_lobby\_progress::format_currency(w.price));
		self playLocalSound("error_btd");
		return;
	}

	if(self hasWeapon(w.weapon))
	{
		self btd_general\_hardcore::give_ammo(w.weapon);
		self iPrintLn("You already have the " + w.name + ", ammo refilled.");
		return;
	}

	// Unlock (and in the safe zone equip) the weapon in the same save as the payment, and roll
	// that back if the save fails, so nobody pays for something that wasn't saved.
	key = self loadout_key(w);
	old = self btd_lobby\_common::get_str(key);
	old_owned = self btd_lobby\_common::get_str("owned");
	self mark_owned(w);
	if(!self btd_lobby\_progress::spend_currency(w.price))
	{
		if(isDefined(self.btd_data))
		{
			self btd_lobby\_common::set_value(key, old);
			self btd_lobby\_common::set_value("owned", old_owned);
		}
		self iPrintLnBold("^1Saving failed, nothing was bought.");
		self playLocalSound("error_btd");
		return;
	}

	// Drop whatever is in the same slot (pistol or main weapon) so players carry one of each.
	self drop_for(w);

	self giveWeapon(w.weapon);
	self btd_general\_hardcore::give_ammo(w.weapon);
	self switchToWeapon(w.weapon);
	self playLocalSound("kaching");
	self iPrintLn("Bought ^3" + w.name + " ^7for " + btd_lobby\_progress::format_currency(w.price) + " currency");
	if(self btd_lobby\_progress::has_levels())
	{
		if(btd_lobby\_common::is_lobby())
			self iPrintLn("^2Unlocked for good: ^7you start your matches with the ^3" + w.name);
		else
			self iPrintLn("^2Unlocked for good: ^7pick it for free at the trader or the upgrade bench");
	}

	self setClientDvar("ui_btd_shop_info", self shop_info(self btd_lobby\_progress::get_level()));
}

// Which saved slot a weapon goes to. With the Second Primary Slot upgrade there are two main slots:
// a weapon already saved stays where it is, else the empty one, else the one the player holds now.
// A medpack: up to 2, used with key 7. Medpacks only matter in matches, so the safe zone refuses.
buy_supply(w)
{
	if(btd_lobby\_common::is_lobby())
	{
		self iPrintLnBold("^1Medpacks work in matches ^7- buy them at the trader there");
		self playLocalSound("error_btd");
		return;
	}
	if(self btd_lobby\_abilities::medpacks() >= 2)
	{
		self iPrintLnBold("^1You already carry 2 medpacks");
		self playLocalSound("error_btd");
		return;
	}
	if(!self btd_lobby\_progress::spend_currency(w.price))
	{
		self iPrintLnBold("^1Not enough currency. ^7Medpack costs " + btd_lobby\_progress::format_currency(w.price));
		self playLocalSound("error_btd");
		return;
	}
	self btd_lobby\_abilities::give_medpacks(1);
	self playLocalSound("kaching");
	self iPrintLn("Bought a ^2medpack ^7for " + btd_lobby\_progress::format_currency(w.price));
	self setClientDvar("ui_btd_shop_info", self shop_info(self btd_lobby\_progress::get_level()));
	self show_page();
}

loadout_key(w)
{
	if(w.category == "pistol")
		return "ld_pistol";
	if(!self has_slot2())
		return "ld_main";
	if(self btd_lobby\_common::get_str("ld_main") == w.weapon)
		return "ld_main";
	if(self btd_lobby\_common::get_str("ld_main2") == w.weapon)
		return "ld_main2";
	if(self btd_lobby\_common::get_str("ld_main") == "")
		return "ld_main";
	if(self btd_lobby\_common::get_str("ld_main2") == "")
		return "ld_main2";
	if(self getCurrentWeapon() == self btd_lobby\_common::get_str("ld_main2"))
		return "ld_main2";
	return "ld_main";
}

// The Second Primary Slot upgrade (btd_lobby\_lobby.gsc, level 70, 15,000): carry two main weapons.
has_slot2()
{
	if(!self btd_lobby\_progress::has_levels())
		return false;
	return (self btd_lobby\_common::get_int("upg_slot2") >= 1);
}

// Takes what the weapon about to be given replaces: the same slot, which for main weapons with the
// second slot is only needed once two are held (the one in hand goes, else the first).
drop_for(w)
{
	weapons = self getWeaponsList();
	if(w.category == "pistol" || !self has_slot2())
	{
		for(i = 0; i < weapons.size; i++)
		{
			if(is_slot_weapon(weapons[i], w.category))
				self takeWeapon(weapons[i]);
		}
		return;
	}

	mains = [];
	for(i = 0; i < weapons.size; i++)
	{
		o = find_weapon(weapons[i]);
		if(isDefined(o) && o.category != "pistol" && weapons[i] != w.weapon)
			mains[mains.size] = weapons[i];
	}
	if(mains.size < 2)
		return;
	victim = mains[0];
	cur = self getCurrentWeapon();
	for(i = 0; i < mains.size; i++)
	{
		if(mains[i] == cur)
			victim = cur;
	}
	self takeWeapon(victim);
}

// In memory only: adds the weapon to "owned" and, in the safe zone, equips it. The caller saves.
mark_owned(w)
{
	if(!self btd_lobby\_progress::has_levels())
		return;
	// Check before equipping: is_owned also counts the equipped weapons.
	if(!self is_owned(w.weapon))
	{
		old_owned = self btd_lobby\_common::get_str("owned");
		if(old_owned == "")
			self btd_lobby\_common::set_value("owned", w.weapon);
		else
			self btd_lobby\_common::set_value("owned", old_owned + "," + w.weapon);
	}
	if(btd_lobby\_common::is_lobby())
		self btd_lobby\_common::set_value(self loadout_key(w), w.weapon);
}

// True if an owned weapon sits in the same slot as a weapon of the given category.
is_slot_weapon(weapon, category)
{
	owned = undefined;
	for(i = 0; i < level.btd_weapons.size; i++)
	{
		if(level.btd_weapons[i].weapon == weapon)
		{
			owned = level.btd_weapons[i];
			break;
		}
	}

	if(!isDefined(owned))
		return false;	// grenades, knife and anything not sold here stay

	return ((owned.category == "pistol") == (category == "pistol"));
}

//================================================================================================
// Saved loadout: what the player bought in the safe zone, kept in btd_data/players/<guid>.txt
//================================================================================================

// Picking an unlocked weapon in the safe zone makes it the one the player starts matches with.
// Match servers keep the saved loadout as it is.
save_loadout(w)
{
	if(!btd_lobby\_common::is_lobby() || !isDefined(self.btd_persist) || !self.btd_persist)
		return;

	key = self loadout_key(w);
	old = self btd_lobby\_common::get_str(key);
	self btd_lobby\_common::set_value(key, w.weapon);
	if(!self btd_lobby\_common::save_player())
	{
		self btd_lobby\_common::set_value(key, old);
		self iPrintLn("^1Saving your loadout failed.");
		return;
	}
	self iPrintLn("^2Equipped: ^7you start your matches with the ^3" + w.name);
}

//================================================================================================
// Unlocked weapons: "owned" in the player file, a comma separated list of weapon names. Buying a
// weapon (safe zone or match) unlocks it; after that it can be picked for free at the trader or
// under "My weapons" at the upgrade bench.
//================================================================================================

is_owned(weapon)
{
	if(!self btd_lobby\_progress::has_levels())
		return false;
	if(weapon == self btd_lobby\_common::get_str("ld_main") || weapon == self btd_lobby\_common::get_str("ld_pistol") || weapon == self btd_lobby\_common::get_str("ld_main2"))
		return true;
	list = strTok(self btd_lobby\_common::get_str("owned"), ",");
	for(i = 0; i < list.size; i++)
	{
		if(list[i] == weapon)
			return true;
	}
	return false;
}

is_equipped(w)
{
	if(!self btd_lobby\_progress::has_levels())
		return false;
	if(w.category == "pistol")
		return (self btd_lobby\_common::get_str("ld_pistol") == w.weapon);
	return (self btd_lobby\_common::get_str("ld_main") == w.weapon || self btd_lobby\_common::get_str("ld_main2") == w.weapon);
}

// Upgrade bench, "My weapons": the shop item list with only the unlocked weapons.
open_owned()
{
	self closeMenu();
	self.btd_shop_cat = "owned";
	self.btd_shop_page = 0;
	self show_page();
}

// Picks an unlocked weapon as the main weapon or pistol: free, saved, and given right away.
equip_owned(w)
{
	if(!self btd_lobby\_classes::can_use(w))
	{
		self class_refusal(w);
		return;
	}

	if(self btd_lobby\_progress::get_level() < w.unlock)
	{
		self iPrintLnBold("^1" + w.name + " ^7unlocks at level ^3" + w.unlock);
		self playLocalSound("error_btd");
		return;
	}

	if(isAlive(self) && self.sessionstate == "playing")
	{
		self give_owned(w);
		self switchToWeapon(w.weapon);
	}

	if(!btd_lobby\_common::is_lobby())
	{
		self iPrintLn("Took your ^3" + w.name);	// a match doesn't change the saved loadout
		self playLocalSound("mouse_click");
		return;
	}

	if(self is_equipped(w))
	{
		self iPrintLn("^3" + w.name + " ^7is already equipped.");
		return;
	}

	self save_loadout(w);
	self playLocalSound("mouse_click");
}

find_weapon(weapon)
{
	if(!isDefined(weapon) || weapon == "")
		return undefined;
	for(i = 0; i < level.btd_weapons.size; i++)
	{
		if(level.btd_weapons[i].weapon == weapon)
			return level.btd_weapons[i];
	}
	return undefined;
}

// Lobby and game servers thread this when the player connects.
saved_loadout_loop()
{
	self endon("disconnect");
	self thread class_weapon_watch();

	while(1)
	{
		self waittill("spawned_player");
		waittillframeend;	// after _class.gsc gave the class loadout
		self give_saved_loadout();
	}
}

give_saved_loadout()
{
	if(!isDefined(self.btd_data) || !isAlive(self))
		return;

	lvl = self btd_lobby\_progress::get_level();
	pistol = find_weapon(self btd_lobby\_common::get_str("ld_pistol"));
	main = find_weapon(self btd_lobby\_common::get_str("ld_main"));
	if(isDefined(level.pistolonly) && level.pistolonly == 1)
		main = undefined;
	// Weapons of another class stay saved (they come back after switching back) but aren't given.
	if(isDefined(pistol) && !self btd_lobby\_classes::can_use(pistol))
		pistol = undefined;
	if(isDefined(main) && !self btd_lobby\_classes::can_use(main))
		main = undefined;
	main2 = undefined;
	if(self has_slot2() && !(isDefined(level.pistolonly) && level.pistolonly == 1))
		main2 = find_weapon(self btd_lobby\_common::get_str("ld_main2"));
	if(isDefined(main2) && !self btd_lobby\_classes::can_use(main2))
		main2 = undefined;

	if(isDefined(pistol) && lvl >= pistol.unlock)
		self give_owned(pistol);
	if(isDefined(main2) && lvl >= main2.unlock)
		self give_owned(main2);
	if(isDefined(main) && lvl >= main.unlock)
	{
		self give_owned(main);
		self switchToWeapon(main.weapon);
	}
	else if(isDefined(pistol) && lvl >= pistol.unlock)
	{
		self switchToWeapon(pistol.weapon);
	}
}

give_owned(w)
{
	if(self hasWeapon(w.weapon))
	{
		self btd_general\_hardcore::give_ammo(w.weapon);
		return;
	}

	self drop_for(w);

	self giveWeapon(w.weapon);
	self btd_general\_hardcore::give_ammo(w.weapon);
}

//================================================================================================
// Class weapons (btd_lobby\_classes.gsc)
//================================================================================================

class_refusal(w)
{
	self iPrintLnBold("^5" + w.name + " ^7is a ^3" + btd_lobby\_classes::class_name(w.class) + " ^7weapon");
	if(btd_lobby\_common::is_lobby())
		self iPrintLn("Pick that class at the upgrade bench to use it");
	self playLocalSound("error_btd");
}

// Takes every weapon of another class the player holds (after a class switch).
take_restricted_weapons()
{
	weapons = self getWeaponsList();
	for(i = 0; i < weapons.size; i++)
	{
		w = find_weapon(weapons[i]);
		if(isDefined(w) && !self btd_lobby\_classes::can_use(w))
			self takeWeapon(weapons[i]);
	}
}

// Weapons of another class picked up from the ground are taken away again.
class_weapon_watch()
{
	self endon("disconnect");

	while(1)
	{
		self waittill("weapon_change", weapon);
		w = find_weapon(weapon);
		if(!isDefined(w) || self btd_lobby\_classes::can_use(w))
			continue;

		self takeWeapon(weapon);
		self class_refusal(w);

		// Switch to another shop weapon the player still has.
		weapons = self getWeaponsList();
		for(i = 0; i < weapons.size; i++)
		{
			if(isDefined(find_weapon(weapons[i])))
			{
				self switchToWeapon(weapons[i]);
				break;
			}
		}
	}
}
