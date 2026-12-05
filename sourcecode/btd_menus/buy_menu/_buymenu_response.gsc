init()
{
	//game["menu_inventory"] = "inventory";
	game["menu_sniperb"] = "sniper";
	game["menu_shotgun"] = "shotgun";
	game["menu_assault"] = "assault";
	game["menu_LMG"] = "lmgmenu";
	game["menu_pistol"] = "pistol";
	game["menu_SMG"] = "SMG";
	// Old buy menus: not used in the safe zone (btd_shop), and CoD4 allows only 32 precached menus.
	if(!btd_lobby\_common::is_lobby())
	{
		precacheMenu(game["menu_shotgun"]);
		precacheMenu(game["menu_assault"]);
		precacheMenu(game["menu_LMG"]);
		precachemenu(game["menu_pistol"]);
		precachemenu(game["menu_sniperb"]);
		precachemenu(game["menu_SMG"]);
	}
	precacheString(&"Currency: ");

	if(getdvar("btd_secondary_weap") == "")
		setdvar("btd_secondary_weap",1);
		
	if(getdvar("btd_primary_weap") == "")
		setdvar("btd_primary_weap",2);
		
	btd_menus\buy_menu\_shop::init(); // new shop with levels, see _weapon_table.gsc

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

onMenuResponse()
{	
	self endon("disconnect");
	self.totalweaponsprimary = 1;
	self.totalweaponssecondary = 1;
	self.allowedweapons = getdvarint("btd_primary_weap");
	self.allowedweapons2 = getdvarint("btd_secondary_weap");

	// Currency is the only money (btd_lobby\_progress.gsc). Lobby and game servers load it from the
	// player's file; a normal server gives a wallet for this visit only.
	if(!isDefined(level.btd_role) || level.btd_role == "")
	{
		self.btd_data = [];
		self.btd_data["currency"] = "" + level.btd_start_currency;
	}

	self thread makehud();

	while(1)
	{
		self waittill("menuresponse", menu, response);
		if(menu == game["menu_buymenu"] && level.pistolonly != 1)
		{
			switch(response)
			{
				case "LMG":
					//self openmenu(game["menu_buymenu"]);
					self openMenu(game["menu_LMG"]);					
				break;
				
				case "assault":
					//self openmenu(game["menu_buymenu"]);
					self openMenu(game["menu_assault"]);
				break;
				
				case "shotgun":
					//self openmenu(game["menu_buymenu"]);
					self openmenu(game["menu_shotgun"]);
				break;
				
				case "sniper":
					//self openmenu(game["menu_buymenu"]);
					self openMenu(game["menu_sniperb"]);
				break;
				
				case "pistol":
					//self openmenu(game["menu_buymenu"]);
					self openMenu(game["menu_pistol"]);
				break;
				
				case "SMG":
					//self openmenu(game["menu_buymenu"]);
					self openMenu(game["menu_SMG"]);
				break;
			}
		}
		if(menu == game["menu_buymenu"] && level.pistolonly == 1)
		{
			switch(response)
			{
				case "LMG":
					self iPrintLnBold("Not available with Pistol Only enabled!");
				break;
				
				case "assault":
					self iPrintLnBold("Not available with Pistol Only enabled!");
				break;
				
				case "shotgun":
					self iPrintLnBold("Not available with Pistol Only enabled!");
				break;
				
				case "sniper":
					self iPrintLnBold("Not available with Pistol Only enabled!");
				break;
				
				case "SMG":
					self iPrintLnBold("Not available with Pistol Only enabled!");
				break;
				
				case "pistol":
					//self openmenu(game["menu_buymenu"]);
					self openMenu(game["menu_pistol"]);
				break;
			}
		}
		if(menu == game["menu_pistol"])
		{
			switch(response)
			{
				
				case "1":
					selectedweapon = "deserteagle_mp";
					price = 400;
					self.totalweaponssecondary += 1;
					check = secondaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
					{
						self thread giveWeaponBuy(500,"deserteagle_mp","Weapon");
					}
					else 
					{
						self playSound("error_btd");
					}
				break;
				
				case "2":
					selectedweapon = "beretta_mp";
					price = 200;
					self.totalweaponssecondary += 1;
					check =	secondaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(300,"beretta_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
					
				case "3":
					selectedweapon = "usp_mp";
					price = 250;
					self.totalweaponssecondary += 1;
					check =	secondaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(350,"usp_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
				
				case "4":
					selectedweapon = "colt45_mp";
					price = 300;
					self.totalweaponssecondary += 1;
					check =	secondaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(400,"colt45_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
			}
		}
		else if(menu == game["menu_LMG"])
		{
			switch(response)
			{
				
				case "SAW":
					selectedweapon = "saw_relex_mp";
					price = 3000;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(3000,"saw_relex_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
				
				case "RPD":
					selectedweapon = "rpd_mp";
					price = 3000;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(3250,"rpd_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
					
				case "m60":
					selectedweapon = "m60e4_acog_mp";
					price = 3000;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(3500,"m60e4_acog_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
			}
		}
		if(menu == game["menu_assault"])
		{
			switch(response)
			{
				
				case "1":
					selectedweapon = "m4_gl_mp";
					price = 1000;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(1700,"m4_gl_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
				
				case "2":
					selectedweapon = "ak47_mp";
					price = 900;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(1000,"ak47_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
				
				case "3":
					selectedweapon = "g3_reflex_mp";
					price = 1200;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(1600,"g3_reflex_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
				
				case "4":
					selectedweapon = "m14_reflex_mp";
					price = 1500;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(1200,"m14_reflex_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
				
				case "5":
					selectedweapon = "G36c__reflex_mp";
					price = 1500;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(1500,"G36c__reflex_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
					
				case "6":
					selectedweapon = "mp44_mp";
					price = 800;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(1200,"mp44_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
			}
		}
		if(menu == game["menu_SMG"])
		{
			switch(response)
			{
				
				case "1":
					selectedweapon = "mp5_reflex_mp";
					price = 600;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(600,"mp5_reflex_mp","Weapon");
					else 
						self playSound("error_btd");
					break;
				case "2":
					selectedweapon = "skorpion_reflex_mp";
					price = 700;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(700,"skorpion_reflex_mp","Weapon");
					else 
						self playSound("error_btd");
					break;
				case "3":
					selectedweapon = "uzi_reflex_mp";
					price = 700;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(700,"uzi_reflex_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
				case "4":
					selectedweapon = "ak47u_reflex_mp";
					price = 800;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(800,"ak47u_reflex_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
				case "5":
					selectedweapon = "p90_refelx_mp";
					price = 1000;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(1000,"p90_ewflex_mp","Weapon");
					else 
						self playSound("error_btd");
					break;
				
			}
		}
		if(menu == game["menu_shotgun"])
		{
			switch(response)
			{
				
				case "1":
					selectedweapon = "winchester1200_reflex_mp";
					price = 700;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(1000,"winchester1200_reflex_mp","Weapon");
					else 
						self playSound("error_btd");
					break;
				case "2":
					selectedweapon = "m1014_mp";
					price = 1000;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(1500,"m1014_mp","Weapon");
					else 
						self playSound("error_btd");
					break;
				
			}
		}
		if(menu == game["menu_sniperb"])
		{
			switch(response)
			{
				
				case "1":
					selectedweapon = "barrett_mp";
					price  = 5000;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(5000,"barrett_mp","Weapon");
					else 
						self playSound("error_btd");
					break;
				case "2":
					selectedweapon = "remington700_mp";
					price  = 3000;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(3000,"remington700_mp","Weapon");
					else 
						self playSound("error_btd");
					break;
				case "3":
					selectedweapon = "m40a3_mp";
					price  = 1500;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(1500,"m40a3_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
				case "4":
					selectedweapon = "dragunov_mp";
					price  = 2500;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(2500,"dragunov_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
				case "5":
					selectedweapon = "m21_mp";
					price = 2000;
					self.totalweaponsprimary += 1;
					check = primaryweapon();
					check = enoughmoney(price);
					check = sameweapon(selectedweapon);
					if(check)
						self thread giveWeaponBuy(2000,"m21_mp","Weapon");
					else 
						self playSound("error_btd");
				break;
				
				
			}
		}
	}
}

// The old buy menus below are no longer opened (the trader opens btd_shop); kept only so a
// stray menu response can't buy anything without paying currency.
enoughmoney(price)
{
	if(self btd_lobby\_progress::get_currency() < price)
	{
		self closeMenu();
	    self iPrintLn("Sorry - Insufficient Funds!");
		//self playSound("error_btd");
		self openMenu(game["menu_buymenu"]);
		return false;
	}
	return true;
}


primaryweapon()
{
	if(self.totalweaponsprimary >= self.allowedweapons )
	{
		self closeMenu();
	    self iPrintLn("Main Weapon Inventory Full");
		//self playSound("error_btd");
		//self.totalweaponsprimary -= 1;
		
		self openMenu(game["menu_buymenu"]);
		return false;
	}
	else 
	{	
		return true;
	}
}

secondaryweapon()
{
	if(self.totalweaponssecondary >= self.allowedweapons2 )
	{
		self closeMenu();
	    self iPrintLn("Pistol Inventory Full");
		//self playSound("error_btd");
		//self.totalweaponssecondary -= 1;
		
		self openMenu(game["menu_buymenu"]);
		return false;
	}
	else 
	{	
		return true;
	}
}


sameweapon(selectedweapon)
{
	ownweapon = self getCurrentWeapon();

	if(selectedweapon == ownweapon)
	{
		self closeMenu();
		self iPrintLnBold("You allready have that weapon");
	   	self playSound("error_btd");
		return false;
	}
	else 
		return true;
}

giveWeaponBuy(price,selectedweapon,class)
{
	
	if(self btd_lobby\_progress::get_currency() < price)
	{
		self closeMenu();
	    self iPrintLn("Sorry - Insufficient Funds!");
		//self playSound("error_btd");
		self openMenu(game["menu_buymenu"]);
	}
	else
	{
		ownweapon = self getCurrentWeapon();
		
		if(selectedweapon == ownweapon)
		{
			self closeMenu();
			self iPrintLnBold("You allready have that weapon");
		   	self playSound("error_btd"); 
		}
		else if(self btd_lobby\_progress::spend_currency(price))
		{
			self giveWeapon(selectedweapon);
			self iPrintLn("Purchase Sucesefull - ^1[^7 " + selectedweapon + " ^1]");
			self playSound("kaching");
		}	
	}
}


// Currency HUD above the level, on every server.
makehud()
{
	self endon("disconnect");

	self.btd_currency_hud = newClientHudElem(self);
	self.btd_currency_hud.x = 40;
	self.btd_currency_hud.y = 367;
	self.btd_currency_hud.alignX = "left";
	self.btd_currency_hud.alignY = "middle";
	self.btd_currency_hud.horzAlign = "left";
	self.btd_currency_hud.vertAlign = "top";
	self.btd_currency_hud.glowAlpha = 0.1;
	self.btd_currency_hud.glowColor = (0.2, 0.3, 0.7);
	self.btd_currency_hud.sort = 10;
	self.btd_currency_hud.fontscale = 1.4;
	self.btd_currency_hud.archived = false;
	self.btd_currency_hud.label = &"Currency: ";

	shown = -1;
	while(1)
	{
		wait 0.05;
		if(self.sessionstate != "playing")
		{
			self.btd_currency_hud.alpha = 0;
			continue;
		}
		self.btd_currency_hud.alpha = 1;
		value = self btd_lobby\_progress::get_currency();
		if(value != shown)
		{
			self.btd_currency_hud setValue(value);
			shown = value;
		}
	}
}
