//================================================================================================
// File Name  : _shop.gsc
// File Info  : Trader shop. Two menus: btd_shop (categories) and btd_shop_items (8 weapons per
//              page, text from client dvars ui_btd_shop0..7). Weapons, prices and unlock levels come
//              from _weapon_table.gsc. Pistols go in the pistol slot, everything else replaces the
//              main weapon. On lobby and game servers a weapon needs the player's level; on a normal
//              server every weapon is unlocked.
//================================================================================================

init()
{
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
	self setClientDvar("ui_btd_shop_info", "Level " + self btd_lobby\_progress::get_level() + "    Money $" + self.money);
	self openMenu(game["menu_btd_shop"]);
}

onMenuResponse()
{
	self endon("disconnect");

	while(1)
	{
		self waittill("menuresponse", menu, response);

		if(menu == game["menu_btd_shop"])
		{
			if(isDefined(level.btd_shop_titles[response]))
			{
				self.btd_shop_cat = response;
				self.btd_shop_page = 0;
				self show_page();
			}
		}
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
	for(i = 0; i < level.btd_weapons.size; i++)
	{
		if(level.btd_weapons[i].category == cat)
			list[list.size] = level.btd_weapons[i];
	}
	return list;
}

show_page()
{
	list = category_weapons(self.btd_shop_cat);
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
			if(lvl >= w.unlock)
				text = w.name + "  ^2$" + w.price;
			else
				text = "^1" + w.name + "  (Level " + w.unlock + ")";
		}
		self setClientDvar("ui_btd_shop" + i, text);
	}

	title = level.btd_shop_titles[self.btd_shop_cat];
	if(pages > 1)
		title = title + "  " + (self.btd_shop_page + 1) + "/" + pages;
	self setClientDvar("ui_btd_shop_title", title);
	self setClientDvar("ui_btd_shop_info", "Level " + lvl + "    Money $" + self.money);
	self setClientDvar("ui_btd_shop_prev", (self.btd_shop_page > 0));
	self setClientDvar("ui_btd_shop_next", (self.btd_shop_page < pages - 1));

	self openMenu(game["menu_btd_shop_items"]);
}

buy_slot(slot)
{
	if(!isDefined(self.btd_shop_slots) || !isDefined(self.btd_shop_slots[slot]))
		return;

	w = self.btd_shop_slots[slot];

	if(self btd_lobby\_progress::get_level() < w.unlock)
	{
		self iPrintLnBold("^1" + w.name + " ^7unlocks at level ^3" + w.unlock);
		self playLocalSound("error_btd");
		return;
	}

	if(self.money < w.price)
	{
		self iPrintLnBold("^1Not enough money. ^7" + w.name + " costs $" + w.price);
		self playLocalSound("error_btd");
		return;
	}

	if(self hasWeapon(w.weapon))
	{
		self giveMaxAmmo(w.weapon);
		self iPrintLn("You already have the " + w.name + ", ammo refilled.");
		return;
	}

	// Drop whatever is in the same slot (pistol or main weapon) so players carry one of each.
	weapons = self getWeaponsList();
	for(i = 0; i < weapons.size; i++)
	{
		if(is_slot_weapon(weapons[i], w.category))
			self takeWeapon(weapons[i]);
	}

	self.money -= w.price;
	self giveWeapon(w.weapon);
	self giveMaxAmmo(w.weapon);
	self switchToWeapon(w.weapon);
	self playLocalSound("kaching");
	self iPrintLn("Bought ^3" + w.name + " ^7for $" + w.price);

	self setClientDvar("ui_btd_shop_info", "Level " + self btd_lobby\_progress::get_level() + "    Money $" + self.money);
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
