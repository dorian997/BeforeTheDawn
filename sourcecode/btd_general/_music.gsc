#include btd_general\_dvardef;

int()
{
	thread setup_music();
}

setup_music()
{
	level.music_artist = createdvar("btd_music_artist",0,0,2,"int");
	level.music_random = createdvar("btd_music_random",1,0,1,"int");
	level.music_tracks = createdvar("btd_music_tracks",5,0,9,"int");
	level.wave_music_on = false;
	if(!btd_lobby\_common::is_lobby())
		thread wave_watch();
	
	if(level.music_artist == 1)
	{	
		level.trackname[0] = "Dark Night";
		level.trackname[1] = "Premonition";
		level.trackname[2] = "Regression";
		level.trackname[3] = "Dead Pool";
		level.trackname[4] = "vemon";
		
		level.tracklength[0] = 181;
		level.tracklength[1] = 189;
		level.tracklength[2] = 172;
		level.tracklength[3] = 176;
		level.tracklength[4] = 249;
		
		for(i = 0; i < 5; i++)
		{		
			level.artistname[i] = "Michel Top";
		}	
		
		level.music_tracks = 5;
	}
	else if(level.music_artist == 2)
	{	
		level.trackname[0] = getDvar("btd_custom_track1");		
		level.trackname[1] = getDvar("btd_custom_track2");	
		level.trackname[2] = getDvar("btd_custom_track3");	
		level.trackname[3] = getDvar("btd_custom_track4");	
		level.trackname[4] = getDvar("btd_custom_track5");
		
		level.artistname[0] = getDvar("btd_custom_artist1");
		level.artistname[1] = getDvar("btd_custom_artist2");
		level.artistname[2] = getDvar("btd_custom_artist3");
		level.artistname[3] = getDvar("btd_custom_artist4");
		level.artistname[4] = getDvar("btd_custom_artist5");
		
		level.tracklength[0] = getDvarInt("btd_custom_length1");
		level.tracklength[1] = getDvarInt("btd_custom_length2");
		level.tracklength[2] = getDvarInt("btd_custom_length3");
		level.tracklength[3] = getDvarInt("btd_custom_length4");
		level.tracklength[4] = getDvarInt("btd_custom_length5");
	}
}

music()
{
	self endon("disconnect"); // stop this player's loop when they leave

	mString1 = ("^3[^72^3] ^7- " + level.artistname[0] + ": " + level.trackname[0]);
	self setclientdvar("music1", mString1);
	mString2 = ("^3[^73^3] ^7- " + level.artistname[1] + ": " + level.trackname[1]);
	self setclientdvar("music2", mString2);
	mString3 = ("^3[^74^3] ^7- " + level.artistname[2] + ": " + level.trackname[2]);
	self setclientdvar("music3", mString3);
	mString4 = ("^3[^75^3] ^7- " + level.artistname[3] + ": " + level.trackname[3]);
	self setclientdvar("music4", mString4);
	mString5 = ("^3[^76^3] ^7- " + level.artistname[4] + ": " + level.trackname[4]);	
	self setclientdvar("music5", mString5);
	
	wait 2;

	self.track = 0;
	self.songplaying = "blank";
	self.playtracknew = 0;
	self.changetrack = false;
	self.stopmusic = false;
	self.musicgen = 0;

	if(level.music_artist == 1)
		self.zomtrack = "zom_track_mt_";
	else if(level.music_artist == 2)
		self.zomtrack = "zom_track_cust_";

	// Music is off, or this is the safe zone / lobby: nothing to do, no threads left running.
	if(level.music_artist == 0 || btd_lobby\_common::is_lobby())
		return;

	ambientStop(2);

	if(level.music_random == 1)
		self.playtrack = randomInt(level.music_tracks);
	else
		self.playtrack = self.track;

	// Event driven (no polling): music starts on "wave_start" and stops on "wave_end".
	// A player who connects in the middle of a wave joins the music straight away.
	while(1)
	{
		if(!isDefined(level.wave_music_on) || !level.wave_music_on)
			level waittill("wave_start");

		self thread wave_music();
		level waittill("wave_end");

		self notify("btd_music_stop");
		self stop_song();
	}
}

// Tracks whether a wave (normal or boss) is running, for players who join mid-wave.
wave_watch()
{
	level.wave_music_on = false;
	while(1)
	{
		level waittill("wave_start");
		level.wave_music_on = true;
		level waittill("wave_end");
		level.wave_music_on = false;
	}
}

// Plays tracks back to back for the duration of one wave. Ended by "btd_music_stop" (wave end).
wave_music()
{
	self endon("disconnect");
	self endon("btd_music_stop");

	while(1)
	{
		if(self.changetrack == true)
		{
			self.changetrack = false;
			if(self.stopmusic == true)
				self.playtrack = -1;
			else
				self.playtrack = self.playtracknew;
		}

		if(self.stopmusic == true || self.playtrack < 0)
		{
			self stop_song();
			self waittill("btd_music_event"); // the player picked a track in the music menu
			continue;
		}

		song = self.zomtrack + self.playtrack;

		if(SoundExists(song))
		{
			self stop_song();
			self PlayLocalSound(song);
			self.songplaying = song;
			self iPrintln("Now Playing: " + level.trackname[self.playtrack] + " by " + level.artistname[self.playtrack]);

			self.musicgen++;
			self thread song_timer(self.musicgen, level.tracklength[self.playtrack]);
		}
		else
		{
			self.musicgen++;
			self thread song_timer(self.musicgen, 30); // missing alias: don't spin
		}

		self waittill("btd_music_event"); // song finished or player changed the track

		if(self.changetrack == false)
			self.playtrack = next_track(self.playtrack);
	}
}

song_timer(gen, len)
{
	self endon("disconnect");
	self endon("btd_music_stop");

	if(len < 5)
		len = 5;
	wait len;
	if(gen == self.musicgen)
		self notify("btd_music_event");
}

stop_song()
{
	self.musicgen++; // invalidates any pending song_timer
	if(self.songplaying != "blank")
		self StopLocalSound(self.songplaying);
	self.songplaying = "blank";
}

next_track(cur)
{
	if(level.music_random == 1 && level.music_tracks > 1)
	{
		t = randomInt(level.music_tracks);
		if(t == cur)
			t = (t + 1) % level.music_tracks;
		return t;
	}
	return (cur + 1) % level.music_tracks;
}
