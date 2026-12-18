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
			[q[2].x, q[2].y], flags, m16(q[3]), view2])


func _sprite(def: String, label: String, xf: Transform2D, age: int, out: Array, color := Color.WHITE) -> void:
	var r := SpriteDraw.label_range(ingame, def, label) if label != "" else Vector2i(0, 0)
	SpriteDraw.flatten(ingame, def, r.x, xf, color, age, out)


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
			_objs.erase(id)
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
		SpriteDraw.flatten_clock(ingame, o.clock, Transform2D(rot, Vector2(sc, sc), 0.0, e.pos), col, out)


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
	# World::Draw: Visualizer::Draw(group 0: dirt), the creep trails under the ground creeps, Draw(1: ground),
	# the parallax layers, Draw(2: air)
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
	ops.append(["static", "parallax", 1, [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -centre.x, -centre.y, -FOCAL / z, 1.0]])
	_begin(view, "World::Draw")
	q = []
	_draw_group(2, q)
	_quads(q, view2)
	# build trail, interfaces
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
			SpriteDraw.flatten_clock(ingame, _handle, Transform2D(0.0, Vector2(s, s), 0.0, ts.end_point()), Color.WHITE, q)
	_quads(q, view2)
	_begin(view, "Visualizer::DrawInterfaces")
	q = []
	var tut: Tutorial = sim.tutorial
	for itf in sim.interfaces:
		var s := 1.0 / z
		var xf := Transform2D(0.0, Vector2(s, s), 0.0, itf.pos)
		if itf.kind == "trail_menu":
			var ctl := {}
			for k in ["worker", "soldier", "spitter"]:
				ctl["button_" + k] = "idle" if sim.unit_enabled(k) else "inactive"
				ctl["button_%s/label_arrow" % k] = k in _flag_targets(tut, "BlinkTrailMenu")
			ctl["button_cancel"] = "idle"
			SpriteDraw.flatten(ingame, "trailmenu", 0, xf, Color.WHITE, _age(itf.id), q, ctl)
		elif itf.kind == "delete":
			SpriteDraw.flatten(ingame, "button_delete", 0, xf, Color.WHITE, _age(itf.id), q)
	_quads(q, view2, 4)
	# menus (screen units)
	if tut.menu_shown and tut.steps.has(tut.step):
		_begin(screen2, "AbstractMenu::Draw (TutorialMenu)")
		q = []
		var root := Vector2(240.0 + 3.0517578125e-05, 160.0)
		_tutorial_menu(tut, root, q)
		_quads(q, screen2)
	_begin(screen2, "AbstractMenu::Draw (Toolbar)")
	q = []
	# a hidden toolbar (HideToolbar) still draws its text fields, in colour 0 (oracle, frame 300: the 12 labels'
	# glyphs at their places, transparent) and none of its sprites
	_toolbar(sim, q, tut.has_flag("HideToolbar"))
	_sprite("ui_top", "iphone", Transform2D(0.0, Vector2(240, 160)), frame, q)
	_quads(q, screen2)
	return {"level": level.name, "frame": frame, "screen": [480, 320], "pixels": [960, 640],
		"statics": statics, "ops": ops}


## TutorialMenu: menu_popup's iphone layout at its root, only the current character's close-up, the button_close
## moved to x = 481 - 32, and the message typed so far in the label_popup_text box.
func _tutorial_menu(tut: Tutorial, root: Vector2, out: Array) -> void:
	var st: Dictionary = tut.steps[tut.step]
	var chars := ["worker", "soldier", "spitter", "bomber", "queen"]
	var want: String = "label_character_" + (chars[tut.chr] if tut.chr < chars.size() else "")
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
					if n == "button_yes" or n == "button_no" or n == "label_popup_bg":
						continue
					if n == "button_close" and not tut.next_enabled():
						continue
					var p: Vector2 = cpos + Vector2(item.x, item.y)
					if n == "button_close":
						p.x = 481 - 32
					if n == "label_popup_text":
						var text := String(_text.get(st.key, "")).to_utf8_buffer().slice(0, tut.shown).get_string_from_utf8()
						out.append_array(BmFont.get_font("white_small").layout(text, p, 363.0, Color.WHITE, 0, 65.0))
						continue
					SpriteDraw.flatten(ingame, item.def, 0, Transform2D(0.0, p), Color.WHITE, frame, out)


## The `Target`s of a tutorial flag that is up (BlinkTrailMenu: a trail menu button; BlinkToolbar: an arrow).
func _flag_targets(tut: Tutorial, name: String) -> Array:
	var out := []
	for w in tut.flags:
		if w.name == name and w.data is Dictionary and w.data.has("Target"):
			out.append(String(w.data.Target))
	return out


## The toolbar (menu "ui", iphone layout): each unit button idle, or disabled while its kind is locked, the arrow a
## BlinkToolbar flag names; then its text fields (LabelMenuItem): the wave and food counters, and each enabled unit
## button's count of ants in the hive and food price. A field's lines are centred in its box (the `bounds` shape);
## the titles ("wave", "Food:") end at the box's right edge, the values start at its left, the counts are centred
## (as the oracle's glyphs sit at frame 1500).
func _toolbar(sim: Simulator, out: Array, hidden := false) -> void:
	var f := ingame.label_frame("ui", "iphone")
	var ctl := {}
	for k in ["worker", "soldier", "spitter", "bomber"]:
		ctl["button_" + k] = "idle" if sim.unit_enabled(k) else "disabled"
	for t in _flag_targets(sim.tutorial, "BlinkToolbar"):
		ctl[t] = true
	var root := Transform2D(0.0, Vector2(240, 160))
	var start := out.size()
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
	# towards orange: v = 0.5 + 0.5 sin(10 t), colour (v + (1 - v) 0.63, v / 4, 0). t is the update's running time
	# (UpdateInfo+4); the port uses the frame count x 1/60 (not compared with the oracle's yet).
	var bar_col := Color(0.63, 0.0, 0.0, 1.0)
	if share > 0.85:
		var v := 0.5 + 0.5 * sin(10.0 * float(frame) / 60.0)
		bar_col = Color(v + (1.0 - v) * 0.63, v * 0.25, 0.0, 1.0)
	for i in range(start, out.size()):
		var fr := Atlas.frame("$sym_465[4444]")
		if out[i][1] == fr[1]:
			out[i][1] = Rect2(fr[1].position, Vector2(fr[1].size.x * share, fr[1].size.y))
			out[i][4] = bar_col
	var boxes := {}
	_find_boxes("ui", f, root, boxes)
	var small := BmFont.get_font("white_small")
	var bold := BmFont.get_font("white_small_bold")
	var label_start := out.size()
	# LabelMenuItem order as the oracle draws them: each button's count and price (a locked kind's in colour 0),
	# then the food value and title, then the wave value and title
	for k in ["worker", "soldier", "spitter", "bomber"]:
		var c := Color.WHITE if sim.unit_enabled(k) else Color(0, 0, 0, 0)
		_label(out, boxes, "button_%s/label_%s_unitcount" % [k, k], small, str(sim.owned.get(k, 0)), 1, c)
		_label(out, boxes, "button_%s/label_%s_cost" % [k, k], bold, str(int(GameData.num(sim.game.creeps[k], "Cost", 0.0))), 0, c, true)  # the "+" is in the button art
	var n_waves: int = waves.size()
	_label(out, boxes, "label_resources_text", bold, str(sim.food), 0)
	_label(out, boxes, "label_resources", small, _text.get("game_ui_resources", "Food:"), 2)
	_label(out, boxes, "label_wave", bold, "%d/%d" % [mini(sim.spawns.wave_index + 1, n_waves), n_waves], 0)
	_label(out, boxes, "label_wave_text", small, _text.get("game_ui_wave", "wave"), 2)
	if not sim.tutorial.menu_shown:  # the score shows where the tutorial panel is not (oracle: frame 10400)
		_label(out, boxes, "label_score", BmFont.get_font("white_menu_medium"), str(sim.score), 0)
		_label(out, boxes, "label_score_title", small, _text.get("game_ui_score", "Score:"), 2)
	if hidden:
		for i in range(label_start, out.size()):
			out[i][4] = Color(0, 0, 0, 0)


## align: 0 left, 1 centred, 2 right; bottom: the line sits on the box's bottom (the prices) instead of centred.
func _label(out: Array, boxes: Dictionary, key: String, font: BmFont, text: String, align: int, color := Color.WHITE, bottom := false) -> void:
	for path in boxes:
		if path == key or String(path).ends_with("/" + key):
			var b: Rect2 = boxes[path]
			var w := font.text_width(text) + 0.5
			var x := b.position.x if align == 0 else (b.end.x - w if align == 2 else b.position.x + (b.size.x - w) / 2)
			if bottom:
				out.append_array(font.layout(text, Vector2(x, b.end.y - font.line_height / 2), 0.0, color))
			else:
				out.append_array(font.layout(text, Vector2(x, b.position.y), 0.0, color, 0, b.size.y))
			return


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
