//================================================================================================
// File Name  : _zomanim.gsc
// File Info  : Flipbook animation for the Meshy zombie models (Charger, Spitter), the same way as the
//              bosses (see _boss.gsc cycle_parts / play_anim): CoD4 can't play skeleton animations on
//              a script model, so the model holds every pose as its own bone (tag_walk_1 .. 12 = legs,
//              tag_arm_1 .. = arms or tag_up_1 .. = head and arms) and the script shows one pose after
//              another with showPart / hidePart. Made by tools/boss/zombie_rig.py.
//
//              All functions run on the zombie (self). self.animhold = true stops the leg cycle.
//================================================================================================

// call once after the model is set: only pose 1 of every group is visible
init_parts(upper, upperframes)
{
	self endon("death");
	wait 0.05;

	self.animcur = [];
	for(i = 2; i <= 12; i++)
		self hidePart("tag_walk_" + i);
	self showPart("tag_walk_1");
	self.animcur["tag_walk_"] = 1;

	for(i = 2; i <= upperframes; i++)
		self hidePart(upper + i);
	self showPart(upper + 1);
	self.animcur[upper] = 1;

	self.animlock = false;
	self.animhold = false;
	self thread cycle_legs();
}

set_frame(prefix, f)
{
	cur = self.animcur[prefix];
	if(cur == f)
		return;
	self hidePart(prefix + cur);
	self showPart(prefix + f);
	self.animcur[prefix] = f;
}

// legs: pose 1, 2 .. 12, 1 .. 0.08 s each, only while a player is near (animactive, see k3\_zombie::zombie_anim_lod)
cycle_legs()
{
	self endon("death");

	f = 1;
	while(1)
	{
		wait 0.08;
		if(self.animhold)
			continue;
		if(isDefined(self.animactive) && !self.animactive)
			continue;
		f++;
		if(f > 12)
			f = 1;
		self set_frame("tag_walk_", f);
	}
}

// plays pose from .. to of the upper group once, then back to pose 1. Does nothing while another animation runs
play(prefix, first, last, step)
{
	self endon("death");
	if(self.animlock)
		return;
	self.animlock = true;

	for(f = first; f <= last; f++)
	{
		self set_frame(prefix, f);
		wait step;
	}
	self set_frame(prefix, 1);
	self.animlock = false;
}

// holds one pose of the upper group (wind-up, charge, stunned) until release()
hold(prefix, f)
{
	self.animlock = true;
	self set_frame(prefix, f);
}

release(prefix)
{
	self set_frame(prefix, 1);
	self.animlock = false;
}
