//================================================================================================
// File Name  : _perflog.gsc
// File Info  : Optional server performance log for load tests (zombie cost per frame).
//              Off by default. rcon: set btd_perflog <seconds> (e.g. 10) to print one line
//              every <seconds> to the console / games_mp.log, 0 = off. Can be changed live.
//              Line: PERF zombies=N frames=F avg=A ms max=M ms over50=P% fps=X
//              A server frame above 50 ms means sv_fps drops below 20 (the server is overloaded).
//================================================================================================

#include btd_general\_dvardef;

main()
{
	createdvar("btd_perflog", 0, 0, 3600, "int");

	last = gettime();
	frames = 0;
	total = 0;
	maxdt = 0;
	over = 0;
	windowstart = last;

	while(1)
	{
		// one server frame: wait returns on the next frame, so dt is the real frame time
		wait 0.001;

		now = gettime();
		dt = now - last;
		last = now;

		interval = getdvarint("btd_perflog");
		if(interval <= 0)
		{
			frames = 0;
			total = 0;
			maxdt = 0;
			over = 0;
			windowstart = now;
			continue;
		}

		frames++;
		total += dt;
		if(dt > maxdt)
			maxdt = dt;
		if(dt > 50)
			over++;

		if(now - windowstart >= interval * 1000)
		{
			zoms = 0;
			if(isDefined(level.zombies))
				zoms = level.zombies.size;

			seconds = (now - windowstart) / 1000;
			avg = total / frames;
			pct = int(over * 100 / frames);
			fps = int(frames / seconds);

			println("PERF zombies=" + zoms + " players=" + level.players.size + " frames=" + frames + " avg=" + avg + " ms max=" + maxdt + " ms over50=" + pct + "% fps=" + fps);

			frames = 0;
			total = 0;
			maxdt = 0;
			over = 0;
			windowstart = now;
		}
	}
}
