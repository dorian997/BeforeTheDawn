//================================================================================================
// File Name  : _night.gsc 
// File Info  : Spawns a big black sphere in the sky to make maps darker / night like
// Mod        : Before The Dawn Apha - www.before-dawn.co.uk
// Authors    : KiLL3R / Abney Park
//================================================================================================

main()
{
	precache();
	thread night();
	thread fog();
}

precache()
{
	precacheModel("night_sphere");
}

//================================================================================================
// Main Night Thread
//================================================================================================
night()
{
	wait 0.05;
	night_sphere = spawn("script_model",map_center());
	night_sphere setModel("night_sphere");
	
	if(getDvar("btd_fog_night") == "") 
	{
		setDvar("btd_fog_night", "100 1000");		
	}
	nightfog = getDvar("btd_fog_night");
	
	if(getDvar("btd_fog_day") == "") 
	{
		setDvar("btd_fog_day", "100 6000");
	}	
	dayfog = getDvar("btd_fog_day");
	
	if(getDvar("btd_night") == "") 
	{
		setDvar("btd_night", 1)	;	
	}
	level.nighton = getDvarInt("btd_night");
		
	night_sphere show();
	level.isnight = true;	
	
	while(1)
	{			
		level.nighton = getDvarInt("btd_night");
		
		if(level.nighton == 1  && !level.isnight)
		{
			if(getDvarInt("btd_fog_nightchange") == 1) 
			{								
				setDvar("btd_fog", nightfog);
			}
			
			night_sphere show();
			level.isnight = true;		 
		}
		else if(level.nighton == 0 && level.isnight)
		{
			if(getDvarInt("btd_fog_nightchange") == 1) 
			{
				setDvar("btd_fog", dayfog);
			}
			
			night_sphere hide();	
			level.isnight = false;
		}	
		
		wait 0.5;
	}
} 

fog()
{
	wait 0.05;
	
	if(getDvar("btd_fog") == "" && getDvarInt("btd_fog_nightchange") != 1) 
	{
		setDvar("btd_fog", "100 3000");
	}
	
	level.startfog = getDvar("btd_fog");	
	oldfog = getDvar("btd_fog");
	oldcolor = fog_color_string();
	apply_fog(0);
	
	while(1)
	{			
		newfog = getDvar("btd_fog");
		newcolor = fog_color_string();
				
		// re-apply when the distance dvar, the night / day colour or the ambient dvars change
		if(newfog != oldfog || newcolor != oldcolor)
		{
			apply_fog(1);
			oldfog = newfog;
			oldcolor = newcolor;
		}

		wait 0.5;
	}
}

//================================================================================================
// Ambient fog colour. btd_fog only holds "start end"; the tint comes from btd_fog_ambient_night /
// btd_fog_ambient_day (r g b, 0-1). 0 = old pure black fog. The safe zone always keeps black fog.
//================================================================================================
fog_color_string()
{
	if(getDvar("btd_fog_ambient") == "")
		setDvar("btd_fog_ambient", "1");
	if(getDvar("btd_fog_ambient_night") == "")
		setDvar("btd_fog_ambient_night", "0.07 0.09 0.12");
	if(getDvar("btd_fog_ambient_day") == "")
		setDvar("btd_fog_ambient_day", "0.45 0.48 0.52");

	if(getDvarInt("btd_fog_ambient") != 1 || btd_lobby\_common::is_lobby())
		return "0 0 0";
	if(isDefined(level.isnight) && !level.isnight)
		return getDvar("btd_fog_ambient_day");
	return getDvar("btd_fog_ambient_night");
}

fog_color()
{
	c = strTok(fog_color_string(), " ");
	if(c.size < 3)
		return (0,0,0);
	return (clamp01(float(c[0])), clamp01(float(c[1])), clamp01(float(c[2])));
}

clamp01(v)
{
	if(v < 0) return 0;
	if(v > 1) return 1;
	return v;
}

apply_fog(time)
{
	fog = strTok(getDvar("btd_fog"), " ");
	if(fog.size < 2)
		return;
	col = fog_color();
	setExpFog(int(fog[0]), int(fog[1]), col[0], col[1], col[2], time);
}

//================================================================================================
// level.mapCenter comes from the TDM spawn points; custom maps without them leave it undefined,
// and spawn() with an undefined origin is a fatal error that stops the server. Fall back to the
// middle of whatever spawn points the map has, or (0,0,0).
//================================================================================================
map_center()
{
	if(isDefined(level.mapCenter))
		return level.mapCenter;

	classes = [];
	classes[0] = "mp_tdm_spawn";
	classes[1] = "mp_dm_spawn";
	classes[2] = "mp_tdm_spawn_allies_start";
	classes[3] = "mp_tdm_spawn_axis_start";
	classes[4] = "mp_sd_spawn_attacker";
	classes[5] = "mp_global_intermission";
	for(c = 0; c < classes.size; c++)
	{
		ents = getEntArray(classes[c], "classname");
		if(!ents.size)
			continue;
		sum = (0,0,0);
		for(i = 0; i < ents.size; i++)
			sum += ents[i].origin;
		level.mapCenter = (sum[0] / ents.size, sum[1] / ents.size, sum[2] / ents.size);
		return level.mapCenter;
	}
	level.mapCenter = (0,0,0);
	return level.mapCenter;
}
