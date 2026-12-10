//================================================================================================
// File Name  : _perflog.gsc
// File Info  : Optional server performance log for load tests (zombie cost per frame).
//              Off by default. rcon: set btd_perflog <seconds> (e.g. 10) to print one line
//              every <seconds> to the console / games_mp.log, 0 = off. Can be changed live.
//              Line: PERF zombies=N frames=F avg=A ms max=M ms over50=P% fps=X rfps=R
//              A server frame above 50 ms means sv_fps drops below 20 (the server is overloaded).
//              While it is on, the last window is also put in the heartbeat (frame_avg, frame_max,
//              frame_over, frame_fps, frame_rfps) for the web console. While it is 0 the thread
//              wakes up once every 2 s and does nothing else.
//================================================================================================

#include btd_general\_dvardef;

main()
{
	createdvar("btd_perflog", 0, 0, 3600, "int");

	// OFF (default): nothing runs per frame. The thread only looks at the dvar every 2 seconds.
	// ON (rcon set btd_perflog <seconds>, the web console does this when its performance
	// monitoring is switched on): one wait-loop iteration per server frame, a few additions each.
	while(1)
	{
		interval = getdvarint("btd_perflog");
		if(interval <= 0)
		{
			level.btd_perf_stamp = undefined;
			wait 2;
			continue;
		}

		last = gettime();
		windowstart = last;
		realstart = getRealTime();
		frames = 0;
		total = 0;
		maxdt = 0;
		over = 0;

		// one window; the dvar is read again at its end, so the cost of reading it is once per window
		while(gettime() - windowstart < interval * 1000)
		{
			// one server frame: wait returns on the next frame, so dt is the real frame time
			wait 0.001;

			now = gettime();
			dt = now - last;
			last = now;

			frames++;
			total += dt;
			if(dt > maxdt)
				maxdt = dt;
			if(dt > 50)
				over++;
		}

		zoms = 0;
		if(isDefined(level.zombies))
			zoms = level.zombies.size;

		seconds = (last - windowstart) / 1000;
		if(seconds < 1)
			seconds = 1;
		avg = int(total / frames);
		pct = int(over * 100 / frames);
		fps = int(frames / seconds);

		// frames per WALL CLOCK second (getRealTime has 1 s resolution, so this is rough for short windows):
		// it drops below 20 when the server really is behind, even if gettime() is frame-quantised
		realsec = getRealTime() - realstart;
		if(realsec < 1)
			realsec = 1;
		rfps = int(frames / realsec);

		println("PERF zombies=" + zoms + " players=" + level.players.size + " frames=" + frames + " avg=" + avg + " ms max=" + maxdt + " ms over50=" + pct + "% fps=" + fps + " rfps=" + rfps);

		// handed to the heartbeat (btd_lobby\_game.gsc), which the web console reads
		level.btd_perf_avg = avg;
		level.btd_perf_max = maxdt;
		level.btd_perf_over = pct;
		level.btd_perf_fps = fps;
		level.btd_perf_rfps = rfps;
		level.btd_perf_stamp = getRealTime();
	}
}
