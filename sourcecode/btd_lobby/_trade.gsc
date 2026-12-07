//================================================================================================
// File Name  : _trade.gsc
// File Info  : Player to player trading in the safe zone. Two players on the SAME safe zone server
//              swap currency, weapons and cosmetics. Open it at the trader: Trade.
//
//              What can be traded
//                currency          any amount up to btd_trade_max_currency per trade
//                weapons           unlocked ("owned") shop weapons that are not bound
//                cosmetics         owned name colours, titles, trails and skins
//              What can not be traded (bound): class weapons, anything listed in btd_trade_bound or in
//              the player's own "bound" key, and everything that is not an item: XP, levels, prestige,
//              upgrades, prestige items (Hoverboard etc.), the class. The receiver must meet the level
//              that unlocks the item, and can't be handed something already owned.
//
//              How it works (no new menu, no new config string, no HUD)
//                1. A picks B in the trader's Trade list. B gets a request (opens on B's screen).
//                2. Both edit their offer (currency steps, weapons, cosmetics) and see the other's.
//                3. Each side Confirms. Confirming locks that offer. Any change by either side, or an
//                   offer that changed less than btd_trade_confirm_delay seconds ago, clears both
//                   confirmations, so nobody can swap the offer under a confirm.
//                4. When both have confirmed the server re-checks everything and commits.
//
//              The commit (execute) is atomic from the game's point of view: the offers are only
//              notes in memory until then (no escrow), so a disconnect, a leave or a cancel before the
//              commit changes nothing and there is nothing to roll back. The commit itself has no
//              wait() in it, so nothing can run in between. Both player files are written by one
//              function; to survive a crash or a full disk between the two writes there is a journal:
//                btd_data/trades/pend_<key>.txt  one per player, written before any player file
//                    is touched (id, peer, what leaves and what arrives). A player whose file does not
//                    yet carry trade_last >= id gets the trade applied when the file is next loaded
//                    (recover(), called from _common::load_player), only if the peer's journal for the
//                    same id exists too. trade_last in the player file is the "already applied" mark.
//                btd_data/trades/audit.log       one line per trade, refusal and recovery
//
//              Several safe zone servers share the player files. A player is on one server at a time
//              and only that server writes the file; trading is only offered between players on this
//              server, so two servers never write the same pair of files for a trade. As a second
//              guard the commit compares the tracked keys in memory with the file on disk and cancels
//              when they differ (something else wrote the file, for example the same GUID on two zones).
//
// Dvars (btd_lobby.cfg): btd_trade, btd_trade_min_level, btd_trade_max_currency, btd_trade_max_items,
//        btd_trade_max_value, btd_trade_daily, btd_trade_cooldown, btd_trade_confirm_delay,
//        btd_trade_bound
//
// Player file keys: trade_last (id of the last trade applied), trade_day, trade_out (value given away
// today), bound (comma list of "w:<weapon>" / "c:<cat>:<id>" that can't be traded)
//================================================================================================

#include btd_general\_dvardef;
#include btd_lobby\_common;

setup()
{
	level.btd_trade = createdvar("btd_trade", 1, 0, 1, "int");
	level.btd_trade_min_level = createdvar("btd_trade_min_level", 10, 1, 1000, "int");
	level.btd_trade_max_currency = createdvar("btd_trade_max_currency", 50000, 0, 100000000, "int");
	level.btd_trade_max_items = createdvar("btd_trade_max_items", 6, 0, 7, "int");	// the menu has 8 rows
	level.btd_trade_max_value = createdvar("btd_trade_max_value", 150000, 1, 1000000000, "int");
	level.btd_trade_daily = createdvar("btd_trade_daily", 500000, 1, 1000000000, "int");
	level.btd_trade_cooldown = createdvar("btd_trade_cooldown", 20, 0, 3600, "int");
	level.btd_trade_confirm_delay = createdvar("btd_trade_confirm_delay", 3, 0, 30, "int");
	level.btd_trade_bound = createdvar("btd_trade_bound", "", 0, 0, "string");
	level.btd_trade_request_time = 30;	// seconds a request stays open

	// Fields tracked by the commit: compared with the disk and changed by a trade.
	level.btd_trade_keys = [];
	level.btd_trade_keys[0] = "currency";
	level.btd_trade_keys[1] = "owned";
	level.btd_trade_keys[2] = "cos_owned";
	level.btd_trade_keys[3] = "ld_main";
	level.btd_trade_keys[4] = "ld_main2";
	level.btd_trade_keys[5] = "ld_pistol";
	level.btd_trade_keys[6] = "cos_name";
	level.btd_trade_keys[7] = "cos_title";
	level.btd_trade_keys[8] = "cos_trail";
	level.btd_trade_keys[9] = "cos_skin";
	level.btd_trade_keys[10] = "trade_last";
}

// Threaded per player by _lobby::playerConnected.
player_init()
{
	// No endon("disconnect"): the cleanup below runs when the player leaves.
	if(!isDefined(level.btd_trade) || !level.btd_trade || !isDefined(self.btd_data))
	{
		self setClientDvar("ui_btd_trade", "0");
		return;
	}

	self.btd_tr = undefined;
	self.btd_tr_view = "partners";
	self.btd_tr_page = 0;
	self.btd_tr_off = false;
	self.btd_tr_ignore = [];
	self setClientDvar("ui_btd_trade", "1");	// shows the Trade button in the trader menu

	name = self.name;
	self waittill("disconnect");
	self leave_cleanup(name);
}

//================================================================================================
// Rules
//================================================================================================

// "" when this player may trade, else why not.
block_reason(skip_cooldown, skip_journal)
{
	if(!isDefined(level.btd_trade) || !level.btd_trade)
		return "Trading is off on this server";
	if(!btd_lobby\_common::is_lobby())
		return "Trading works in the safe zone only";
	if(!isDefined(self.btd_data) || !isDefined(self.btd_persist) || !self.btd_persist)
		return "Your GUID is missing, a trade could not be saved";
	if(!self btd_lobby\_progress::has_levels())
		return "This server has no levels";
	if(self btd_lobby\_progress::get_level() < level.btd_trade_min_level)
		return "Trading needs level " + level.btd_trade_min_level;
	if(self get_str("ticket_server") != "")
		return "You are on your way to a match";
	if((!isDefined(skip_journal) || !skip_journal) && self has_pending_journal())
		return "Your last trade is still being finished, try again in a minute";
	if((!isDefined(skip_cooldown) || !skip_cooldown) && isDefined(self.btd_trade_last) && getTime() < self.btd_trade_last + level.btd_trade_cooldown * 1000)
		return "Wait a few seconds before your next trade";
	return "";
}

is_bound(token, who)
{
	if(isSubStr(" " + level.btd_trade_bound + " ", " " + token + " "))
		return true;
	return list_has(who get_str("bound"), token);
}

// "" when this weapon (a _weapon_table struct) may go from giver (self) to receiver, else why not.
weapon_block(w, receiver)
{
	if(isDefined(w.class) && w.class != "")
		return "class weapon";
	if(is_bound("w:" + w.weapon, self))
		return "bound";
	if(receiver btd_menus\buy_menu\_shop::is_owned(w.weapon))
		return "they have it";
	if(receiver btd_lobby\_progress::get_level() < w.unlock)
		return "they need level " + w.unlock;
	return "";
}

cosmetic_block(item, receiver)
{
	if(is_bound("c:" + item.cat + ":" + item.id, self))
		return "bound";
	if(receiver btd_lobby\_cosmetics::is_owned(item))
		return "they have it";
	if(receiver btd_lobby\_progress::get_level() < item.unlock)
		return "they need level " + item.unlock;
	return "";
}

today()
{
	return int(getRealTime() / 86400);
}

given_today()
{
	if(self get_int("trade_day") != today())
		return 0;
	return self get_int("trade_out");
}

// Currency plus the shop price of the items: what a side gives, in currency.
offer_value(off)
{
	value = off.cur;
	for(i = 0; i < off.w.size; i++)
	{
		w = btd_menus\buy_menu\_shop::find_weapon(off.w[i]);
		if(isDefined(w))
			value += w.price;
	}
	for(i = 0; i < off.c.size; i++)
	{
		item = find_cosmetic(off.c[i]);
		if(isDefined(item))
			value += item.price;
	}
	return value;
}

item_count(off)
{
	return off.w.size + off.c.size;
}

find_cosmetic(token)
{
	sep = find_char(token, ":");
	if(sep < 1)
		return undefined;
	return btd_lobby\_cosmetics::find_item(getSubStr(token, 0, sep), getSubStr(token, sep + 1));
}

cosmetic_name(token)
{
	item = find_cosmetic(token);
	if(!isDefined(item))
		return token;
	return btd_lobby\_cosmetics::cat_name(item.cat) + ": " + item.name + "^7";
}

weapon_name(weapon)
{
	w = btd_menus\buy_menu\_shop::find_weapon(weapon);
	if(!isDefined(w))
		return weapon;
	return w.name;
}

describe(off)
{
	parts = [];
	if(off.cur > 0)
		parts[parts.size] = btd_lobby\_progress::format_currency(off.cur) + " currency";
	for(i = 0; i < off.w.size; i++)
		parts[parts.size] = weapon_name(off.w[i]);
	for(i = 0; i < off.c.size; i++)
		parts[parts.size] = cosmetic_name(off.c[i]);
	if(parts.size == 0)
		return "nothing";
	out = parts[0];
	for(i = 1; i < parts.size; i++)
		out = out + ", " + parts[i];
	return out;
}

brief(off)
{
	text = "";
	if(off.cur > 0)
		text = btd_lobby\_progress::format_currency(off.cur) + "c";
	n = item_count(off);
	if(n > 0)
	{
		if(text != "")
			text = text + " + ";
		if(n == 1)
			text = text + "1 item";
		else
			text = text + n + " items";
	}
	if(text == "")
		text = "nothing";
	return text;
}

// "" when the whole trade is allowed right now, else why not. Checked at every step and again
// right before the commit.
validate(t)
{
	for(s = 0; s < 2; s++)
	{
		g = t.p[s];
		r = t.p[1 - s];
		off = t.off[s];

		if(!isDefined(g) || !isDefined(r))
			return "The other player left";
		reason = g block_reason(true);
		if(reason != "")
			return g.name + "^7: " + reason;

		if(off.cur > level.btd_trade_max_currency)
			return "At most " + btd_lobby\_progress::format_currency(level.btd_trade_max_currency) + " currency per trade";
		if(g btd_lobby\_progress::get_currency() < off.cur)
			return g.name + "^7 does not have that much currency";
		if(item_count(off) > level.btd_trade_max_items)
			return "At most " + level.btd_trade_max_items + " items per side";

		for(i = 0; i < off.w.size; i++)
		{
			w = btd_menus\buy_menu\_shop::find_weapon(off.w[i]);
			if(!isDefined(w) || !g btd_menus\buy_menu\_shop::is_owned(off.w[i]))
				return g.name + "^7 no longer has the " + weapon_name(off.w[i]);
			why = g weapon_block(w, r);
			if(why != "")
				return weapon_name(off.w[i]) + ": " + why;
		}
		for(i = 0; i < off.c.size; i++)
		{
			item = find_cosmetic(off.c[i]);
			if(!isDefined(item) || !g btd_lobby\_cosmetics::is_owned(item))
				return g.name + "^7 no longer has " + cosmetic_name(off.c[i]);
			why = g cosmetic_block(item, r);
			if(why != "")
				return cosmetic_name(off.c[i]) + ": " + why;
		}

		value = offer_value(off);
		if(value > level.btd_trade_max_value)
			return "One side may give at most " + btd_lobby\_progress::format_currency(level.btd_trade_max_value) + " in value (currency and item prices)";
		if(g given_today() + value > level.btd_trade_daily)
			return g.name + "^7 reached the daily trading limit";
	}
	return "";
}

//================================================================================================
// Journal and audit log
//================================================================================================

pend_path(key)
{
	return level.btd_data_dir + "/trades/pend_" + key + ".txt";
}

has_pending_journal()
{
	if(!isDefined(self.btd_key) || !FS_TestFile(pend_path(self.btd_key)))
		return false;
	j = read_kv_file(pend_path(self.btd_key));
	return (isDefined(j) && isDefined(j["state"]) && j["state"] == "pending");
}

// Journal of one side: everything the commit changes for this player.
write_pend(key, peer, id, ops, state)
{
	data = [];
	data["id"] = "" + id;
	data["state"] = state;
	data["peer"] = peer;
	data["cur"] = "" + ops.cur;
	data["wout"] = ops.wout;
	data["win"] = ops.win;
	data["cout"] = ops.cout;
	data["cin"] = ops.cin;
	return write_kv_file(pend_path(key), data);
}

mark_pend(key, j, state)
{
	j["state"] = state;
	write_kv_file(pend_path(key), j);
}

audit(text)
{
	logPrint("BTD trade: " + text + "\n");
	if(!isDefined(level.btd_data_dir))
		return;
	f = FS_FOpen(level.btd_data_dir + "/trades/audit.log", "append");
	if(!isDefined(f) || f <= 0)
		return;
	FS_WriteLine(f, getRealTime() + " " + text);
	FS_FClose(f);
}

// Called from _common::load_player when the file exists: finishes a trade whose commit was cut
// short (crash or failed write) after the journal was written.
recover()
{
	if(!isDefined(self.btd_key) || !FS_TestFile(pend_path(self.btd_key)))
		return;
	j = read_kv_file(pend_path(self.btd_key));
	if(!isDefined(j) || !isDefined(j["state"]) || j["state"] != "pending")
		return;

	id = to_int(j["id"]);
	if(self get_int("trade_last") >= id)
	{
		mark_pend(self.btd_key, j, "done");	// was applied, only the mark is missing
		return;
	}

	pj = undefined;
	if(isDefined(j["peer"]))
		pj = read_kv_file(pend_path(j["peer"]));
	if(!isDefined(pj) || to_int(pj["id"]) != id || !isDefined(pj["peer"]) || pj["peer"] != self.btd_key || (isDefined(pj["state"]) && pj["state"] == "aborted"))
	{
		audit("recover skipped id=" + id + " key=" + self.btd_key + " (the other journal is missing, nothing was applied)");
		mark_pend(self.btd_key, j, "aborted");
		return;
	}

	ops = spawnStruct();
	ops.cur = to_int(j["cur"]);
	ops.wout = j["wout"];
	ops.win = j["win"];
	ops.cout = j["cout"];
	ops.cin = j["cin"];
	self apply_ops(ops);
	self set_value("trade_last", id);
	if(self save_player())
	{
		mark_pend(self.btd_key, j, "done");
		audit("recovered id=" + id + " key=" + self.btd_key);
	}
	else
		audit("recover FAILED to save id=" + id + " key=" + self.btd_key + ", will retry at the next connect");
}

//================================================================================================
// Changing a player's data (in memory; the caller saves)
//================================================================================================

list_has(list, item)
{
	tok = strTok(list, ",");
	for(i = 0; i < tok.size; i++)
	{
		if(tok[i] == item)
			return true;
	}
	return false;
}

list_add(list, item)
{
	if(list_has(list, item))
		return list;
	if(list == "")
		return item;
	return list + "," + item;
}

list_remove(list, item)
{
	out = "";
	tok = strTok(list, ",");
	for(i = 0; i < tok.size; i++)
	{
		if(tok[i] == item || tok[i] == "")
			continue;
		if(out != "")
			out = out + ",";
		out = out + tok[i];
	}
	return out;
}

csv_join(arr)
{
	out = "";
	for(i = 0; i < arr.size; i++)
	{
		if(out != "")
			out = out + ",";
		out = out + arr[i];
	}
	return out;
}

// ops: cur (signed), wout/win (weapons leaving/arriving), cout/cin (cosmetics "cat:id"), comma lists.
apply_ops(ops)
{
	cur = self get_int("currency") + ops.cur;
	if(cur < 0)
		cur = 0;
	self set_value("currency", cur);

	tok = strTok(ops.wout, ",");
	for(i = 0; i < tok.size; i++)
	{
		if(tok[i] == "")
			continue;
		self set_value("owned", list_remove(self get_str("owned"), tok[i]));
		if(self get_str("ld_main") == tok[i])
			self set_value("ld_main", "");
		if(self get_str("ld_main2") == tok[i])
			self set_value("ld_main2", "");
		if(self get_str("ld_pistol") == tok[i])
			self set_value("ld_pistol", "");
	}
	tok = strTok(ops.win, ",");
	for(i = 0; i < tok.size; i++)
	{
		if(tok[i] != "")
			self set_value("owned", list_add(self get_str("owned"), tok[i]));
	}

	tok = strTok(ops.cout, ",");
	for(i = 0; i < tok.size; i++)
	{
		sep = find_char(tok[i], ":");
		if(tok[i] == "" || sep < 1)
			continue;
		self set_value("cos_owned", list_remove(self get_str("cos_owned"), tok[i]));
		cat = getSubStr(tok[i], 0, sep);
		if(self get_str("cos_" + cat) == getSubStr(tok[i], sep + 1))
			self set_value("cos_" + cat, "");
	}
	tok = strTok(ops.cin, ",");
	for(i = 0; i < tok.size; i++)
	{
		if(tok[i] != "")
			self set_value("cos_owned", list_add(self get_str("cos_owned"), tok[i]));
	}
}

// What side s of the trade changes for its player.
make_ops(t, s)
{
	mine = t.off[s];
	theirs = t.off[1 - s];
	ops = spawnStruct();
	ops.cur = theirs.cur - mine.cur;
	ops.wout = csv_join(mine.w);
	ops.win = csv_join(theirs.w);
	ops.cout = csv_join(mine.c);
	ops.cin = csv_join(theirs.c);
	return ops;
}

// True when the tracked fields in memory still match the file (nobody else wrote it).
disk_matches()
{
	if(!FS_TestFile(player_path(self.btd_key)))
		return true;	// nothing saved yet: nobody else can have changed it
	disk = read_kv_file(player_path(self.btd_key));
	if(!isDefined(disk))
		return false;

	for(i = 0; i < level.btd_trade_keys.size; i++)
	{
		k = level.btd_trade_keys[i];
		if(k == "currency" && isDefined(self.btd_currency_dirty))
			continue;	// earned since the last save, saved with the trade
		have = self get_str(k);
		stored = "";
		if(isDefined(disk[k]))
			stored = disk[k];
		if(have != stored)
			return false;
	}
	return true;
}

//================================================================================================
// Trade session
//================================================================================================

new_offer()
{
	off = spawnStruct();
	off.cur = 0;
	off.w = [];
	off.c = [];
	return off;
}

side()
{
	if(self == self.btd_tr.p[0])
		return 0;
	return 1;
}

partner()
{
	s = self side();
	return self.btd_tr.p[1 - s];
}

// Any change to an offer: clears both confirmations and starts the confirm delay again.
changed(t)
{
	t.conf[0] = false;
	t.conf[1] = false;
	t.changed = getTime();
	t.stamp = t.stamp + 1;
	thread delayed_redraw(t, t.stamp);
}

delayed_redraw(t, stamp)
{
	wait level.btd_trade_confirm_delay + 0.2;
	if(t.over || t.stamp != stamp)
		return;
	for(s = 0; s < 2; s++)
	{
		p = t.p[s];
		if(isDefined(p))
			p draw();
	}
}

// Both leave the trade, nothing changed. who: the player who caused it (gets a fresh menu), or undefined.
end_trade(t, message, who)
{
	if(t.over)
		return;
	t.over = true;

	for(s = 0; s < 2; s++)
	{
		p = t.p[s];
		if(!isDefined(p))
			continue;
		p.btd_tr = undefined;
		p.btd_tr_view = "partners";
		p.btd_tr_page = 0;
		if(isDefined(message))
			p iPrintLnBold(message);
		if(isDefined(who) && p == who)
			p show();
		else
			p draw();
	}
	if(isDefined(message))
		audit("cancelled id=" + t.id + " " + t.name[0] + " / " + t.name[1] + ": " + message);
}

leave_cleanup(name)
{
	if(isDefined(self.btd_tr))
	{
		t = self.btd_tr;
		for(s = 0; s < 2; s++)
		{
			if(t.p[s] == self)
				t.p[s] = undefined;
		}
		end_trade(t, "^1" + name + " ^7left, the trade was cancelled. Nothing changed.", undefined);
	}
	if(isDefined(self.btd_tr_req_to))
	{
		b = self.btd_tr_req_to;
		b.btd_tr_req_from = undefined;
		b iPrintLn(name + "^7 left, the trade request is gone");
		b draw();
	}
	if(isDefined(self.btd_tr_req_from))
	{
		a = self.btd_tr_req_from;
		a.btd_tr_req_to = undefined;
		a iPrintLn(name + "^7 left, the trade request is gone");
		a draw();
	}
}

//================================================================================================
// Requests
//================================================================================================

request(target)
{
	if(!isDefined(target) || !isPlayer(target) || target == self || !isDefined(target.btd_data))
		return;

	reason = self block_reason(false);
	if(reason != "")
	{
		self iPrintLnBold("^1" + reason);
		return;
	}
	if(isDefined(self.btd_tr) || isDefined(self.btd_tr_req_to) || isDefined(self.btd_tr_req_from))
	{
		self iPrintLnBold("^1Finish or cancel your current trade first");
		return;
	}

	reason = target block_reason(false);
	if(reason != "" || target.btd_tr_off || isDefined(target.btd_tr) || isDefined(target.btd_tr_req_to) || isDefined(target.btd_tr_req_from))
	{
		self iPrintLnBold("^1" + target.name + " ^7can't trade right now");
		return;
	}
	if(isDefined(target.btd_tr_ignore[self.btd_key]) && getTime() < target.btd_tr_ignore[self.btd_key])
	{
		self iPrintLnBold("^1" + target.name + " ^7can't trade right now");
		return;
	}
	if(isDefined(target.btd_tr_req_lock) && getTime() < target.btd_tr_req_lock)
	{
		self iPrintLnBold("^1" + target.name + " ^7just got a request, try again in a moment");
		return;
	}

	target.btd_tr_req_lock = getTime() + 15000;	// no flood of pop-ups, whoever asks
	self.btd_tr_req_to = target;
	self.btd_tr_req_stamp = getTime();
	target.btd_tr_req_from = self;
	self iPrintLn("Trade request sent to ^3" + target.name);
	target iPrintLnBold("^3" + self.name + " ^7wants to trade");
	target playLocalSound("mouse_click");

	self.btd_tr_view = "waiting";
	self show();
	target.btd_shop_cat = "trade";
	target.btd_tr_view = "incoming";
	target show();
	thread request_timeout(self, target, self.btd_tr_req_stamp);
}

request_timeout(a, b, stamp)
{
	wait level.btd_trade_request_time;
	if(isDefined(a) && isDefined(b) && isDefined(a.btd_tr_req_to) && a.btd_tr_req_to == b && a.btd_tr_req_stamp == stamp && !isDefined(a.btd_tr))
	{
		clear_request(a, b);
		a iPrintLn("The trade request to ^3" + b.name + " ^7ran out");
		b iPrintLn("The trade request from ^3" + a.name + " ^7ran out");
		a.btd_tr_view = "partners";
		b.btd_tr_view = "partners";
		a draw();
		b draw();
	}
}

clear_request(a, b)
{
	if(isDefined(a))
		a.btd_tr_req_to = undefined;
	if(isDefined(b))
		b.btd_tr_req_from = undefined;
}

accept()
{
	a = self.btd_tr_req_from;
	if(!isDefined(a) || !isDefined(a.btd_tr_req_to) || a.btd_tr_req_to != self)
	{
		self.btd_tr_req_from = undefined;
		self.btd_tr_view = "partners";
		self show();
		return;
	}
	clear_request(a, self);

	reason = self block_reason(false);
	if(reason == "")
		reason = a block_reason(false);
	if(reason != "" || isDefined(a.btd_tr) || isDefined(self.btd_tr))
	{
		if(reason == "")
			reason = "Not possible right now";
		a iPrintLnBold("^1" + reason);
		self iPrintLnBold("^1" + reason);
		a.btd_tr_view = "partners";
		self.btd_tr_view = "partners";
		a draw();
		self show();
		return;
	}

	t = spawnStruct();
	t.id = getRealTime();
	t.p = [];
	t.p[0] = a;
	t.p[1] = self;
	t.name = [];
	t.name[0] = a.name + "(" + a.btd_key + ")";
	t.name[1] = self.name + "(" + self.btd_key + ")";
	t.off = [];
	t.off[0] = new_offer();
	t.off[1] = new_offer();
	t.conf = [];
	t.conf[0] = false;
	t.conf[1] = false;
	t.changed = getTime();
	t.stamp = 0;
	t.over = false;
	a.btd_tr = t;
	self.btd_tr = t;
	a.btd_tr_view = "session";
	self.btd_tr_view = "session";
	a.btd_tr_page = 0;
	self.btd_tr_page = 0;
	a.btd_shop_cat = "trade";
	self.btd_shop_cat = "trade";

	a iPrintLn("Trading with ^3" + self.name + "^7. Nothing changes until both of you confirm.");
	self iPrintLn("Trading with ^3" + a.name + "^7. Nothing changes until both of you confirm.");
	a show();
	self show();
}

decline()
{
	a = self.btd_tr_req_from;
	self.btd_tr_req_from = undefined;
	self.btd_tr_view = "partners";
	if(isDefined(a))
	{
		a.btd_tr_req_to = undefined;
		a iPrintLnBold("^1" + self.name + " ^7declined the trade");
		self.btd_tr_ignore[a.btd_key] = getTime() + 120000;	// no new request from them for 2 minutes
		a.btd_tr_view = "partners";
		a draw();
	}
	self show();
}

cancel_request()
{
	b = self.btd_tr_req_to;
	self.btd_tr_req_to = undefined;
	self.btd_tr_view = "partners";
	if(isDefined(b))
	{
		b.btd_tr_req_from = undefined;
		b.btd_tr_view = "partners";
		b iPrintLn(self.name + " ^7cancelled the trade request");
		b draw();
	}
	self show();
}

//================================================================================================
// Offers
//================================================================================================

add_currency(amount)
{
	t = self.btd_tr;
	s = self side();
	off = t.off[s];
	other = self partner();

	want = off.cur + amount;
	if(amount < 0)
		want = 0;
	if(want > level.btd_trade_max_currency)
		want = level.btd_trade_max_currency;
	have = self btd_lobby\_progress::get_currency();
	if(want > have)
		want = have;
	if(want == off.cur)
	{
		if(amount > 0)
			self iPrintLn("^1No more currency can be offered (you have " + btd_lobby\_progress::format_currency(have) + ", limit " + btd_lobby\_progress::format_currency(level.btd_trade_max_currency) + ")");
		return;
	}
	old = off.cur;
	off.cur = want;
	if(offer_value(off) > level.btd_trade_max_value || self given_today() + offer_value(off) > level.btd_trade_daily)
	{
		off.cur = old;
		self iPrintLn("^1That is over the trade value limit");
		return;
	}
	self offer_changed();
}

toggle_weapon(weapon)
{
	t = self.btd_tr;
	s = self side();
	off = t.off[s];
	w = btd_menus\buy_menu\_shop::find_weapon(weapon);
	if(!isDefined(w))
		return;

	if(list_has(csv_join(off.w), weapon))
	{
		keep = [];
		for(i = 0; i < off.w.size; i++)
		{
			if(off.w[i] != weapon)
				keep[keep.size] = off.w[i];
		}
		off.w = keep;
		self offer_changed();
		return;
	}

	other = self partner();
	why = self weapon_block(w, other);
	if(why != "")
	{
		self iPrintLn("^1" + w.name + ": " + why);
		return;
	}
	if(item_count(off) >= level.btd_trade_max_items)
	{
		self iPrintLn("^1At most " + level.btd_trade_max_items + " items per side");
		return;
	}
	off.w[off.w.size] = weapon;
	if(offer_value(off) > level.btd_trade_max_value || self given_today() + offer_value(off) > level.btd_trade_daily)
	{
		keep = [];
		for(i = 0; i < off.w.size - 1; i++)
			keep[keep.size] = off.w[i];
		off.w = keep;
		self iPrintLn("^1That is over the trade value limit");
		return;
	}
	self offer_changed();
}

toggle_cosmetic(token)
{
	t = self.btd_tr;
	s = self side();
	off = t.off[s];
	item = find_cosmetic(token);
	if(!isDefined(item))
		return;

	if(list_has(csv_join(off.c), token))
	{
		keep = [];
		for(i = 0; i < off.c.size; i++)
		{
			if(off.c[i] != token)
				keep[keep.size] = off.c[i];
		}
		off.c = keep;
		self offer_changed();
		return;
	}

	other = self partner();
	why = self cosmetic_block(item, other);
	if(why != "")
	{
		self iPrintLn("^1" + item.name + "^1: " + why);
		return;
	}
	if(item_count(off) >= level.btd_trade_max_items)
	{
		self iPrintLn("^1At most " + level.btd_trade_max_items + " items per side");
		return;
	}
	off.c[off.c.size] = token;
	if(offer_value(off) > level.btd_trade_max_value || self given_today() + offer_value(off) > level.btd_trade_daily)
	{
		keep = [];
		for(i = 0; i < off.c.size - 1; i++)
			keep[keep.size] = off.c[i];
		off.c = keep;
		self iPrintLn("^1That is over the trade value limit");
		return;
	}
	self offer_changed();
}

offer_changed()
{
	t = self.btd_tr;
	other = self partner();
	had = (t.conf[0] || t.conf[1]);
	changed(t);
	if(had)
	{
		self iPrintLn("Offer changed: both confirmations were cleared");
		other iPrintLn("^3" + self.name + " ^7changed the offer: your confirmation was cleared. Check it again.");
	}
	else
		other iPrintLn("^3" + self.name + " ^7changed the offer");
	other draw();
}

confirm()
{
	t = self.btd_tr;
	s = self side();
	other = self partner();

	if(t.conf[s])
		return;
	if(t.off[0].cur == 0 && t.off[1].cur == 0 && item_count(t.off[0]) == 0 && item_count(t.off[1]) == 0)
	{
		self iPrintLn("^1Nothing is offered yet");
		return;
	}
	wait_ms = t.changed + level.btd_trade_confirm_delay * 1000 - getTime();
	if(wait_ms > 0)
	{
		self iPrintLnBold("^3The offer just changed. ^7Read it, then confirm in " + (int(wait_ms / 1000) + 1) + " s");
		return;
	}

	reason = validate(t);
	if(reason != "")
	{
		self iPrintLnBold("^1" + reason);
		return;
	}

	t.conf[s] = true;
	self iPrintLn("^2You confirm.  ^7You give: ^3" + describe(t.off[s]));
	self iPrintLn("^7You get: ^3" + describe(t.off[1 - s]));
	other iPrintLn("^3" + self.name + " ^7confirmed");

	if(t.conf[0] && t.conf[1])
	{
		execute(t);
		return;
	}
	other draw();
}

unconfirm()
{
	t = self.btd_tr;
	s = self side();
	if(!t.conf[s])
		return;
	t.conf[s] = false;
	self iPrintLn("Confirmation taken back");
	other = self partner();
	other iPrintLn("^3" + self.name + " ^7took the confirmation back");
	other draw();
}

//================================================================================================
// The commit
//================================================================================================

execute(t)
{
	a = t.p[0];
	b = t.p[1];

	reason = validate(t);
	if(reason == "")
	{
		if(!a disk_matches() || !b disk_matches())
			reason = "A player file changed behind the trade (another server?). Cancelled, nothing was traded.";
	}
	if(reason != "")
	{
		t.conf[0] = false;
		t.conf[1] = false;
		a iPrintLnBold("^1" + reason);
		b iPrintLnBold("^1" + reason);
		audit("refused id=" + t.id + " " + t.name[0] + " / " + t.name[1] + ": " + reason);
		a draw();
		b draw();
		return;
	}

	id = getRealTime();
	last = a get_int("trade_last");
	if(b get_int("trade_last") > last)
		last = b get_int("trade_last");
	if(id <= last)
		id = last + 1;

	ops_a = make_ops(t, 0);
	ops_b = make_ops(t, 1);
	value_a = offer_value(t.off[0]);
	value_b = offer_value(t.off[1]);
	out_a = a given_today() + value_a;	// read before trade_day changes
	out_b = b given_today() + value_b;

	// 1. Journal first. Nothing of the players has changed if this fails.
	ok = write_pend(a.btd_key, b.btd_key, id, ops_a, "pending");
	if(ok)
		ok = write_pend(b.btd_key, a.btd_key, id, ops_b, "pending");
	if(!ok)
	{
		write_pend(a.btd_key, b.btd_key, id, ops_a, "aborted");
		write_pend(b.btd_key, a.btd_key, id, ops_b, "aborted");
		t.conf[0] = false;
		t.conf[1] = false;
		a iPrintLnBold("^1The trade could not be recorded. Nothing was traded.");
		b iPrintLnBold("^1The trade could not be recorded. Nothing was traded.");
		audit("refused id=" + t.id + " " + t.name[0] + " / " + t.name[1] + ": journal not writable (does btd_data/trades exist?)");
		a draw();
		b draw();
		return;
	}

	// 2. Change both players in memory and write both files. No wait() from here to the end.
	desc_a = describe(t.off[0]);
	desc_b = describe(t.off[1]);
	a apply_ops(ops_a);
	b apply_ops(ops_b);
	a set_value("trade_last", id);
	b set_value("trade_last", id);
	a set_value("trade_out", out_a);
	b set_value("trade_out", out_b);
	a set_value("trade_day", today());
	b set_value("trade_day", today());
	saved_a = a save_player();
	saved_b = b save_player();

	t.over = true;
	a.btd_tr = undefined;
	b.btd_tr = undefined;
	a.btd_tr_view = "partners";
	b.btd_tr_view = "partners";
	a.btd_trade_last = getTime();
	b.btd_trade_last = getTime();

	audit("TRADE id=" + id + " " + t.name[0] + " gives [" + desc_a + "] value " + value_a + " | " + t.name[1] + " gives [" + desc_b + "] value " + value_b + " | saved " + saved_a + "/" + saved_b);

	if(saved_a && saved_b)
	{
		mark_pend(a.btd_key, read_kv_file(pend_path(a.btd_key)), "done");
		mark_pend(b.btd_key, read_kv_file(pend_path(b.btd_key)), "done");
	}
	else
	{
		// The journal stays "pending": the players keep what they got, the file is written as
		// soon as the disk allows, and a crash is finished at the next load (recover()).
		a thread save_retry(id);
		b thread save_retry(id);
		audit("save problem for trade id=" + id + ", retrying");
	}

	a after_trade(ops_a);
	b after_trade(ops_b);
}

save_retry(id)
{
	key = self.btd_key;
	self endon("disconnect");
	for(n = 0; n < 60; n++)
	{
		wait 5;
		if(self save_player())
		{
			j = read_kv_file(pend_path(key));
			if(isDefined(j))
				mark_pend(key, j, "done");
			audit("saved after retry id=" + id + " key=" + key);
			return;
		}
	}
	audit("could not save after trade id=" + id + " key=" + key + ", the journal stays pending");
}

// Messages, weapon in hand and menu dvars after a trade.
after_trade(ops)
{
	self playLocalSound("kaching");
	self iPrintLnBold("^2Trade complete");

	tok = strTok(ops.wout, ",");
	for(i = 0; i < tok.size; i++)
	{
		if(tok[i] != "" && isAlive(self) && self hasWeapon(tok[i]))
			self takeWeapon(tok[i]);
	}
	self btd_lobby\_lobby::update_upgrade_dvars();
	self draw();
	if(isDefined(self.btd_shop_cat) && self.btd_shop_cat == "trade")
		self show();
}

//================================================================================================
// Menu: the btd_shop_items menu (8 rows, Previous/Next, Back), text in ui_btd_shop0..7
//================================================================================================

// Trader menu button.
open()
{
	reason = self block_reason(true);
	if(reason != "")
	{
		self iPrintLnBold("^1" + reason);
		self playLocalSound("error_btd");
		return;
	}
	self.btd_shop_cat = "trade";
	self.btd_tr_page = 0;
	if(isDefined(self.btd_tr))
		self.btd_tr_view = "session";
	else if(isDefined(self.btd_tr_req_from))
		self.btd_tr_view = "incoming";
	else if(isDefined(self.btd_tr_req_to))
		self.btd_tr_view = "waiting";
	else
		self.btd_tr_view = "partners";
	self show();
}

show()
{
	self draw();
	self openMenu(game["menu_btd_shop_items"]);
}

slot(i, text, act, arg)
{
	self.btd_tr_txt[i] = text;
	s = spawnStruct();
	s.act = act;
	if(isDefined(arg))
		s.arg = arg;
	self.btd_tr_slots[i] = s;
}

// Rows of a paged list: returns the index of the first item on the page.
page_start(count, per)
{
	pages = int((count + per - 1) / per);
	if(pages < 1)
		pages = 1;
	if(self.btd_tr_page >= pages)
		self.btd_tr_page = pages - 1;
	if(self.btd_tr_page < 0)
		self.btd_tr_page = 0;
	self.btd_tr_pages = pages;
	return self.btd_tr_page * per;
}

draw()
{
	self.btd_tr_slots = [];
	self.btd_tr_txt = [];
	self.btd_tr_pages = 1;
	title = "Trade";
	info = "";
	view = self.btd_tr_view;
	t = self.btd_tr;
	if(!isDefined(view))
		view = "partners";

	if(isDefined(t) && (view == "partners" || view == "waiting" || view == "incoming"))
		view = "session";
	if(!isDefined(t) && (view == "session" || view == "edit" || view == "pick_w" || view == "pick_c" || view == "their"))
		view = "partners";
	if(view == "incoming" && !isDefined(self.btd_tr_req_from))
		view = "partners";
	if(view == "waiting" && !isDefined(self.btd_tr_req_to))
		view = "partners";
	self.btd_tr_view = view;

	if(view == "partners")
	{
		title = "Trade";
		info = "Safe zone players, level " + level.btd_trade_min_level + " and up";
		if(self.btd_tr_off)
			self slot(0, "Requests: ^1OFF ^7(click to turn on)", "toggle");
		else
			self slot(0, "Requests: ^2ON ^7(click to turn off)", "toggle");

		list = [];
		for(i = 0; i < level.players.size; i++)
		{
			p = level.players[i];
			if(isDefined(p) && p != self && isDefined(p.btd_data) && isDefined(p.btd_persist) && p.btd_persist)
				list[list.size] = p;
		}
		start = self page_start(list.size, 7);
		for(i = 0; i < 7; i++)
		{
			if(start + i >= list.size)
				break;
			p = list[start + i];
			text = p btd_lobby\_progress::prestige_tag() + p.name + "^7  ";
			why = p block_reason(false, true);
			if(isDefined(p.btd_tr) || isDefined(p.btd_tr_req_to) || isDefined(p.btd_tr_req_from))
				text = text + "^8in a trade";
			else if(p.btd_tr_off)
				text = text + "^8requests off";
			else if(why != "")
				text = text + "^8" + why;
			else
				text = text + "^2ask";
			self slot(1 + i, text, "ask", p);
		}
		if(list.size == 0)
			self slot(1, "^8Nobody else is here", "none");
	}
	else if(view == "waiting")
	{
		title = "Trade";
		info = "Waiting for an answer";
		self slot(0, "Request to " + self.btd_tr_req_to.name + "^7 sent", "none");
		self slot(1, "^1Cancel request", "cancel_req");
	}
	else if(view == "incoming")
	{
		title = "Trade request";
		info = self.btd_tr_req_from.name + "^7 wants to trade";
		self slot(0, "^2Accept", "accept");
		self slot(1, "^1Decline", "decline");
	}
	else
	{
		other = self partner();
		s = self side();
		me = t.off[s];
		them = t.off[1 - s];

		if(view == "session")
		{
			title = "Trade with " + other.name;
			if(t.conf[1 - s])
				info = other.name + "^7: ^2CONFIRMED";
			else
				info = other.name + "^7: still deciding";
			self slot(0, "You give: ^3" + brief(me), "edit");
			self slot(1, "You get: ^3" + brief(them) + "  ^7(view)", "their");
			wait_ms = t.changed + level.btd_trade_confirm_delay * 1000 - getTime();
			if(t.conf[s])
				self slot(2, "^3Confirmed ^7(click to take back)", "unconfirm");
			else if(wait_ms > 0)
				self slot(2, "^8Confirm (offer just changed)", "confirm");
			else
				self slot(2, "^2Confirm trade", "confirm");
			self slot(3, "^1Cancel trade", "cancel_trade");
		}
		else if(view == "their")
		{
			title = other.name + "^7 gives";
			info = "Value " + btd_lobby\_progress::format_currency(offer_value(them));
			n = 0;
			if(them.cur > 0)
			{
				self slot(n, btd_lobby\_progress::format_currency(them.cur) + " currency", "none");
				n++;
			}
			for(i = 0; i < them.w.size; i++)
			{
				self slot(n, weapon_name(them.w[i]), "none");
				n++;
			}
			for(i = 0; i < them.c.size; i++)
			{
				self slot(n, cosmetic_name(them.c[i]), "none");
				n++;
			}
			if(n == 0)
				self slot(0, "^8Nothing yet", "none");
		}
		else if(view == "edit")
		{
			title = "Your offer";
			info = brief(me) + "    You have " + btd_lobby\_progress::format_currency(self btd_lobby\_progress::get_currency());
			self slot(0, "Add 100 currency", "cur", 100);
			self slot(1, "Add 1,000 currency", "cur", 1000);
			self slot(2, "Add 10,000 currency", "cur", 10000);
			self slot(3, "Clear currency (" + btd_lobby\_progress::format_currency(me.cur) + ")", "cur", -1);
			self slot(4, "Weapons (" + me.w.size + " offered)", "weapons");
			self slot(5, "Cosmetics (" + me.c.size + " offered)", "cosmetics");
		}
		else if(view == "pick_w")
		{
			title = "Offer weapons";
			info = item_count(me) + "/" + level.btd_trade_max_items + " items    Click to add or remove";
			list = [];
			for(i = 0; i < level.btd_weapons.size; i++)
			{
				if(self btd_menus\buy_menu\_shop::is_owned(level.btd_weapons[i].weapon))
					list[list.size] = level.btd_weapons[i];
			}
			start = self page_start(list.size, 8);
			for(i = 0; i < 8; i++)
			{
				if(start + i >= list.size)
					break;
				w = list[start + i];
				why = self weapon_block(w, other);
				if(list_has(csv_join(me.w), w.weapon))
					text = "^2[x] ^7" + w.name;
				else if(why != "")
					text = "^8" + w.name + " (" + why + ")";
				else
					text = "[ ] " + w.name + "  ^3" + btd_lobby\_progress::format_currency(w.price);
				self slot(i, text, "tw", w.weapon);
			}
			if(list.size == 0)
				self slot(0, "^8You have no unlocked weapons", "none");
		}
		else if(view == "pick_c")
		{
			title = "Offer cosmetics";
			info = item_count(me) + "/" + level.btd_trade_max_items + " items    Click to add or remove";
			list = [];
			for(i = 0; i < level.btd_cos.size; i++)
			{
				if(self btd_lobby\_cosmetics::is_owned(level.btd_cos[i]))
					list[list.size] = level.btd_cos[i];
			}
			start = self page_start(list.size, 8);
			for(i = 0; i < 8; i++)
			{
				if(start + i >= list.size)
					break;
				item = list[start + i];
				token = item.cat + ":" + item.id;
				why = self cosmetic_block(item, other);
				label = btd_lobby\_cosmetics::cat_name(item.cat) + ": " + item.name + "^7";
				if(list_has(csv_join(me.c), token))
					text = "^2[x] ^7" + label;
				else if(why != "")
					text = "^8" + btd_lobby\_cosmetics::cat_name(item.cat) + ": " + item.name + " (" + why + ")";
				else
					text = "[ ] " + label;
				self slot(i, text, "tc", token);
			}
			if(list.size == 0)
				self slot(0, "^8You have no cosmetics", "none");
		}
	}

	if(title == "Trade" && view == "partners" && self.btd_tr_pages > 1)
		title = title + "  " + (self.btd_tr_page + 1) + "/" + self.btd_tr_pages;
	else if((view == "pick_w" || view == "pick_c") && self.btd_tr_pages > 1)
		title = title + "  " + (self.btd_tr_page + 1) + "/" + self.btd_tr_pages;

	for(i = 0; i < 8; i++)
	{
		text = "";
		if(isDefined(self.btd_tr_txt[i]))
			text = self.btd_tr_txt[i];
		self setClientDvar("ui_btd_shop" + i, text);
	}
	paged = (view == "partners" || view == "pick_w" || view == "pick_c");
	self setClientDvar("ui_btd_shop_title", title);
	self setClientDvar("ui_btd_shop_info", info);
	self setClientDvar("ui_btd_shop_prev", (paged && self.btd_tr_page > 0));
	self setClientDvar("ui_btd_shop_next", (paged && self.btd_tr_page < self.btd_tr_pages - 1));
}

// Responses of btd_shop_items while self.btd_shop_cat is "trade" (called from _shop.gsc).
on_response(response)
{
	if(!isDefined(level.btd_trade) || !level.btd_trade || !isDefined(self.btd_tr_view))
		return;

	if(response == "next")
	{
		self.btd_tr_page++;
		self show();
		return;
	}
	if(response == "prev")
	{
		self.btd_tr_page--;
		self show();
		return;
	}
	if(response == "back")
	{
		v = self.btd_tr_view;
		if(isDefined(self.btd_tr) && (v == "pick_w" || v == "pick_c"))
			self.btd_tr_view = "edit";
		else if(isDefined(self.btd_tr) && (v == "edit" || v == "their"))
			self.btd_tr_view = "session";
		else
		{
			self closeMenu();
			self.btd_shop_cat = "";
			self btd_menus\buy_menu\_shop::open_shop();
			return;
		}
		self.btd_tr_page = 0;
		self show();
		return;
	}
	if(response.size <= 4 || getSubStr(response, 0, 4) != "item")
		return;

	n = int(getSubStr(response, 4));
	if(!isDefined(self.btd_tr_slots) || !isDefined(self.btd_tr_slots[n]))
		return;
	s = self.btd_tr_slots[n];
	act = s.act;

	if(act == "toggle")
	{
		self.btd_tr_off = !self.btd_tr_off;
		self iPrintLn("Trade requests: " + self btd_tr_off_text());
	}
	else if(act == "ask")
	{
		self request(s.arg);
		return;
	}
	else if(act == "cancel_req")
	{
		self cancel_request();
		return;
	}
	else if(act == "accept")
	{
		self accept();
		return;
	}
	else if(act == "decline")
	{
		self decline();
		return;
	}
	else if(!isDefined(self.btd_tr))
	{
		self.btd_tr_view = "partners";
	}
	else if(act == "edit")
	{
		s = self side();
		if(self.btd_tr.conf[s])
		{
			// Editing takes the confirmation back for both.
			changed(self.btd_tr);
			other = self partner();
			other iPrintLn("^3" + self.name + " ^7is editing the offer: your confirmation was cleared");
			other draw();
		}
		self.btd_tr_view = "edit";
		self.btd_tr_page = 0;
	}
	else if(act == "their")
	{
		self.btd_tr_view = "their";
	}
	else if(act == "weapons")
	{
		self.btd_tr_view = "pick_w";
		self.btd_tr_page = 0;
	}
	else if(act == "cosmetics")
	{
		self.btd_tr_view = "pick_c";
		self.btd_tr_page = 0;
	}
	else if(act == "cur")
		self add_currency(s.arg);
	else if(act == "tw")
		self toggle_weapon(s.arg);
	else if(act == "tc")
		self toggle_cosmetic(s.arg);
	else if(act == "confirm")
	{
		self confirm();
		if(!isDefined(self.btd_tr))
			return;	// executed: after_trade() redrew everything
	}
	else if(act == "unconfirm")
		self unconfirm();
	else if(act == "cancel_trade")
	{
		end_trade(self.btd_tr, "^3" + self.name + " ^7cancelled the trade. Nothing changed.", self);
		return;
	}

	self show();
}

btd_tr_off_text()
{
	if(self.btd_tr_off)
		return "^1off";
	return "^2on";
}
