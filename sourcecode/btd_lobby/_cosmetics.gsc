//================================================================================================
// File Name  : _cosmetics.gsc
// File Info  : Cosmetics shop. Items that change how a player looks, never how the game plays:
//                Name colors   the colour (or rainbow) of the player's name in the mod's chat
//                              messages (kill sprees, multikills, join message)
//                Titles        a tag in front of the name, e.g. "[Slayer] Name"
//                Trails        a stock effect that follows the player while walking
//                Skins         player models. The list is empty until models are added, see
//                              add_skin() at the bottom of define_items()
//              Bought with the persistent currency (btd_lobby\_progress.gsc) at the upgrade bench
//              (button "Cosmetics"), saved in the player's file and equipped from the same menu.
//              It reuses the btd_shop_items menu (no new menu: CoD4 allows 32 and the safe zone is
//              close to that) and the dvars ui_btd_shop0..7. Click an owned item to equip it,
//              click the equipped one to take it off.
//
// Player file keys: cos_owned (ids separated by ","), cos_name, cos_title, cos_trail, cos_skin
//
// Config strings: every effect is loadfx'd once at start (5 stock effects, 4 of them are used by
// other scripts too, so they cost nothing extra). Titles and colours are plain strings and use none.
// Each skin needs its models precached (body, head, viewhands) and counts against the 256 model
// limit: keep it to about 10 skins and check "precacheModel" errors after adding some.
//================================================================================================

#include btd_lobby\_common;

setup()
{
	level.btd_cos_fx = [];
	level.btd_cos_fx["smoke"] = loadfx("smoke/jet_contrail");
	level.btd_cos_fx["blink"] = loadfx("misc/light_c4_blink");
	level.btd_cos_fx["pickup"] = loadfx("misc/ui_pickup_available");
	level.btd_cos_fx["spark"] = loadfx("muzzleflashes/saw_flash_wv");
	level.btd_cos_fx["flame"] = loadfx("fire/jet_afterburner");

	define_items();
}

//================================================================================================
// Item list
//================================================================================================

define_items()
{
	level.btd_cos = [];
	level.btd_cos_cats = [];
	level.btd_cos_cats[0] = "name";
	level.btd_cos_cats[1] = "title";
	level.btd_cos_cats[2] = "trail";
	level.btd_cos_cats[3] = "skin";

	level.btd_cos_cat_title = [];
	level.btd_cos_cat_title["name"] = "Name colors";
	level.btd_cos_cat_title["title"] = "Titles";
	level.btd_cos_cat_title["trail"] = "Trails";
	level.btd_cos_cat_title["skin"] = "Skins";

	// add_item(category, id, name, price, level, value)
	// value: name = colour code(s), title = tag text, trail = key of level.btd_cos_fx
	add_item("name", "red", "^1Red", 500, 1, "^1");
	add_item("name", "green", "^2Green", 500, 1, "^2");
	add_item("name", "yellow", "^3Yellow", 500, 1, "^3");
	add_item("name", "blue", "^4Blue", 500, 1, "^4");
	add_item("name", "cyan", "^5Cyan", 750, 5, "^5");
	add_item("name", "pink", "^6Pink", 750, 5, "^6");
	add_item("name", "rainbow", "^1R^3a^2i^5n^4b^6o^1w", 5000, 20, "rainbow");

	add_item("title", "rookie", "Rookie", 300, 1, "Rookie");
	add_item("title", "survivor", "Survivor", 1000, 5, "Survivor");
	add_item("title", "slayer", "Slayer", 2500, 15, "Slayer");
	add_item("title", "reaper", "Reaper's Bane", 5000, 30, "Reaper's Bane");
	add_item("title", "nightowl", "Night Owl", 5000, 30, "Night Owl");
	add_item("title", "legend", "Legend", 15000, 60, "Legend");
	add_item("title", "dawn", "Before The Dawn", 30000, 90, "Before The Dawn");

	add_item("trail", "smoke", "Smoke trail", 2000, 10, "smoke");
	add_item("trail", "spark", "Sparks", 3000, 20, "spark");
	add_item("trail", "blink", "Red blips", 3000, 20, "blink");
	add_item("trail", "pickup", "Beacon", 6000, 40, "pickup");
	add_item("trail", "flame", "Flames", 10000, 60, "flame");

	// Skins: add_skin(id, name, price, level, body, head, viewhands). Leave empty until the Meshy
	// or Blender models are in mod.csv (xmodel,...). Example:
	//   add_skin("hunter", "Hunter", 8000, 40, "body_btd_hunter", "head_btd_hunter", "viewhands_btd_hunter");
}

add_item(cat, id, name, price, lvl, value)
{
	item = spawnStruct();
	item.cat = cat;
	item.id = id;
	item.name = name;
	item.price = price;
	item.unlock = lvl;
	item.value = value;
	level.btd_cos[level.btd_cos.size] = item;
	return item;
}

add_skin(id, name, price, lvl, body, head, hands)
{
	item = add_item("skin", id, name, price, lvl, body);
	item.head = head;
	item.hands = hands;
	precacheModel(body);
	precacheModel(head);
	precacheModel(hands);
}

items_of(cat)
{
	list = [];
	for(i = 0; i < level.btd_cos.size; i++)
	{
		if(level.btd_cos[i].cat == cat)
			list[list.size] = level.btd_cos[i];
	}
	return list;
}

find_item(cat, id)
{
	if(id == "")
		return undefined;
	for(i = 0; i < level.btd_cos.size; i++)
	{
		if(level.btd_cos[i].cat == cat && level.btd_cos[i].id == id)
			return level.btd_cos[i];
	}
	return undefined;
}

//================================================================================================
// Owned and equipped
//================================================================================================

// Short category name for messages ("Title: Slayer"), used by the trade menu.
cat_name(cat)
{
	if(cat == "name")
		return "Name";
	if(cat == "title")
		return "Title";
	if(cat == "trail")
		return "Trail";
	return "Skin";
}

is_owned(item)
{
	owned = strTok(self get_str("cos_owned"), ",");
	for(i = 0; i < owned.size; i++)
	{
		if(owned[i] == item.cat + ":" + item.id)
			return true;
	}
	return false;
}

equipped_id(cat)
{
	return self get_str("cos_" + cat);
}

is_equipped(item)
{
	return (self equipped_id(item.cat) == item.id);
}

// Called by the lobby and game servers when the player connects.
player_init()
{
	self endon("disconnect");

	if(!isDefined(self.btd_data))
		return;

	self thread trail_loop();
	self thread spawn_loop();
}

// The player's name with the equipped colour and title, for messages the mod prints.
display_name(player)
{
	if(!isDefined(player) || !isDefined(player.btd_data) || !isDefined(level.btd_cos))
		return player.name;

	name = player.name;
	color = find_item("name", player equipped_id("name"));
	if(isDefined(color))
	{
		if(color.value == "rainbow")
			name = rainbow(player.name);
		else
			name = color.value + player.name;
	}

	title = find_item("title", player equipped_id("title"));
	if(isDefined(title))
		name = "^7[^3" + title.value + "^7] " + name;
	else if(player btd_lobby\_prestige_items::dawn_bearer())
		name = "^7[^3Dawn Bearer^7] " + name;	// Prestige 10 reward

	return name + "^7";
}

rainbow(text)
{
	codes = "123564";
	out = "";
	n = 0;
	for(i = 0; i < text.size; i++)
	{
		c = text[i];
		if(c == "^")	// the player's own colour codes would break the pattern
			continue;
		out = out + "^" + codes[n % codes.size] + c;
		n++;
	}
	return out;
}

//================================================================================================
// In the world
//================================================================================================

// Announces the player's title and name colour in chat the first time they spawn.
spawn_loop()
{
	self endon("disconnect");

	self waittill("spawned_player");
	wait 1;
	if(isDefined(find_item("title", self equipped_id("title"))) || isDefined(find_item("name", self equipped_id("name"))))
		iPrintLn(display_name(self) + " ^7is here");
}

// While the player walks, plays the equipped trail effect at their feet every 0.25 s.
trail_loop()
{
	self endon("disconnect");

	last = (0, 0, 0);
	while(1)
	{
		wait 0.25;
		if(!isAlive(self))
			continue;

		item = find_item("trail", self equipped_id("trail"));
		if(!isDefined(item) || !isDefined(level.btd_cos_fx[item.value]))
		{
			last = self.origin;
			continue;
		}

		if(distance(self.origin, last) > 30)
			btd_lobby\_common::fx_pulse(level.btd_cos_fx[item.value], self.origin + (0, 0, 4));
		last = self.origin;
	}
}

// Applies the equipped skin. Called first thing by _classes.gsc apply_model(), which _teams.gsc
// playerModelForWeapon() runs; returns true when a skin was applied so the stock model code skips its own.
apply_skin()
{
	if(!isDefined(self.btd_data) || !isDefined(level.btd_cos))
		return false;

	item = find_item("skin", self equipped_id("skin"));
	if(!isDefined(item))
		return false;

	self detachAll();
	self setModel(item.value);
	self attach(item.head, "", true);
	self setViewModel(item.hands);
	return true;
}

//================================================================================================
// Menu (the btd_shop_items menu, driven from the upgrade bench)
//================================================================================================

open_menu()
{
	self.btd_shop_cat = "cosmetic";
	self.btd_cos_cat = "";
	self.btd_cos_page = 0;
	self show_page();
}

cos_info()
{
	return "Level " + self btd_lobby\_progress::get_level() + "    Currency " + btd_lobby\_progress::format_currency(self btd_lobby\_progress::get_currency());
}

// Without a category: the four categories. With one: its items, 8 to a page.
show_page()
{
	page_size = 8;
	self.btd_cos_slots = [];
	title = "Cosmetics";
	pages = 1;

	if(self.btd_cos_cat == "")
	{
		for(i = 0; i < page_size; i++)
		{
			text = "";
			if(i < level.btd_cos_cats.size)
			{
				self.btd_cos_slots[i] = level.btd_cos_cats[i];
				text = level.btd_cos_cat_title[level.btd_cos_cats[i]];
				count = items_of(level.btd_cos_cats[i]);
				if(count.size == 0)
					text = "^8" + text + "  (coming soon)";
			}
			self setClientDvar("ui_btd_shop" + i, text);
		}
	}
	else
	{
		list = items_of(self.btd_cos_cat);
		pages = int((list.size + page_size - 1) / page_size);
		if(pages < 1)
			pages = 1;
		if(self.btd_cos_page >= pages)
			self.btd_cos_page = pages - 1;
		if(self.btd_cos_page < 0)
			self.btd_cos_page = 0;

		lvl = self btd_lobby\_progress::get_level();
		for(i = 0; i < page_size; i++)
		{
			index = self.btd_cos_page * page_size + i;
			text = "";
			if(index < list.size)
			{
				item = list[index];
				self.btd_cos_slots[i] = item;
				if(self is_equipped(item))
					text = "^3" + item.name + "  ^7(equipped)";
				else if(self is_owned(item))
					text = item.name + "  ^2OWNED";
				else if(lvl >= item.unlock)
					text = item.name + "  ^2" + btd_lobby\_progress::format_currency(item.price);
				else
					text = "^1" + item.name + "  ^1(Level " + item.unlock + ")";
			}
			self setClientDvar("ui_btd_shop" + i, text);
		}
		title = "Cosmetics: " + level.btd_cos_cat_title[self.btd_cos_cat];
		if(pages > 1)
			title = title + "  " + (self.btd_cos_page + 1) + "/" + pages;
	}

	self setClientDvar("ui_btd_shop_title", title);
	self setClientDvar("ui_btd_shop_info", self cos_info());
	self setClientDvar("ui_btd_shop_prev", (self.btd_cos_page > 0));
	self setClientDvar("ui_btd_shop_next", (self.btd_cos_cat != "" && self.btd_cos_page < pages - 1));
	self openMenu(game["menu_btd_shop_items"]);
}

// Responses of btd_shop_items while self.btd_shop_cat is "cosmetic" (called from _shop.gsc).
on_response(response)
{
	if(response == "next")
	{
		self.btd_cos_page++;
		self show_page();
	}
	else if(response == "prev")
	{
		self.btd_cos_page--;
		self show_page();
	}
	else if(response == "back")
	{
		self closeMenu();
		if(self.btd_cos_cat != "")
		{
			self.btd_cos_cat = "";
			self.btd_cos_page = 0;
			self show_page();
		}
		else
		{
			self.btd_shop_cat = "";
			self btd_lobby\_lobby::open_upgrade_menu();
		}
	}
	else if(response.size > 4 && getSubStr(response, 0, 4) == "item")
	{
		slot = int(getSubStr(response, 4));
		if(!isDefined(self.btd_cos_slots) || !isDefined(self.btd_cos_slots[slot]))
			return;

		if(self.btd_cos_cat == "")
		{
			cat = self.btd_cos_slots[slot];
			count = items_of(cat);
			if(count.size == 0)
			{
				self iPrintLn("^3" + level.btd_cos_cat_title[cat] + " ^7are coming soon");
				return;
			}
			self.btd_cos_cat = cat;
			self.btd_cos_page = 0;
			self show_page();
			return;
		}

		self pick(self.btd_cos_slots[slot]);
		self show_page();
	}
}

// Click on an item: take it off when equipped, equip when owned, buy and equip otherwise.
pick(item)
{
	if(!isDefined(self.btd_data) || !self.btd_persist)
	{
		self iPrintLnBold("^1Your GUID is missing, cosmetics can't be saved.");
		return;
	}

	key = "cos_" + item.cat;

	if(self is_equipped(item))
	{
		self set_value(key, "");
		self save_player();
		self iPrintLn("Took off ^3" + item.name);
		self refresh_skin(item);
		return;
	}

	if(!self is_owned(item))
	{
		if(self btd_lobby\_progress::get_level() < item.unlock)
		{
			self iPrintLnBold("^1" + item.name + " ^7unlocks at level ^3" + item.unlock);
			self playLocalSound("error_btd");
			return;
		}
		if(self btd_lobby\_progress::get_currency() < item.price)
		{
			self iPrintLnBold("^1Not enough currency. ^7" + item.name + " costs " + btd_lobby\_progress::format_currency(item.price));
			self playLocalSound("error_btd");
			return;
		}

		// Owned and equipped in the same save as the payment; rolled back when saving fails.
		old_owned = self get_str("cos_owned");
		old_equipped = self get_str(key);
		owned = old_owned;
		if(owned != "")
			owned = owned + ",";
		self set_value("cos_owned", owned + item.cat + ":" + item.id);
		self set_value(key, item.id);
		if(!self btd_lobby\_progress::spend_currency(item.price))
		{
			self set_value("cos_owned", old_owned);
			self set_value(key, old_equipped);
			self iPrintLnBold("^1Saving failed, nothing was bought.");
			self playLocalSound("error_btd");
			return;
		}

		self playLocalSound("kaching");
		self iPrintLn("Bought ^3" + item.name + " ^7for " + btd_lobby\_progress::format_currency(item.price) + " currency");
		self refresh_skin(item);
		return;
	}

	self set_value(key, item.id);
	self save_player();
	self iPrintLn("Equipped ^3" + item.name);
	self refresh_skin(item);
}

// A new skin shows at the next spawn; the model is not swapped on a live player.
refresh_skin(item)
{
	if(item.cat == "skin")
		self iPrintLn("The skin shows from your next spawn");
}
