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
var name := ""  # the instance name (+0x134 holds the definition's; menu items are found by instance name)
var pos: Variant = null  # +0x10/+0x14 set by a menu item (SpriteSetPosition): replaces the instance's position
var scale: Variant = null  # SpriteSetScale (a Vector2): replaces the instance's scale
var tint: Variant = null  # SpriteSetColor (a Color): replaces the instance's colour
var rot: Variant = null  # +0x28 set by code (UserInterface::Update: a pointer's arrow): replaces the instance's rotation
var all_kids := false  # +0x6c: update every visible child, in its frame range or not (an AbstractMenu's switch sprite)
## What the definition alone decides (shared by every clock of it; the drawing's and update's look-ups, made once)
var info: DefInfo = null


## A definition's facts that never change while the game runs, worked out once per scene file and definition and
## shared by all its clocks: whether it is a bitmap (its sheet frame and offset), and per frame the children in their
## frame range (update) and the instances drawn there (SceneFile.active_at), so a busy level's hundreds of sprites
## do not look them up by name on every update.
class DefInfo:
	var s: SceneFile
	var name := ""
	var def: Dictionary = {}
	var bitmap := false
	var fr: Array = []  # a bitmap's [sheet, Rect2] (SceneFile.bitmap), [] when no sheet lists it
	var origin := Vector2.ZERO  # a bitmap's quad origin (-OffsetX / 2, -OffsetY / 2)
	var insts: Array = []
	var _rng: Array = []  # frame -> PackedInt32Array: the children whose frame range holds it, last first
	var _act: Array = []  # frame -> active_at(name, frame, true)
	var _all: Array = []  # frame -> active_at(name, frame, false)

	func _init(scene: SceneFile, def_name: String) -> void:
		s = scene
		name = def_name
		def = s.defs.get(def_name, {})
		insts = def.get("instances", [])
		bitmap = def_name.begins_with("$sym_")
		if bitmap and not def.is_empty():
			fr = s.bitmap(def_name)
			origin = Vector2(-def.ox / 2, -def.oy / 2)

	## The children (instance indices) whose frame range holds `frame`, the last first.
	func in_range(frame: int) -> PackedInt32Array:
		if frame >= 0 and frame < _rng.size():
			var r: Variant = _rng[frame]
			if r != null:
				return r
		var out := PackedInt32Array()
		for i in range(insts.size() - 1, -1, -1):
			if int(insts[i].start) <= frame and frame <= int(insts[i].end):
				out.append(i)
		if frame >= 0 and frame < 100000:
			if frame >= _rng.size():
				_rng.resize(frame + 1)
			_rng[frame] = out
		return out

	var _labels := {}
	var _first: PackedInt32Array = PackedInt32Array()  # frame -> first_child_at_frame's child + 1 (0: none), -1 unknown

	## The child first_child_at_frame picks at `frame` (the lowest depth in range, the earliest of equal ones), -1 none.
	func first_child(frame: int) -> int:
		if frame >= 0 and frame < _first.size() and _first[frame] >= 0:
			return _first[frame] - 1
		var best := -1
		var bd := INF
		for i in range(insts.size()):
			if int(insts[i].start) <= frame and frame <= int(insts[i].end) and float(insts[i].depth) < bd:
				best = i
				bd = float(insts[i].depth)
		if frame >= 0 and frame < 100000:
			if frame >= _first.size():
				var n := _first.size()
				_first.resize(frame + 1)
				for j in range(n, frame + 1):
					_first[j] = -1
			_first[frame] = best + 1
		return best

	## SceneFile.label_frame(name, label), kept per label.
	func label_frame(label: String) -> int:
		var f: Variant = _labels.get(label)
		if f == null:
			f = s.label_frame(name, label)
			_labels[label] = f
		return f

	## SceneFile.active_at(name, frame, need_visible), kept per frame.
	func active(frame: int, need_visible: bool) -> Array:
		var cache: Array = _act if need_visible else _all
		if frame >= 0 and frame < cache.size():
			var a: Variant = cache[frame]
			if a != null:
				return a
		var r: Array = s.active_at(name, frame, need_visible)
		if frame >= 0 and frame < 100000:
			if frame >= cache.size():
				cache.resize(frame + 1)
			cache[frame] = r
		return r


static var _infos := {}  # SceneFile -> {definition name -> DefInfo}


static func info_for(s: SceneFile, def_name: String) -> DefInfo:
	var per: Dictionary = _infos.get(s, {})
	if per.is_empty():
		_infos[s] = per
	var i: DefInfo = per.get(def_name)
	if i == null:
		i = DefInfo.new(s, def_name)
		per[def_name] = i
	return i


## The tree for a definition of a scene file (the root: frame range 0..0).
static func make(s: SceneFile, def_name: String, inst: Dictionary = {}) -> SpriteClock:
	var n := SpriteClock.new()
	n.def_name = def_name
	n.dur = F32.div(1.0, float(s.fps if s.fps > 0 else 60))
	n.info = info_for(s, def_name)
	if not inst.is_empty():
		n.name = String(inst.name)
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
	if kids.is_empty():
		return
	if force or all_kids or kids.size() < 3:
		for i in range(kids.size() - 1, -1, -1):
			var k: SpriteClock = kids[i]
			if k.visible and (force or all_kids or (k.start <= frame and frame <= k.end)) \
					and (k.playing or not k.kids.is_empty()):
				k.update(dt, force)
	else:
		# the children in range, the last first (the same ones, in the same order, as the walk above picks)
		for i in info.in_range(frame):
			var k: SpriteClock = kids[i]
			if k.visible and (k.playing or not k.kids.is_empty()):  # (a still leaf's update does nothing)
				k.update(dt)


## Sprite::GetFirstVisibleChild: the first child (lowest depth first, the order Sprite::LoadInstances makes them
## in) whose frame range holds this node's frame.
func first_child_at_frame(s: SceneFile) -> SpriteClock:
	if info != null and is_same(info.s, s) and kids.size() == info.insts.size():
		# (worked out once per definition and frame: the children's ranges and depths never change)
		var i := info.first_child(frame)
		return kids[i] if i >= 0 else null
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


## Sprite::GetLastVisibleChild: the last child (instance order) whose frame range holds this node's frame.
func last_child_at_frame() -> SpriteClock:
	for i in range(kids.size() - 1, -1, -1):
		var k: SpriteClock = kids[i]
		if k.start <= frame and frame <= k.end:
			return k
	return null


## Sprite::GetFirstVisibleChild in the children's order (Sprite+0xe8; the instance order of the scene).
func first_child_in_order() -> SpriteClock:
	for k in kids:
		if k.start <= frame and frame <= k.end:
			return k
	return null


## DoGotoAndStop: to a label's frame (min with the last frame), stopped; nothing when the label is missing.
func goto_and_stop(s: SceneFile, label: String) -> void:
	var f := info.label_frame(label) if info != null and is_same(info.s, s) else s.label_frame(def_name, label)
	if f < 0:
		return
	hold(f)


## DoLastVisibleChildPlayOnce on this node: frame 0, time 0, playing once.
func play_once() -> void:
	once = true
	done = false
	frame = 0
	playing = true
	time = 0.0


## DoPlay: playing (looping); a clip that was done starts over.
func do_play() -> void:
	playing = true
	once = false
	if done:
		done = false
		frame = 0
		time = 0.0


## DoGotoAndPlay(f): frame f (clamped to 0..last), playing, looping.
func goto_and_play(f: int) -> void:
	f = clampi(f, 0, last)
	once = false
	frame = f
	playing = true
	time = F32.mul(float(f), dur)


## Every node of the tree named `n` (instance names), depth first.
func find_all(n: String, out: Array = []) -> Array:
	for k in kids:
		if k.name == n:
			out.append(k)
		k.find_all(n, out)
	return out


## Every node below whose instance name begins with prefix.
func find_prefix(prefix: String, out: Array = []) -> Array:
	for k in kids:
		if k.name.begins_with(prefix):
			out.append(k)
		k.find_prefix(prefix, out)
	return out


## The node and its whole subtree (Sprite::TransformChildByNameRecursive with an item's function: SpriteSetVisible
## reaches every node under the named one).
func set_visible_tree(v: bool) -> void:
	visible = v
	for k in kids:
		k.set_visible_tree(v)


## AbstractMenuItem::SpriteSetPosition: every node named `n` gets local position p (its keys still add to it).
func set_pos_all(n: String, p: Vector2) -> void:
	for k in find_all(n):
		k.pos = p
