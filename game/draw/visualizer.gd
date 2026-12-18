## The picture of a running level, made from the port's state as a draw list in the oracle's format
## (tools/oracle/draw_frames.py: "fill", "static", "begin", "quad", "prect" ops), so the same tools paint and compare
## both (tools/render_draws.py, tools/compare_draws.py) and the Painter draws it in the Godot window.
##
## Order, as the oracle's World::Draw shows it:
##   ground fill (Level::DrawBackdrop: the level's BackdropTexture tiled, TextureFill)
##   static batch 1: the level symbol's "ground" layer (levels.bin)
##   world batch: the hive; creep trails (Visualizer::DrawCreepTrailsInternal: a dot every 10 units, colour 0.7);
##                resources, creeps (their sprites at the entity's position and angle)
##   static batch 2: the parallax layers (parallaxN: depth N, drawn in perspective: screen = (240, 160) +
##                (p - camera centre) x 160 / (161 / zoom - N); the view (-camera centre, z = -161 / zoom) is the
##                one the oracle hands StaticBatch::Render, the 160 System::UpdateProjection's)
##   build trail dots (white), health bars, interfaces (trail menu, delete button: scale 1 / zoom)
##   tutorial menu (menu_popup: character close-up, magnifier, typed message), toolbar (ui), top ui (pause)
## Animation playheads are the port's own (not yet compared with the original's SpriteSimulator).
class_name Visualizer
extends RefCounted

const CENTRE := Vector2(239.5, 160.0)  # the camera rect (-1, -1, 481, 322)'s centre
const FOCAL := 161.0                   # the parallax camera's distance at zoom 1 (oracle: view z = -161 / zoom)
const DOT_STEP := 10.0
## The game's frames before a level's first (the logos, title and menus the oracle's run passes through): the
## Toolbar's clock (UpdateInfo+4) counts from the game's start.
const BOOT_FRAMES := 317  # oracle: Toolbar::Update gets (boot frame + 1) / 60; level frame 0 is boot frame 316
const IDENTITY := [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0]

var ingame: SceneFile
var levels: SceneFile
var statics := {}  # "ground" / "parallax" -> [entries in the oracle's StaticBatch format]
var ops: Array = []
var frame := 0
var _batch := 0
var _born := {}  # entity id -> frame first drawn (interfaces and menus: their clocks are not ported yet)
## The Visualizer's game and effect objects: entity id -> {clock (SpriteClock), group, prio, id, entity, kind}
var _objs := {}
var _dt := 0.0  # the frame time of the last update
var _fx_order := HashOrder.new()  # the effect map's walk order (Visualizer::Draw)
var _obj_order := HashOrder.new()  # the game object map's walk order (Visualizer+0x28: DrawBars)
var _fl_order := HashOrder.new()  # the floater map's walk order (Visualizer+0xd0: DrawFloaters)
var _floaters := {}  # floater id -> {layout entries, bounds}
var _banner_text := ""  # ToolbarBanner's text (Toolbar::Show*Banner)
var _simple_text := ""  # ToolbarSimpleBanner's text (the countdown)
var _time_left := 0  # Toolbar+0xf0: the last whole second SetTimeLeft showed
var _last_wave := -1
var _itf_clocks := {}  # trail menu id -> SpriteClock
var _itf_new := {}
var _arrow_on := {}
var _close_clock: SpriteClock = null  # the tutorial menu's button_close (button_continue_popup)
var _tut_last := {}  # the tutorial menu's last state: text, character, close button
var _handle: SpriteClock = null  # the build trail's end marker (VisualBuildTrail+8)
var _handle_id := 0
var _text := {}


func _init() -> void:
	ingame = SceneFile.open("Sprites/ingame.bin")
	levels = SceneFile.open("Levels/levels.bin")
	_text = Simulator.load_text("en")


static func m16(t: Transform2D, z := 0.0) -> Array:
	return [t.x.x, t.x.y, 0.0, 0.0, t.y.x, t.y.y, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, t.origin.x, t.origin.y, z, 1.0]


## A premultiplied Color4B as the original makes it from float colours: each channel x 255 truncated (oracle: the
## fading splat mark's 0xf4ebebeb, the wave bar's 0.63 -> 0xa0, a 0.7 menu tint -> 0xb2).
static func c32(c: Color) -> int:
	var a := clampi(int(c.a * 255 + 0.0001), 0, 255)
	var r := clampi(int(c.r * c.a * 255 + 0.0001), 0, 255)
	var g := clampi(int(c.g * c.a * 255 + 0.0001), 0, 255)
	var b := clampi(int(c.b * c.a * 255 + 0.0001), 0, 255)
	return r | (g << 8) | (b << 16) | (a << 24)


## The level's static batches, built once (StaticBatch::Draw while the level loads).
func build_statics(level_sprite: String) -> void:
	statics = {"ground": [], "parallax": []}
	var d: Dictionary = levels.defs.get(level_sprite, {})
	for inst in d.get("instances", []):
		var quads := []
		SpriteDraw.flatten(levels, inst.def, 0, Transform2D(inst.rot, Vector2(inst.sx, inst.sy), 0.0, Vector2(inst.x, inst.y)), Color.WHITE, 0, quads)
		var name: String = inst.name
		var depth := float(name.trim_prefix("parallax")) if name.begins_with("parallax") else 1.0
		for q in quads:
			var e := ["m", q[0], m16(q[3]), [q[1].position.x, q[1].position.y, q[1].size.x, q[1].size.y], c32(q[4]),
				[q[2].x, q[2].y], 4, depth]
			statics["parallax" if name.begins_with("parallax") else "ground"].append(e)


func _begin(view: Array, who: String) -> void:
	_batch += 1
	ops.append(["begin", _batch, 1, view, who])


func _quads(quads: Array, view2: Array, flags := 0) -> void:
	for q in quads:
		ops.append(["quad", _batch, q[0], c32(q[4]), [q[1].position.x, q[1].position.y, q[1].size.x, q[1].size.y],
			[q[2].x, q[2].y], q[6] if q.size() > 6 else flags, m16(q[3], q[5] if q.size() > 5 else 0.0), view2])


## Visualizer::DrawBars (0x2c6d34): for each game object (the map's walk order) whose entity has a bar kind
## (Entity+0x38: 1 red - the hive and the creeps -, 2 green - the resources) and health below its maximum: a black
## bar 1.5 x its radius wide and 2 high, its top-left at (x - 0.75 r, y + 0.75 r), and over it the coloured part,
## health / maximum of the width.
func _bars() -> void:
	for id in _obj_order.keys():
		if not _objs.has(id):
			continue
		var o: Dictionary = _objs[id]
		var e: Dictionary = o.entity
		var mx := float(e.get("maxhp", 0.0))
		if not (0.0 < mx):
			continue
		if o.kind == "creep" and String(e.def.get("Owner", "")) == "ants":
			continue  # the player's ants have no bar (Entity+0x38 = 0)
		var kind := 2 if o.kind == "res" else 1
		var f := F32.div(float(e.hp), mx)
		if not (f < 1.0):
			continue
		var w := F32.mul(float(e.radius), 1.5)
		var x := F32.add(float(e.pos.x), F32.mul(w, -0.5))
		var y := F32.add(float(e.pos.y), F32.mul(w, 0.5))
		ops.append(["prect", [x, y, w, 2.0], 0xff000000])
		ops.append(["prect", [x, y, F32.mul(f, w), 2.0], 0xff0000ff if kind == 1 else 0xff00ff00])


## Visualizer::UpdateFloaters (0x2cfbb8): a floater's text laid out once (CreateSimpleLinear in the screen rect,
## top-left, the Visualizer's font white_small_bold), drawn scale x big, centred on the floater's position.
func _update_floaters(sim: Simulator) -> void:
	var seen := {}
	for f in sim.floaters:
		seen[f.id] = true
		if not _floaters.has(f.id):
			var font := BmFont.get_font("white_small_bold")
			var ents := font.create_simple_linear(String(f.text), Rect2(0, 0, 480, 320), 8)
			_floaters[f.id] = {"ents": ents, "bounds": font.bounds(ents), "font": font}
			_fl_order.insert(int(f.id))
		_floaters[f.id].f = f
	for id in _floaters.keys():
		if not seen.has(id):
			_floaters.erase(id)
			_fl_order.erase(id)


## Visualizer::DrawFloaters (0x2c7418): white, its alpha from the share of the time gone (k = 1 - left / total):
## 5 k up to 0.2, 1 up to 0.6, then 1 - ((k - 0.6) x 2.5)^2.
func _draw_floaters(view: Array, view2: Array) -> void:
	_begin(view, "Visualizer::DrawFloaters")
	for id in _fl_order.keys():
		if not _floaters.has(id):
			continue
		var v: Dictionary = _floaters[id]
		var f: Dictionary = v.f
		var k := 1.0 - F32.div(float(f.left), float(f.time))
		var a := 1.0
		if k < 0.0:
			a = 0.0
		elif k < 0.20000000298023224:
			a = F32.mul(k, 5.0)
		elif k < 0.6000000238418579:
			a = 1.0
		else:
			var u := 1.0 if k >= 1.0 else F32.mul(F32.add(k, -0.6000000238418579), 2.500000238418579)
			a = 1.0 - F32.mul(u, u)
		var b: Rect2 = v.bounds
		var s := float(f.scale)
		var tx := F32.add(F32.sub(float(f.pos.x), b.position.x), F32.mul(F32.mul(b.size.x, -0.5), s))
		var ty := F32.add(F32.sub(float(f.pos.y), b.position.y), F32.mul(F32.mul(b.size.y, -0.5), s))
		ops.append(["font", "Visualizer::DrawFloaters"])
		var c := Color(a, a, a, a) if a > 0.0 else Color(0, 0, 0, 0)
		_quads(v.font.draw(v.ents, Transform2D(Vector2(s, 0), Vector2(0, s), Vector2(tx, ty)), _premul(c)), view2)


## A colour whose c32 gives each channel int(a x 255) (the floaters' Color4B: white x a, truncated).
static func _premul(c: Color) -> Color:
	return Color(1, 1, 1, c.a) if c.a > 0.0 else Color(0, 0, 0, 0)


func _sprite(def: String, label: String, xf: Transform2D, age: int, out: Array, color := Color.WHITE, ctl := {}) -> void:
	var r := SpriteDraw.label_range(ingame, def, label) if label != "" else Vector2i(0, 0)
	SpriteDraw.flatten(ingame, def, r.x, xf, color, age, out, ctl)


const _DEPTH := {"@depth": true}
const DRAW_GROUPS := {"dirt": 0, "ground": 1, "air": 2}


## Visualizer::EntityAdded / EntityRemoved and Update (UpdateGameObjects, UpdateEffectObjects,
## UpdateBuildTrails) for the frame: every object's sprite clock advances by the frame's time.
## EntityAdded: the hive's "anthill" stands still; a resource's sprite plays from the start (PlayAll; once if
## SpritePlayOnce); a creep's sprite (its variant drawn in the simulation) waits for its animation label; an
## effect plays (once for behaviour 0).
func _update_objects(world: GameWorld) -> void:
	var sim: Simulator = world.sim
	var dt: float = sim.frame_time
	_dt = sim.current_dt
	var seen := {}
	if not sim.hive.is_empty() and sim.hive.get("alive", true):
		_obj(sim.hive, "anthill", "hive", 0, 0.0, seen)
	# a carried resource is drawn just above its carrier (Simulator::UpdateResource: Entity+0x28 = the carrier's
	# + 0.1, kept when dropped); a new one just under the creeps (CreateResource: -0.1)
	var carrier := {}
	for c in sim.creeps:
		if c.get("alive", true) and int(c.get("carrying", 0)) != 0:
			carrier[int(c.carrying)] = c
	for r in sim.resources:
		if r.get("alive", true):
			var rd: Dictionary = sim.game.resources.get(r.kind, {})
			var o := _obj(r, String(rd.get("Sprite", "")), "res", 1, -0.10000000149011612, seen)
			if not o.is_empty() and carrier.has(int(r.id)):
				o.prio = F32.add(GameData.num(carrier[int(r.id)].def, "HeightPriority", 0.0), 0.10000000149011612)
			if not o.is_empty() and o.fresh:
				o.clock.play_all()
				o.clock.once = String(rd.get("SpritePlayOnce", "false")) == "true"
				o.fixed = String(rd.get("SpriteFixedRotation", "false")) == "true"
	for c in sim.creeps:
		if not c.get("alive", true) or c.get("zombie", false):
			continue
		var d: Dictionary = c.def
		var spr := String(d.get("Sprite", ""))
		var list: Variant = d.get("Sprites", null)
		if list is Array and (list as Array).size() > 0:
			spr = String(list[int(c.get("sprite", 0)) % (list as Array).size()])
		_obj(c, spr, "creep", int(DRAW_GROUPS.get(String(d.get("DrawGroup", "ground")), 1)),
			GameData.num(d, "HeightPriority", 0.0), seen)
	for e in sim.effects:
		if e.alive:
			var o := _obj(e, String(e.name), "fx", int(e.group), 0.0, seen)
			if not o.is_empty() and o.fresh:
				_fx_order.insert(int(e.id))
				o.clock.play_all()
				o.clock.once = int(e.behavior) == 0
	for id in _objs.keys():
		if not seen.has(id):
			if _objs[id].kind == "fx":
				_fx_order.erase(id)
			else:
				_obj_order.erase(id)
			_objs.erase(id)
	# Visualizer::EntityAdded for the game objects (hive, resources, creeps) in the order they were made
	var fresh := []
	for id in _objs:
		if _objs[id].fresh and _objs[id].kind != "fx":
			fresh.append(id)
	fresh.sort()
	for id in fresh:
		_obj_order.insert(id)
	for id in _objs:
		var o: Dictionary = _objs[id]
		o.fresh = false
		var ent: Dictionary = o.entity
		var root: SpriteClock = o.clock
		match o.kind:
			"creep":
				_creep_animation(ent, root)
			"res":
				root.done = false  # (a body hands its parts back: the simulation side makes them)
			"fx":
				pass
		root.update(dt)
		if o.kind == "fx" and root.done:
			ent.finished = true
	# the build trail's end marker
	var ts: TrailSim = sim.trail_sim
	if ts.build_trail == 0:
		_handle = null
		_handle_id = 0
	else:
		if _handle == null or _handle_id != ts.build_trail:
			_handle = SpriteClock.make(ingame, "handle")
			_handle_id = ts.build_trail
		_handle.hold(ingame.label_frame("handle", "idle" if ts.bt_state == 0 else "active"))
		var ch := _handle.first_child_at_frame(ingame)
		if ch != null:
			ch.playing = true
			ch.once = false
			ch.restart_if_done()
		_handle.update(dt)


func _obj(ent: Dictionary, spr: String, kind: String, group: int, prio: float, seen: Dictionary) -> Dictionary:
	if spr == "" or not ingame.defs.has(spr):
		return {}
	var id: int = ent.id
	seen[id] = true
	if not _objs.has(id):
		_objs[id] = {"id": id, "clock": SpriteClock.make(ingame, spr), "kind": kind, "group": group, "prio": prio,
			"entity": ent, "fresh": true, "fixed": false}
	_objs[id].entity = ent
	return _objs[id]


## Visualizer::UpdateGameObjects for a creep: a clip that played once and ended triggers "done"; the sprite stays
## on its animation label's frame and that frame's clip plays (looping, or once for attack_once), at the creep's
## animation speed for "walk" (AnimationInfo: idle 0/0, walk loop/speed, attack loop, attack_once once).
const ANIM_INFO := {"idle": [false, false], "walk": [false, true], "attack": [false, false], "attack_once": [true, false]}


func _creep_animation(c: Dictionary, root: SpriteClock) -> void:
	var ch := root.first_child_at_frame(ingame)
	if ch != null and ch.done:
		CreepSim.trigger_animation(c, "done")
	var lab := String(c.get("anim", "idle"))
	var f := ingame.label_frame(root.def_name, lab)
	if f < 0:
		return
	root.hold(f)
	var info: Array = ANIM_INFO.get(lab, [false, false])
	ch = root.first_child_at_frame(ingame)
	if ch == null:
		return
	ch.once = false
	ch.restart_if_done()
	ch.playing = true
	ch.once = info[0]
	ch.speed = float(c.get("anim_speed", 1.0)) if info[1] else 1.0


## Visualizer::Draw(group): the group's game objects by Entity+0x28 (creeps: HeightPriority), ties by id; then its effects.
func _draw_group(group: int, out: Array) -> void:
	var list := []
	for id in _objs:
		if _objs[id].group == group:
			list.append(_objs[id])
	# game objects sorted (CompareVisualGameObjects: |difference| < 1e-5 -> by id), then the effect objects in
	# the walk order of the original's unordered map (HashOrder)
	var fx := []
	for id in _fx_order.keys():
		if _objs.has(id) and _objs[id].group == group:
			fx.append(_objs[id])
	list = list.filter(func(o): return o.kind != "fx")
	list.sort_custom(func(a, b):
		if absf(a.prio - b.prio) >= 9.999999747378752e-06:
			return a.prio < b.prio
		return a.id < b.id)
	list.append_array(fx)
	for o in list:
		var e: Dictionary = o.entity
		var rot: float = 0.0 if (o.kind == "hive" or o.fixed) else float(e.get("rot", 0.0))
		var sc := 1.0
		var col := Color.WHITE
		if o.kind == "fx":
			sc = float(e.scale)
			if float(e.time) > 0.0:
				# Sprite rgba = left / time (premultiplied when drawn: rgb = a x a), with the time left before this
				# frame's decrement (evidence B: every fading splat mark of frames 5000 and 10400 to the last bit)
				var a := F32.div(F32.add(float(e.left), _dt), float(e.time))
				col = Color(a, a, a, a)
		elif o.kind == "creep":
			sc = GameData.num(e.def, "SpriteScale", 1.0)
		# an effect's quads stand at its bitmap's depth (oracle: the splat marks' z = 1); the game objects' at 0
		SpriteDraw.flatten_clock(ingame, o.clock, Transform2D(rot, Vector2(sc, sc), 0.0, e.pos), col, out, _DEPTH if o.kind == "fx" else {})


func _age(id: int) -> int:
	if not _born.has(id):
		_born[id] = frame
	return frame - int(_born[id])


func _dots(sp: Spline2D, upto: float, tex: String, color: Color, out: Array) -> void:
	var l := 0.0
	var fr := Rect2(0, 0, 4, 4)
	while l + DOT_STEP < upto:  # oracle: 14 dots on a 141.6 long trail, 13 on a 13x long one
		var p := sp.get_point(l)
		out.append([tex, fr, Vector2.ZERO, Transform2D(0.0, p - Vector2(2, 2)), color])
		l += DOT_STEP


## The draw list of one frame of `world` (GameWorld) with its Simulator, camera and tutorial.
func build(world: GameWorld, level: LevelData, at_frame: int) -> Dictionary:
	frame = at_frame
	ops = []
	_batch = 0
	var sim: Simulator = world.sim
	var cam: GameCamera = world.camera
	var z: float = cam.m_zoom
	var t: Vector2 = cam.m_t
	var view := m16(Transform2D(Vector2(z, 0), Vector2(0, z), t))
	var view2 := m16(Transform2D(Vector2(2 * z, 0), Vector2(0, 2 * z), 2 * t))
	var screen2 := m16(Transform2D(Vector2(2, 0), Vector2(0, 2), Vector2.ZERO))
	var backdrop := level.xml.value("BackdropTexture", "Backdrops/dirt01.png")
	ops.append(["fill", backdrop, 0, 0, [-1.0, -1.0, 481.0, 322.0], 0.0, 0xFFFFFFFF, view])
	if statics.is_empty():
		build_statics(level.xml.value("Sprite", "level1"))
	ops.append(["static", "ground", 1, view])
	_update_objects(world)
	_update_floaters(sim)
	# World::Draw (0x2bbe..): Visualizer::Draw(group 0: dirt), the creep trails under the ground creeps,
	# Draw(1: ground), the parallax layers, DrawShadows, Draw(2: air) through the parallax effect, Draw(3) with an
	# identity view, the creep trails' second pass, the build trails, DrawBars, DrawInterfaces, DrawFloaters
	_begin(view, "World::Draw")
	var q := []
	_draw_group(0, q)
	_quads(q, view2)
	_begin(view, "Visualizer::DrawCreepTrailsInternal")
	q = []
	for tr in sim.trail_sim.creep_trails:
		if tr.get("main") is Spline2D and not tr.get("gone", false):
			var shown: float = tr.get("shown", tr.main.total_length()) if tr.retracting else tr.main.total_length()
			_dots(tr.main, shown, "Textures/path_dot_%s[4444].png" % tr.kind, Color(1, 1, 1, 180.0 / 255.0), q)
	_quads(q, view2)
	_begin(view, "World::Draw")
	q = []
	_draw_group(1, q)
	_quads(q, view2)
	# parallax layers
	var centre := (CENTRE - t) / z
	var depth := FOCAL / z
	ops.append(["static", "parallax", 1, [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -centre.x, -centre.y, -depth, 1.0]])
	_begin(view, "World::Draw (DrawShadows)")
	# the air group: QuadBatch::Begin(identity view, the parallax effect): its sprites stand 1 unit above the ground
	# (model z = 1) and AddEntry's matrix is System::UpdateProjection's perspective x the parallax view
	_begin(IDENTITY, "World::Draw")
	q = []
	_draw_group(2, q)
	var persp := [320.0, 0.0, 0.0, 0.0, 0.0, 320.0, 0.0, 0.0, -480.0, -320.0, -1.0, -1.0,
		-320.0 * centre.x + 480.0 * depth, -320.0 * centre.y + 320.0 * depth, depth, depth]
	for e in q:
		if e.size() > 5:
			e[5] = 1.0
		else:
			e.append(1.0)
	_quads(q, persp)
	_begin(IDENTITY, "World::Draw")
	_begin(view, "Visualizer::DrawCreepTrailsInternal")
	# build trail
	_begin(view, "Visualizer::DrawBuildTrails")
	q = []
	var ts: TrailSim = sim.trail_sim
	if ts.build_trail != 0:
		var len := ts.bt_spline.total_length() if ts.bt_spline.table.size() > 0 else 0.0
		if len > 0.0:
			_dots(ts.bt_spline, len, "Textures/path_dot[4444].png", Color.WHITE, q)
		# the end marker: the "handle" sprite at the end point, 1 / zoom big, on its "idle" frame while the finger
		# draws and "active" (a pulsing clip) while it waits (Visualizer::UpdateBuildTrails)
		if _handle != null:
			var s := ts.bt_reach
			SpriteDraw.flatten_clock(ingame, _handle, Transform2D(0.0, Vector2(s, s), 0.0, ts.end_point()), Color.WHITE, q, {"@depth": true})
	_quads(q, view2)
	# health bars (PrimitiveBatch, world view)
	ops.append(["pbegin", 1, view])
	_bars()
	_begin(view, "Visualizer::DrawInterfaces")
	q = []
	var tut: Tutorial = sim.tutorial
	var itf_seen := {}
	for itf in sim.interfaces:
		var s := 1.0 / z
		var xf := Transform2D(0.0, Vector2(s, s), 0.0, itf.pos)
		if itf.kind == "trail_menu":
			var ctl := {"@depth": true, "@items": true}
			var states := {}
			for k in ["worker", "soldier", "spitter"]:
				states["button_" + k] = "idle" if sim.unit_enabled(k) else "inactive"
				ctl["button_%s/label_arrow" % k] = k in _flag_targets(tut, "BlinkTrailMenu")
			states["button_cancel"] = "idle"
			# its sprite tree plays from its creation (PlayAll), each button held on its state's frame; the arrows'
			# clips run on their float clocks (the oracle's arrow is a frame behind an integer count by frame 1500)
			itf_seen[itf.id] = true
			if not _itf_clocks.has(itf.id):
				var c := SpriteClock.make(ingame, "trailmenu")
				c.play_all()
				_itf_clocks[itf.id] = c
			var clk: SpriteClock = _itf_clocks[itf.id]
			var insts: Array = ingame.defs["trailmenu"].instances
			for i in insts.size():
				if states.has(insts[i].name):
					clk.kids[i].hold(SpriteDraw.label_range(ingame, insts[i].def, states[insts[i].name]).x)
					# an arrow shown (BlinkTrailMenu) starts its clip over
					var bi: Array = ingame.defs[insts[i].def].instances
					for j in bi.size():
						if String(bi[j].name).begins_with("label_arrow"):
							var key := "%d/%s" % [itf.id, insts[i].name]
							var on: bool = ctl.get("%s/label_arrow" % insts[i].name, false)
							if on and not _arrow_on.get(key, false):
								clk.kids[i].kids[j].play_all()
							_arrow_on[key] = on
			if _itf_new.get(itf.id, true):
				_itf_new[itf.id] = false
			else:
				clk.update(_dt)
			SpriteDraw.flatten_clock(ingame, clk, xf, Color.WHITE, q, ctl)
		elif itf.kind == "delete":
			SpriteDraw.flatten(ingame, "button_delete", 0, xf, Color.WHITE, _age(itf.id), q, {"@depth": true})
	_quads(q, view2, 4)
	for id in _itf_clocks.keys():
		if not itf_seen.has(id):
			_itf_clocks.erase(id)
			_itf_new.erase(id)
	_draw_floaters(view, view2)
	# TutorialSystem::Draw -> TutorialMenu::Draw: the black panel behind the message (a PrimitiveBatch with the
	# ScreenScaleX matrix; its view is an uninitialised stack matrix in the original), then the menu
	# Once the tutorial is over the menu stays drawn where its outro leaves it (content 75 up, off the screen) with
	# no text typed (oracle: frames 8400, 9573, 10400). TODO: the intro / outro in between (the menu's sprite clocks).
	var tm := {}
	if tut.menu_shown and tut.steps.has(tut.step):
		var c := tut.chr if tut.chr != Tutorial.NONE else int(_tut_last.get("chr", -1))
		tm = {"text": String(_text.get(tut.steps[tut.step].key, "")), "chr": c, "close": tut.next_enabled(),
			"count": tut.shown, "dy": 0.0, "slide": tut.slide}
		_tut_last = tm.duplicate()
	elif not _tut_last.is_empty():
		tm = _tut_last.duplicate()
		tm.count = 0
		tm.dy = -75.0
		tm.slide = 0.0
	if _close_clock != null and (tut.menu_shown or not _tut_last.is_empty()):
		_close_clock.update(_dt)
	if not tm.is_empty():
		q = []
		var root := Vector2(240.0 + 3.0517578125e-05, 160.0 + tm.dy)
		var bg := _tutorial_menu(tm, root, q)
		ops.append(["pbegin", 1, [2.000000238418579, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0]])
		ops.append(["pview", IDENTITY])
		ops.append(["prect", [bg.position.x, bg.position.y, bg.size.x, bg.size.y], 0xff000000])
		_begin(IDENTITY, "AbstractMenu::Draw (TutorialMenu)")
		_quads(q.filter(func(e): return e is Array), screen2)
		for lb in q.filter(func(e): return e is Dictionary):
			_label_at(lb.box, BmFont.get_font("white_small"), lb.text, 7, Color.WHITE, screen2, lb.count)
	# UserInterface::Draw -> Toolbar::Draw: the toolbar menu and its text fields, the top-right menu (ui_top), the
	# banner (ToolbarBanner: its black band and text) and the simple banner (the last ten seconds' countdown)
	_begin(view, "UserInterface::Draw")
	_toolbar(sim, screen2, tut.has_flag("HideToolbar"))
	_begin(IDENTITY, "AbstractMenu::Draw (ui_top)")
	q = []
	_sprite("ui_top", "iphone", Transform2D(0.0, Vector2(240, 160)), frame, q, Color.WHITE, {"@depth": true})
	_quads(q, screen2)
	_begin(IDENTITY, "Toolbar::Draw")
	_banners(sim, screen2)
	return {"level": level.name, "frame": frame, "screen": [480, 320], "pixels": [960, 640],
		"statics": statics, "ops": ops}


## TutorialMenu: menu_popup's iphone layout at its root, only the current character's close-up, the button_close
## moved to x = 481 - 32, and the message typed so far in the label_popup_text box.
func _tutorial_menu(m: Dictionary, root: Vector2, out: Array) -> Rect2:
	var bg := Rect2()
	var chars := ["worker", "soldier", "spitter", "bomber", "queen"]
	var want: String = "label_character_" + (chars[m.chr] if m.chr >= 0 and m.chr < chars.size() else "")
	var pop := "menu_popup"
	var f := ingame.label_frame(pop, "iphone")
	for inst in ingame.defs[pop].instances:
		if f < inst.start or f > inst.end:
			continue
		var base := root + Vector2(inst.x, inst.y)
		for i2 in ingame.defs[inst.def].instances:  # menu_popup_iphone -> idle
			if i2.start != 0:
				continue
			for i3 in ingame.defs[i2.def].instances:  # -> content
				var cpos: Vector2 = base + Vector2(i2.x + i3.x, i2.y + i3.y)
				for item in ingame.defs[i3.def].instances:
					var n: String = item.name
					if n.begins_with("label_character_") and n != want:
						continue
					if n == "label_popup_bg":
						bg = _shape_box(item.def, Transform2D(0.0, cpos + Vector2(item.x, item.y)))
						continue
					if n == "button_yes" or n == "button_no":
						continue
					if n == "button_close" and not m.close:
						continue
					var p: Vector2 = cpos + Vector2(item.x, item.y)
					if n.begins_with("label_character_"):  # the close-up slides in from 88 units left (+0xa0)
						p.x = F32.add(p.x, F32.mul(-88.0, F32.sub(1.0, m.slide)))
					if n == "button_close":
						p.x = 481 - 32
					if n == "label_popup_text":
						out.append({"box": _shape_box(item.def, Transform2D(0.0, p)), "text": m.text, "count": m.count})
						continue
					var n0 := out.size()
					if n == "button_close":
						# its pulse clip runs on the menu's clock, which stands still while the panel is hidden
						if _close_clock == null:
							_close_clock = SpriteClock.make(ingame, item.def)
							_close_clock.play_all()
							_close_clock.hold(0)
						SpriteDraw.flatten_clock(ingame, _close_clock, Transform2D(0.0, p), Color.WHITE, out, {"@depth": true})
						continue
					SpriteDraw.flatten(ingame, item.def, 0, Transform2D(0.0, p), Color.WHITE, frame, out, {"@depth": true})
					if SpriteDraw.is_bitmap(item.def) and out.size() > n0:
						out[n0].append(float(item.depth))
	return bg


## The `Target`s of a tutorial flag that is up (BlinkTrailMenu: a trail menu button; BlinkToolbar: an arrow).
func _flag_targets(tut: Tutorial, name: String) -> Array:
	var out := []
	for w in tut.flags:
		if w.name == name and w.data is Dictionary and w.data.has("Target"):
			out.append(String(w.data.Target))
	return out


## The toolbar (menu "ui", iphone layout): each unit button idle, or disabled while its kind is locked, the arrow a
## BlinkToolbar flag names; then its text fields (LabelMenuItem, in the menu's item order): each button's count of
## ants in the hive and food price, the score (shown while no tutorial runs), the food and the wave counters.
## SetText alignments (oracle log, tools/oracle/draw_frames.py): counts 0, titles 3, values 7, prices 6.
func _toolbar(sim: Simulator, view2: Array, hidden := false) -> void:
	var f := ingame.label_frame("ui", "iphone")
	var ctl := {"@depth": true, "@items": true}
	for k in ["worker", "soldier", "spitter", "bomber"]:
		ctl["button_" + k] = "idle" if sim.unit_enabled(k) else "disabled"
	for t in _flag_targets(sim.tutorial, "BlinkToolbar"):
		ctl[t] = true
	var root := Transform2D(0.0, Vector2(240, 160))
	var out := []
	_begin(IDENTITY, "AbstractMenu::Draw (Toolbar)")
	if not hidden:
		SpriteDraw.flatten(ingame, "ui", f, root, Color.WHITE, frame, out, ctl)
	# the wave bar ($sym_465, 119 wide): cut to the current wave's elapsed share (spawn clock - its start) / its
	# length (oracle: 56.987 at frame 5000, 116.509 at 10400, 0 while the spawn system is frozen)
	var waves: Array = sim.spawns.waves
	var share := 0.0
	if waves.size() > 0:
		var wv: Dictionary = waves[mini(sim.spawns.wave_index, waves.size() - 1)]
		if float(wv.length) > 0.0:
			share = clampf((sim.spawns.time - float(wv.start)) / float(wv.length), 0.0, 1.0)
	# its colour (Toolbar::Update, item +0x9c): (0.63, 0, 0) - the oracle's 0xff0000a0 - and past 85 % a pulse
	# towards orange: v = 0.5 + 0.5 sin(10 t), colour (v + (1 - v) 0.63, v / 4, 0). t is the time since the game
	# started (UpdateInfo+4: the boot frame / 60); the port counts from the level's start plus BOOT_FRAMES.
	var bar_col := Color(0.63, 0.0, 0.0, 1.0)
	if share > 0.85:
		var v := 0.5 + 0.5 * sin(10.0 * float(frame + BOOT_FRAMES) / 60.0)
		bar_col = Color(v + (1.0 - v) * 0.63, v * 0.25, 0.0, 1.0)
	for i in out.size():
		var fr := Atlas.frame("$sym_465[4444]")
		if out[i][1] == fr[1]:
			out[i][1] = Rect2(fr[1].position, Vector2(fr[1].size.x * share, fr[1].size.y))
			out[i][4] = bar_col
	_quads(out, view2)
	var boxes := {}
	_find_boxes("ui", f, root, boxes)
	var small := BmFont.get_font("white_small")
	var bold := BmFont.get_font("white_small_bold")
	# a hidden toolbar (HideToolbar) still draws its text fields, in colour 0 (oracle, frame 300), a locked kind's too
	var shown := Color(0, 0, 0, 0) if hidden else Color.WHITE
	for k in ["worker", "soldier", "spitter", "bomber"]:
		var c := shown if sim.unit_enabled(k) else Color(0, 0, 0, 0)
		_label(boxes, "button_%s/label_%s_unitcount" % [k, k], small, str(sim.owned.get(k, 0)), 0, c, view2)
		_label(boxes, "button_%s/label_%s_cost" % [k, k], bold, str(int(GameData.num(sim.game.creeps[k], "Cost", 0.0))), 6, c, view2)
	var n_waves: int = waves.size()
	if not sim.tutorial.menu_shown:  # Toolbar::ShowScore(not TutorialSystem::IsActive)
		_label(boxes, "label_score", BmFont.get_font("white_menu_medium"), str(sim.score), 7, shown, view2)
		_label(boxes, "label_score_title", small, _text.get("game_ui_score", "Score:"), 3, shown, view2)
	_label(boxes, "label_resources_text", bold, str(sim.food), 7, shown, view2)
	_label(boxes, "label_resources", small, _text.get("game_ui_resources", "Food:"), 3, shown, view2)
	_label(boxes, "label_wave", bold, "%d/%d" % [mini(sim.spawns.wave_index + 1, n_waves), n_waves], 7, shown, view2)
	_label(boxes, "label_wave_text", small, _text.get("game_ui_wave", "wave"), 3, shown, view2)


## The text field named `key` (an instance path's end) of a box table.
func _label(boxes: Dictionary, key: String, font: BmFont, text: String, align: int, color: Color, view2: Array) -> void:
	for path in boxes:
		if path == key or String(path).ends_with("/" + key):
			_label_at(boxes[path], font, text, align, color, view2)
			return


## LabelMenuItem: SetText lays the text out in its box (FontLayout::CreateMultiline, line alignment 0); Draw
## (0x29b660) aligns it again in (0, 0, box size) and draws it, scale s, through the matrix
## (lb.w / 2 - lb.x + box.x - lb.w / 2 s, lb.h / 2 - lb.y + box.y - lb.h / 2 s), lb the layout's bounds: a
## QuadBatch::Begin (identity view), the font mark, a quad per glyph (the first `count`; -1 all).
func _label_at(box: Rect2, font: BmFont, text: String, align: int, color: Color, view2: Array, count := -1, s := 1.0) -> void:
	if text == "":
		return
	var ents := font.create_multiline(text, box, align, 0)
	font.align_entries(ents, Rect2(Vector2.ZERO, box.size), align, 0)
	var lb := font.bounds(ents)
	var tx := F32.add(F32.add(F32.sub(F32.mul(lb.size.x, 0.5), lb.position.x), box.position.x), F32.mul(F32.mul(lb.size.x, -0.5), s))
	var ty := F32.add(F32.add(F32.sub(F32.mul(lb.size.y, 0.5), lb.position.y), box.position.y), F32.mul(F32.mul(lb.size.y, -0.5), s))
	_begin(IDENTITY, "LabelMenuItem::Draw")
	ops.append(["font", "LabelMenuItem::Draw"])
	_quads(font.draw(ents, Transform2D(Vector2(s, 0), Vector2(0, s), Vector2(tx, ty)), color, count), view2)


## The screen box of a definition's `bounds` shape through a transform.
func _shape_box(def: String, t: Transform2D) -> Rect2:
	var pts := ingame.shape_points(def, "bounds")
	if pts.size() < 3:
		return Rect2(t.origin, Vector2.ZERO)
	var r := Rect2(t * pts[0], Vector2.ZERO)
	for q in pts:
		r = r.expand(t * q)
	return r


## Toolbar's banners, driven as Simulator::Update drives them: ToolbarBanner shows "Final Wave" when the last wave
## starts (Simulator::NewWave) and "20 seconds left" when the level's time left (SpawnSystem::GetTotalTimeLeft)
## rounds to 20 (Toolbar::SetTimeLeft); ToolbarSimpleBanner (ui_banner2) counts the last ten seconds.
## ToolbarBanner::Draw: a PrimitiveBatch (identity) rect over label_banner_bg's box in colour (0, 0, 0, its sprite
## alpha), then the menu (ui_banner) and the simple banner's menu.
## TODO: the banners' intro / outro animations (the menus' sprite clocks); drawn here in their resting state
## before the first Show (ui_banner idle) and after the outro (its last frame, alpha 0).
func _banners(sim: Simulator, view2: Array) -> void:
	var waves: Array = sim.spawns.waves
	if waves.size() > 0:
		if sim.spawns.wave_index == waves.size() - 1 and _last_wave != sim.spawns.wave_index:
			_banner_text = _text.get("game_ui_finalwave", "Final Wave")
		_last_wave = sim.spawns.wave_index
		var last: Dictionary = waves[waves.size() - 1]
		var left := maxf(0.0, F32.sub(F32.add(float(last.start), float(last.length)), sim.spawns.time))
		var n := int(ceilf(left) + 0.5)
		if n == 20 and _time_left != 20:
			_time_left = 20
			_banner_text = _text.get("game_ui_shorttime", "20 seconds left")
		if left <= 10.0 and n != _time_left and n != 0:
			_time_left = n
			_simple_text = str(n)
	var root := Transform2D(0.0, Vector2(240, 160))
	var shown := _banner_text != ""
	var bg := _menu_item_box("ui_banner", "ui_banner_outro" if shown else "ui_banner_idle", "label_banner_bg", 28 if shown else 0, root)
	ops.append(["pbegin", 1, IDENTITY])
	ops.append(["prect", [bg.position.x, bg.position.y, bg.size.x, bg.size.y], 0])
	_begin(IDENTITY, "AbstractMenu::Draw (ToolbarBanner)")
	if shown:
		var box := _menu_item_box("ui_banner", "ui_banner_outro", "label_banner", 28, root)
		_label_at(box, BmFont.get_font("white_menu_big"), _banner_text, 0, Color(0, 0, 0, 0), view2)
	_begin(IDENTITY, "AbstractMenu::Draw (ToolbarSimpleBanner)")
	if _simple_text != "":
		var box := _menu_item_box("ui_banner2", "ui_banner2_idle", "label_banner", 0, root)
		_label_at(box, BmFont.get_font("white_menu_big"), _simple_text, 0, Color(0, 0, 0, 0), view2)


## The box of a text field of a menu state (a child clip of the menu's sprite) at a frame of that clip: the
## field's instance position plus its key's, its scale times its key's, over its `bounds` shape.
func _menu_item_box(menu: String, state: String, item: String, f: int, root: Transform2D) -> Rect2:
	for inst in ingame.defs[menu].instances:
		if inst.def != state:
			continue
		var t := root * Transform2D(inst.rot, Vector2(inst.sx, inst.sy), 0.0, Vector2(inst.x, inst.y))
		for it in ingame.defs[state].instances:
			if it.name != item or f < it.start or f > it.end:
				continue
			var k := SceneFile.key_at(it.keys, f)
			var pos := Vector2(it.x + k.get("x", 0.0), it.y + k.get("y", 0.0))
			var sc := Vector2(it.sx * k.get("sx", 1.0), it.sy * k.get("sy", 1.0))
			return _shape_box(it.def, t * Transform2D(it.rot + k.get("rot", 0.0), sc, 0.0, pos))
	return Rect2()


## The screen boxes of the label_* text fields under a sprite (their `bounds` shape through the transforms), by
## instance path below the first two levels ("button_worker/label_worker_cost", "label_resources").
func _find_boxes(def: String, frame_no: int, xf: Transform2D, boxes: Dictionary, path := "") -> void:
	for inst in ingame.defs[def].instances:
		if frame_no < inst.start or frame_no > inst.end:
			continue
		var t := xf * Transform2D(inst.rot, Vector2(inst.sx, inst.sy), 0.0, Vector2(inst.x, inst.y))
		var p: String = inst.name if path == "" or path.begins_with("$") else path + "/" + inst.name
		var child: Dictionary = ingame.defs.get(inst.def, {})
		if child.is_empty():
			continue
		if String(inst.name).begins_with("label_"):
			var pts := ingame.shape_points(inst.def, "bounds")
			if pts.size() >= 3:
				var r := Rect2(t * pts[0], Vector2.ZERO)
				for q in pts:
					r = r.expand(t * q)
				boxes[p] = r
			continue
		_find_boxes(inst.def, 0, t, boxes, p)
