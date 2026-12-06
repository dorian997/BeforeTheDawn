#include btd_admin\_admin;

init()
{	
	level thread checkPlayerConnect();
}

checkPlayerConnect()
{
	for(;;)
	{
		level waittill("connecting", player);		
		player thread onMenuResponse();
	}
}

onMenuResponse()
{
	for(;;)
	{
		self waittill("menuresponse", menu, response);
		
		if(menu == game["menu_admin"])
		{			
			switch(response)
			{
				// night on/off
				case "1":
					if(self.isadmin)
					 {
					 	// checks that the admins pickups are enabled
						if(self getGuid() == level.admin1_guid && getDvarInt("btd_night_admin1") != 1)
							continue;	
						else if(self getGuid() == level.admin2_guid && getDvarInt("btd_night_admin2") != 1)
							continue;
						else if(self getGuid() == level.admin3_guid && getDvarInt("btd_night_admin3") != 1)
							continue;
						else if(self getGuid() == level.admin4_guid && getDvarInt("btd_night_admin4") != 1)
							continue;
						else if(self getGuid() == level.admin5_guid && getDvarInt("btd_night_admin5") != 1)
							continue;
						else if(self getGuid() == level.admin6_guid && getDvarInt("btd_night_admin6") != 1)
							continue;
						else if(self getGuid() == level.admin7_guid && getDvarInt("btd_night_admin7") != 1)
							continue;
						else if(self getGuid() == level.admin8_guid && getDvarInt("btd_night_admin8") != 1)
							continue;
						else if(self getGuid() == level.admin9_guid && getDvarInt("btd_night_admin9") != 1)
							continue;
							
						if(getDvar("btd_night") == "1")
						{
							setDvar("btd_night", 0);
						}		
						else if(getDvar("btd_night") == "0")
						{
							setDvar("btd_night", 1);
						}						
			
					}		
					else
					{						
						self iprintlnbold("You can not use the ^4Blue ^7admin functions!");
					}		
				break;

				// god mode on/off (this admin only)
				case "4":
					if(self.isadmin)
					{
						if(isDefined(self.btd_god) && self.btd_god)
						{
							self.btd_god = false;
							self iprintlnbold("God mode ^1OFF");
						}
						else
						{
							self.btd_god = true;
							self iprintlnbold("God mode ^2ON");
						}
					}
					else
						self iprintlnbold("You can not use the ^4Blue ^7admin functions!");
				break;

				// +10000 currency (saved to the player's file on lobby and game servers)
				case "5":
					if(self.isadmin && isDefined(self.btd_data))
					{
						self btd_lobby\_progress::add_currency(10000, true);
						self btd_lobby\_progress::save_currency();
						if(isDefined(self.btd_match_earned))
							self.btd_match_earned -= 10000;	// not earned in the match
						self iprintlnbold("+10,000 currency, you now have " + btd_lobby\_progress::format_currency(self btd_lobby\_progress::get_currency()));
						if(btd_lobby\_common::is_lobby())
							self btd_lobby\_lobby::update_upgrade_dvars();
					}
				break;

				// full health and max ammo for every weapon
				case "6":
					if(self.isadmin && self.sessionstate == "playing")
					{
						self.health = self.maxhealth;
						weapons = self getWeaponsList();
						for(i = 0; i < weapons.size; i++)
							self giveMaxAmmo(weapons[i]);
						self iprintlnbold("Health and ammo restored");
					}
				break;

				// kill every zombie (skips the rest of the wave)
				case "7":
					if(self.isadmin && isDefined(level.zombies))
					{
						for(i = 0; i < level.zombies.size; i++)
						{
							if(isDefined(level.zombies[i]))
								level.zombies[i] notify("damage", level.zombies[i].maxhealth + 1000000, self, (0,0,1), level.zombies[i].origin, "MOD_SUICIDE", "", "", "", 0); // doDamage does not exist in MP
						}
						self iprintlnbold("Zombies killed");
					}
				break;

				// +10 levels (server-side XP, capped at btd_max_level, saved to the player's file)
				case "8":
					if(self.isadmin)
						self btd_lobby\_progress::add_levels(10);
				break;
			}
		}
	}
}