## The clock of one drawn sprite: a tree of imf::Sprite nodes, one per instance of the definition (and of its
## children's definitions), each with its own frame and time, as imf::SpriteSimulator::UpdateSpriteInternal
## (0x32e07c) runs them. Evidence B: tools/oracle/sprite_probe.py dumps the original's trees (frame, time, flags)
## on chosen frames; docs/PORT.md "Sprite clocks".
##
## A node that plays (Sprite+0xe4) adds dt x speed (+0x84) to its time (+0x64) and shows frame
## floor(time / (1 / FrameRate)) (+0x70). Past its last frame (+0x74: the largest end frame of its children, set by
## Sprite::Initialize) it stops on the last frame when it plays once (+0xe6; done +0xe5), else it starts over at
## frame 0 with time = fmod(time, (last + 1) / FrameRate). A node with last frame 0 does not advance (playing once,
## it is done at once). After its own clock, each visible child whose frame range holds the node's frame is updated
## (children paused outside their range keep their time). All in float32.
## A new sprite does not play (Sprite::Initialize); Sprite::PlayAll starts a whole tree from frame 0.
class_name SpriteClock
extends RefCounted

var def_name := ""
var start := 0  # Sprite+0x08/+0x0c: the frames of the parent this node is shown in
var end := 0
var visible := true  # +0x5c
var frame := 0  # +0x70
var time := 0.0  # +0x64
var playing := false  # +0xe4
var done := false  # +0xe5
var once := false  # +0xe6
var speed := 1.0  # +0x84
var last := 0  # +0x74
var dur := 0.01666666753590107  # +0x68: 1 / FrameRate (60 in ingame.bin), float32
var kids: Array = []  # SpriteClock per instance of the definition, in the definition's instance order


## The tree for a definition of a scene file (the root: frame range 0..0).
static func make(s: SceneFile, def_name: String, inst: Dictionary = {}) -> SpriteClock:
	var n := SpriteClock.new()
	n.def_name = def_name
	n.dur = F32.div(1.0, float(s.fps if s.fps > 0 else 60))
	if not inst.is_empty():
		n.start = int(inst.start)
		n.end = int(inst.end)
		n.visible = bool(inst.visible)
	var d: Dictionary = s.defs.get(def_name, {})
	for i in d.get("instances", []):
		var k := SpriteClock.make(s, String(i.def), i)
		n.kids.append(k)
		n.last = maxi(n.last, k.end)
	return n


## Sprite::PlayAll: the whole tree plays from frame 0, looping.
func play_all() -> void:
	playing = true
	once = false
	frame = 0
	time = 0.0
	for k in kids:
		k.play_all()


## Plays from the start once more when done (the Visualizer's restart of a clip: done -> frame 0, time 0).
func restart_if_done() -> void:
	if done:
		done = false
		frame = 0
		time = 0.0


## SpriteSimulator::UpdateSprite (force = ForceUpdateSprite).
func update(dt: float, force := false) -> void:
	if playing and dur > 0.0:
		if last == 0:
			if once:
				done = true
				playing = false
				frame = 0
		else:
			time = F32.mla(time, dt, speed)
			var f := int(floorf(F32.div(time, dur)))
			if f < 0:
				frame = last
				time = F32.fmodf(time, F32.mul(float(last + 1), dur))
			else:
				frame = f
				if f > last:
					if once:
						playing = false
						frame = last
						done = true
					else:
						frame = 0
						time = F32.fmodf(time, F32.mul(float(last + 1), dur))
	for i in range(kids.size() - 1, -1, -1):
		var k: SpriteClock = kids[i]
		if k.visible and (force or (k.start <= frame and frame <= k.end)):
			k.update(dt, force)


## Sprite::GetFirstVisibleChild: the first child (lowest depth first, the order Sprite::LoadInstances makes them
## in) whose frame range holds this node's frame.
func first_child_at_frame(s: SceneFile) -> SpriteClock:
	var insts: Array = s.defs.get(def_name, {}).get("instances", [])
	var best: SpriteClock = null
	var best_depth := INF
	for i in kids.size():
		var k: SpriteClock = kids[i]
		if k.start <= frame and frame <= k.end and float(insts[i].depth) < best_depth:
			best = k
			best_depth = float(insts[i].depth)
	return best


## Stays on a frame (the Visualizer's label choice for a creep: frame = min(label, last), not playing).
func hold(f: int) -> void:
	frame = mini(f, last)
	once = false
	playing = false
	time = F32.mul(float(frame), dur)
