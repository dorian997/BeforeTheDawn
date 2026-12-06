#include btd_admin\_admin;

init()
{
	level thread checkPlayerConnect();
	game["menu_quickmessageold"] = "quickmessage";
	precacheMenu(game["menu_quickmessageold"]);
	game["menu_admin"] = "admin";
	precacheMenu(game["menu_admin"]);
	game["menu_music"] = "music";
	precacheMenu(game["menu_music"]);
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
		
		if(menu == game["menu_quickmessageold"])
		{
			switch(response)
			{
			 	case "2":					 
					if(level.music_radio != 0)
					{
						self openmenu (game["menu_music"]);					 			
					}		
					else
					{						
						self iprintlnbold("You can not open the ^2Music^7 menu!");
					}					
				break;
			
				// abilities menu (class abilities, btd_lobby\_abilities.gsc)
				case "5":
					self btd_lobby\_abilities::open_menu();
				break;

				// admin menu
				case "4":					 
					self btd_admin\_admin::check_is_admin();	// the GUID is only reliable once the player is in the game
					if(self.isadmin)
					{
						self openmenu (game["menu_admin"]);					 			
					}		
					else
					{						
						self iprintlnbold("You can not open the ^4Admin^7 menu! (your id " + self getGuid() + ")");
					}					
				break;				
	
			}
		}
	}
}

