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
## The wave bar's pulse is one frame behind Toolbar::Update's time ((boot frame + 1) / 60): every oracle frame from
## 10476 to 10670 fits (frame + 316) / 60 and none (frame + 317) / 60 (10400, the earlier check, fits both).
var boot_frames := 316  # level frame 0 is boot frame 316 (a level started from the oracle's main menu); set by the game flow
const IDENTITY := [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0]

var ingame: SceneFile
var levels: SceneFile
var statics := {}  # "ground" / "parallax" -> [entries in the oracle's StaticBatch format]
var ops: Array = []
var frame := 0
var _batch := 0
## Smooth motion (Painter / Smoother): with keys_on the list carries two extra fields, "keys" (op index -> a stable
## identity of what the op draws: the entity id and the quad's place in its sprite) and "cam" (the camera's zoom and
## translation), so the painter can blend two ticks' lists. Off everywhere the lists are compared or recorded, so
## those lists are exactly the original's.
var keys_on := false
var _okeys := {}
var _ks: Array = []  # the keys of the quads being collected (parallel to the list _quads gets next)
var _born := {}  # entity id -> frame first drawn (interfaces and menus: their clocks are not ported yet)
## The Visualizer's game and effect objects (their clocks, the draw groups' order, their quads, the shadows, the
## health bars and the creep trails' dots) are DrawCore's (native/src/draw_core.cpp): the same work in C++.
var _core := DrawCore.new()
var _dt := 0.0  # the frame time of the last update
var _fl_order := HashOrder.new()  # the floater map's walk order (Visualizer+0xd0: DrawFloaters)
var _floaters := {}  # floater id -> {layout entries, bounds}
var _banner_text := ""  # ToolbarBanner's text (Toolbar::Show*Banner)
var _simple_text := ""  # ToolbarSimpleBanner's text (the countdown)
var _world: GameWorld = null
var _ui: DrawMenu = null  # Toolbar (ui; GameMenu in C++: DrawCore.make_menu)
var _banner: DrawMenu = null  # ToolbarBanner (ui_banner)
var _larvae: Array = []  # Toolbar+0xd8: an "icon_foodlarva" sprite per milk larva brought home
var _generator_ticks := 0
var _food_seen := -1  # Toolbar+0xe8, the food last shown
var _food_pulse := 0.0  # Toolbar+0xf8
var _food_scale := 1.0  # the food label's text scale (LabelMenuItem+0x48)
var _simple: DrawMenu = null  # ToolbarSimpleBanner (ui_banner2)
var _simple_hold := 0.0  # ToolbarSimpleBanner+0x7c
var _time_left := 0  # Toolbar+0xf0: the last whole second SetTimeLeft showed
var _last_wave := -1
var _itf_clocks := {}  # trail menu id -> SpriteClock
var _tut_menu: DrawMenu = null  # TutorialMenu (menu_popup)
var _tut_last := {}  # the tutorial menu's text (TutorialMenu::SetText)
var _tut_prev := {}  # the tutorial's state the menu's next Update sees
var _tut_count := 0  # the message's characters typed so far, as the menu's last Update set them
var _vslide := 0.0  # the close-up's slide as the menu sees it (TutorialSystem+0xa0, see _tutorial_update)
var _frame_time := 0.0  # the World's frame time (menus run on it; 0 while the loading overlay holds the game)
var _handle: SpriteClock = null  # the build trail's end marker (VisualBuildTrail+8)
var _handle_id := 0
var _text := {}
## PC play (PcGame): drawing added after the toolbar's text fields (vis, sim, hidden) and after the interfaces (vis,
## sim, view2, zoom): the key hints. Unset otherwise, so the draw lists stay the original's.
var pc_toolbar_extra: Callable
var pc_interfaces_extra: Callable
## The won screen (GameWonMenu, World+0xa4 once made) and the System's screen transition (System::UpdateTransition:
## the fade to black, 0.2375 s, before the next screen).
var won: WonMenu = null
## The other World menus at World+0xa4 (StartMenu): the pause menu (World::DoPause) and the game over menu (made by
## World::Update once the hive is destroyed): a MenuScreen run as the won screen is (the real time first, everything
## after it a zero time; drawn last in World::Draw; it takes the World's input alone). lost_menu makes the game over
## menu (LevelMenus); without it none comes (the tests of the simulation alone).
var world_menu: MenuScreen = null
var lost_menu: Callable
const LOST_MENU_UPDATES := 2  # updates after the hive's destruction before the game over menu comes
var won_data := {}  # GameWonMenu::MenuData for the won screen (Campaign.won_data unless the game sets it)
var best_score := 0  # the level's best score before this game (SessionSystem::GetScore; the stars earned before)
var _ui_dt := 0.0  # UserInterface::Update's time: 0 once a World menu (+0xa4) runs
## UserInterface's pointers (+0x1c, a vector of Pointer: id, sprite, position, time left): the markers at the screen's
## edge pointing at a boss creep (CreepDefinition WarningPointer: "boss_cursor") or at an Infinity event's spawn
## ("warning_cursor"). Each: {id, creep (0 for none), clock (the sprite), pos (+0xc: what UserInterface::Update
## sees), pend (what Simulator::UpdatePointer stored in this frame's update), spos (the sprite's place, +0x10), time}.
var _pointers: Array = []
var _pointer_next := 1  # UserInterface+0x18 (the constructor's 1)
var _pointer_creeps := {}  # creep id -> true once CreateCreep gave it a pointer (the creep's +0x128)
## Widescreen (main.gd: Wide.margin, screen units): the visible area reaches this far past the original screen on each
## side, so the pointers stand at the real window's edge. Zero (the original's rect) under the checks.
var edge_margin := Vector2.ZERO
## Globals::GetNormalizedScreenArea (x, y, w + ScreenTranslationX / ScreenScaleX, h) for the damage flash (oracle,
## level 11 frame 2453: from (-1, -1) to (479.99997, 321))
const FLASH_AREA := Rect2(-1.0, -1.0, 480.9999694824219, 322.0)
var _bar_share := 0.0  # the wave bar's share drawn last frame (its colour follows it)
var _hive_flash := 0.0  # Toolbar+0x100: the red damage flash's strength, counting down in seconds
var _ui_top_age := 0  # ui_top's clip place (frames)
var fade_state := 0  # 0 none, 2 fading out (System::StartTransition), 1 fading in
var fade_t := 0.0
var fade_alpha := 0.0
var _fade_request := false
var _paused := false  # this frame the System fades out: no World::Update
var on_fade_done: Callable  # the transition's end (the next screen)


func _init() -> void:
	ingame = SceneFile.open("Sprites/ingame.bin")
	levels = SceneFile.open("Levels/levels.bin")
	_text = Simulator.load_text("en")
	_core.setup(self, ingame.fps)


static func m16(t: Transform2D, z := 0.0) -> Array:
	return [t.x.x, t.x.y, 0.0, 0.0, t.y.x, t.y.y, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, t.origin.x, t.origin.y, z, 1.0]


## The matrices a camera of zoom z and translation t gives the world's ops: the world view, the same with the content
## scale 2 (view2), the parallax layers' view (par) and the air groups' perspective (persp). build() takes them from here
## and the smooth-motion painter makes the blended camera's from the same code.
static func camera_views(z: float, t: Vector2) -> Dictionary:
	var centre := (CENTRE - t) / z
	var depth := FOCAL / z
	return {
		"view": m16(Transform2D(Vector2(z, 0), Vector2(0, z), t)),
		"view2": m16(Transform2D(Vector2(2 * z, 0), Vector2(0, 2 * z), 2 * t)),
		"par": [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -centre.x, -centre.y, -depth, 1.0],
		"persp": [320.0, 0.0, 0.0, 0.0, 0.0, 320.0, 0.0, 0.0, -480.0, -320.0, -1.0, -1.0,
			-320.0 * centre.x + 480.0 * depth, -320.0 * centre.y + 320.0 * depth, depth, depth],
	}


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
	_ks = []
	ops.append(["begin", _batch, 1, view, who])


func _quads(quads: Array, view2: Array, flags := 0) -> void:
	var ks: Array = _ks
	_ks = []
	if ks.size() > quads.size():
		ks = []
	while not ks.is_empty() and ks.size() < quads.size():
		ks.append(-1)
	var i := 0
	var keyed := not ks.is_empty()
	var b := _batch
	# the op of each quad as [..., c32(colour), rect, origin, flags, m16(model, z), view2], its parts read once
	for q: Array in quads:
		if keyed:
			_okeys[ops.size()] = ks[i]
		i += 1
		var n := q.size()
		var r: Rect2 = q[1]
		var rp := r.position
		var rs := r.size
		var o: Vector2 = q[2]
		var t: Transform2D = q[3]
		var tx := t.x
		var ty := t.y
		var to := t.origin
		var c: Color = q[4]
		var ci: Variant = _c32s.get(c)
		if ci == null:
			ci = c32(c)
			if _c32s.size() > 4096:
				_c32s.clear()
			_c32s[c] = ci
		ops.append(["quad", b, q[0], ci, [rp.x, rp.y, rs.x, rs.y], [o.x, o.y], q[6] if n > 6 else flags,
			[tx.x, tx.y, 0.0, 0.0, ty.x, ty.y, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, to.x, to.y, float(q[5]) if n > 5 else 0.0, 1.0],
			view2])


## c32 of the colours drawn (a few dozen: white, the fades' steps): equal colours give the same Color4B
static var _c32s := {}


## What a quad's key is built from: the owner (an entity id, a floater, a trail) and the quad's place in its sprite.
## Kinds keep the owners' numbers apart.
const KEY_OBJECT := 0
const KEY_SHADOW := 1 << 40
const KEY_BAR := 2 << 40
const KEY_DOT := 3 << 40
const KEY_ITF := 4 << 40
const KEY_FLOATER := 5 << 40
const KEY_BUILD_DOT := 6 << 40


## Keys for the quads `out` got from index n0 on: owner * 512 + the quad's place (kept below 512).
func _tag(out: Array, n0: int, owner: int) -> void:
	if not keys_on:
		return
	while _ks.size() < n0:
		_ks.append(-1)
	for i in range(n0, out.size()):
		_ks.append(owner * 512 + mini(i - n0, 511))


## Visualizer::DrawBars (0x2c6d34): for each game object (the map's walk order) whose entity has a bar kind
## (Entity+0x38: 1 red - the hive and the creeps -, 2 green - the resources) and health below its maximum: a black
## bar 1.5 x its radius wide and 2 high, its top-left at (x - 0.75 r, y + 0.75 r), and over it the coloured part,
## health / maximum of the width (DrawCore.draw_bars).
func _bars() -> void:
	_core.draw_bars(ops, _okeys, keys_on)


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
	# the oracle logs every floater's FontLayout::Draw before any of their glyph quads reach QuadBatch::AddEntry
	# (frame 7030: font, font, font, then the three quads in the same walk order), so the quads wait for the walk's end
	var glyphs := []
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
		var n0 := glyphs.size()
		glyphs.append_array(v.font.draw(v.ents, Transform2D(Vector2(s, 0), Vector2(0, s), Vector2(tx, ty)), _premul(c)))
		_tag(glyphs, n0, KEY_FLOATER + int(id))
	_quads(glyphs, view2)


## A colour whose c32 gives each channel int(a x 255) (the floaters' Color4B: white x a, truncated).
static func _premul(c: Color) -> Color:
	return Color(1, 1, 1, c.a) if c.a > 0.0 else Color(0, 0, 0, 0)


func _sprite(def: String, label: String, xf: Transform2D, age: int, out: Array, color := Color.WHITE, ctl := {}) -> void:
	var r := SpriteDraw.label_range(ingame, def, label) if label != "" else Vector2i(0, 0)
	SpriteDraw.flatten(ingame, def, r.x, xf, color, age, out, ctl)


const _DEPTH := {"@depth": true}


## Visualizer::EntityAdded / EntityRemoved and Update (UpdateGameObjects, UpdateEffectObjects,
## UpdateBuildTrails) for the frame: every object's sprite clock advances by the frame's time (DrawCore.update_objects:
## EntityAdded's sprites per kind, the creeps' animation labels, the projectiles' and mortar shells' clocks and
## heights, the shadows; then the draw groups' order).
func _update_objects(world: GameWorld) -> void:
	var sim: Simulator = world.sim
	var dt: float = sim.frame_time
	# World::Update hands Visualizer::Update a zero time once Simulator::AllWavesDone (checked after the simulator's
	# update; oracle: the aphids and the build trail's marker stand still from frame 10477)
	if sim.all_waves_done():
		dt = 0.0
	if world_menu != null:
		dt = 0.0
	_dt = sim.current_dt
	_frame_time = sim.frame_time
	_core.update_objects(sim, dt, _dt)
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


## UserInterface::Update's pointer part (0x36dc68; World::Update runs it after Camera::Update and before the
## Simulator's update), then what that update did to the pointers (Simulator::CreateCreep -> AddPointer,
## CreepSimulator::UpdateCreeps -> UpdatePointer, DestroyEntity -> RemovePointer, UpdateSpawnSystem -> AddPointer for
## the Infinity events). The rect is the camera's view rect (+0x68) moved in by 20 on every side. A pointer outside it:
## its sprite stands where the line from the rect's centre to the pointer leaves the rect (fpRect::CollidesEdge: top,
## left, bottom, right edge, the first hit), its "arrow" child shown and turned to the way from that point to the
## pointer (MathTools::GetAngle, replacing the instance's rotation); its time runs down by the frame's time. Inside:
## the sprite at the pointer itself, the arrow hidden, the time running down 15 times as fast. At 0 it goes. Every
## pointer's sprite clock runs on the frame's time. AddPointer gives 30 seconds, plays the sprite (PlayAll) and
## updates it once with a zero time, at the given place with its arrow shown at the instance's rotation.
func _update_pointers(world: GameWorld) -> void:
	var sim: Simulator = world.sim
	var dt := _ui_dt
	var v: Rect2 = world.camera.view
	var z: float = world.camera.m_zoom
	if edge_margin != Vector2.ZERO and z > 0.0:
		v = v.grow_individual(edge_margin.x / z, edge_margin.y / z, edge_margin.x / z, edge_margin.y / z)
	var rx := F32.add(v.position.x, 20.0)
	var ry := F32.add(v.position.y, 20.0)
	var rw := F32.add(v.size.x, -40.0)
	var rh := F32.add(v.size.y, -40.0)
	var i := 0
	while i < _pointers.size():
		var pt: Dictionary = _pointers[i]
		var p: Vector2 = pt.pos
		var clk: SpriteClock = pt.clock
		var arrow := _pointer_arrow(clk)
		var dec := dt
		if p.x < rx or F32.add(rw, rx) <= p.x or p.y < ry or F32.add(rh, ry) <= p.y:
			var c := Vector2(F32.add(rx, F32.mul(rw, 0.5)), F32.add(ry, F32.mul(rh, 0.5)))
			var hit: Variant = _rect_edge_hit(rx, ry, rw, rh, c, p)
			if hit != null:
				pt.spos = hit
				if arrow != null:
					arrow.visible = true
				var dx := F32.sub(hit.x, p.x)
				var dy := F32.sub(hit.y, p.y)
				var l := F32.sqrt32(F32.add(F32.mul(dx, dx), F32.mul(dy, dy)))
				var ux := 0.0
				var uy := 0.0
				if not (l <= 0.0):
					ux = F32.div(dx, l)
					uy = F32.div(dy, l)
				if ux == 0.0 and uy == 0.0:
					ux = 1.0
				if arrow != null:
					arrow.rot = F32.get_angle(ux, uy)
		else:
			pt.spos = p
			if arrow != null:
				arrow.visible = false
			dec = F32.mul(dt, 15.0)
		clk.update(dt)
		pt.time = F32.sub(pt.time, dec)
		if pt.time > 0.0:
			i += 1
		else:
			_pointers.remove_at(i)
	# the Simulator's update of this frame (it ran before this): UpdatePointer stores the creep's place before its
	# move (where the last frame left it); DestroyEntity takes the pointer away
	var live := {}
	for c in sim.creeps:
		if c.get("alive", true) and not c.get("zombie", false):
			live[int(c.id)] = c
	i = 0
	while i < _pointers.size():
		var pt: Dictionary = _pointers[i]
		if int(pt.creep) != 0:
			if not live.has(int(pt.creep)):
				_pointers.remove_at(i)
				continue
			pt.pos = pt.pend
			pt.pend = (live[int(pt.creep)].pos as Vector2)
		i += 1
	# CreateCreep: a creep whose definition names a WarningPointer gets one, at its place
	var fresh := []
	for id in live:
		if not _pointer_creeps.has(id) and String(live[id].def.get("WarningPointer", "")) != "":
			fresh.append(id)
	fresh.sort()
	for id in fresh:
		_pointer_creeps[id] = true
		var pos: Vector2 = live[id].pos
		_add_pointer(String(live[id].def.WarningPointer), pos, id)
	# UpdateSpawnSystem: the Infinity events' places, the last first
	var w: Array = sim.spawns.warnings
	while not w.is_empty():
		_add_pointer("warning_cursor", w.pop_back(), 0)
	for id in _pointer_creeps.keys():
		if not live.has(id):
			_pointer_creeps.erase(id)


func _add_pointer(spr: String, pos: Vector2, creep: int) -> void:
	if not ingame.defs.has(spr):
		return
	var clk := SpriteClock.make(ingame, spr)
	clk.play_all()
	clk.update(0.0)
	_pointers.append({"id": _pointer_next, "creep": creep, "clock": clk, "pos": pos, "pend": pos, "spos": pos,
		"time": 30.0})
	_pointer_next += 1


static func _pointer_arrow(clk: SpriteClock) -> SpriteClock:
	for k in clk.kids:
		if (k as SpriteClock).name == "arrow":
			return k
	return null


## fpRect::CollidesEdge(segment c-p): the rect's edges in the order top, left, bottom, right; the first that the
## segment crosses gives the point (fpLineSegment2::Collides: edge start + u x (edge end - edge start)); null for none.
static func _rect_edge_hit(x: float, y: float, w: float, h: float, c: Vector2, p: Vector2) -> Variant:
	var x2 := F32.add(x, w)
	var y2 := F32.add(h, y)
	for e in [[Vector2(x, y), Vector2(x2, y)], [Vector2(x, y), Vector2(x, y2)], [Vector2(x2, y2), Vector2(x, y2)],
			[Vector2(x2, y2), Vector2(x2, y)]]:
		var hit: Variant = _seg_hit(e[0], e[1], c, p)
		if hit != null:
			return hit
	return null


static func _seg_hit(a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> Variant:
	var f2 := F32.sub(c.x, a.x)
	var f4 := F32.sub(d.x, c.x)
	var f1 := F32.sub(a.y, c.y)
	var f7 := F32.sub(d.y, c.y)
	var f3 := F32.sub(b.x, a.x)
	var den := F32.mla(F32.mul(f3, f7), F32.sub(a.y, b.y), f4)
	if den == 0.0:
		return null
	var u := F32.div(F32.mla(F32.mul(f1, f4), f2, f7), den)
	if not (0.0 <= u and u <= 1.0):
		return null
	var g7 := F32.sub(b.y, a.y)
	var t := F32.div(F32.mla(F32.mul(f3, f1), g7, f2), den)
	if not (0.0 <= t and t <= 1.0):
		return null
	return Vector2(F32.mla(a.x, u, f3), F32.mla(a.y, u, g7))


## UserInterface::Draw (0x36c674): Begin(world view), each pointer's sprite (SpriteVisualizer::DrawSprite) in the
## vector's order, before the toolbar.
func _draw_pointers(view2: Array) -> void:
	var q := []
	for pt in _pointers:
		SpriteDraw.flatten_live(ingame, pt.clock, Transform2D(0.0, pt.spos), Color.WHITE, q, {"@depth": true})
	_quads(q, view2)


## Visualizer::Draw(group): the group's game objects by Entity+0x28 (creeps: HeightPriority), ties by id; then its
## effects, then its projectiles (DrawCore.draw_group: each object's quads as ops, keyed by owner and place).
func _draw_group_ops(group: int, view: Array, zdef: float) -> void:
	_core.draw_group(ops, _okeys, group, _batch, view, zdef, keys_on)
	_ks = []


## CompareVisualGameObjects' order. When every two different heights differ by 1e-5 or more (always, in practice:
## the heights are a few HeightPriority values, +-0.1) it is the order of (height, id), which a sort of numbers gives;
## otherwise the comparison itself sorts them, as before.
static func _sort_objects(list: Array) -> Array:
	if list.size() < 2:
		return list
	var ranks := {}
	var fast := true
	for o in list:
		var p: float = o.prio
		var id: int = o.id
		if is_nan(p) or id < 0 or id >= (1 << 32):
			fast = false
			break
		ranks[p] = 0
	if fast:
		var ps: Array = ranks.keys()
		ps.sort()
		for i in range(1, ps.size()):
			if not (absf(float(ps[i]) - float(ps[i - 1])) >= 9.999999747378752e-06):
				fast = false
				break
		if fast:
			for i in ps.size():
				ranks[ps[i]] = i
			var by := {}
			var keys := PackedInt64Array()
			for o in list:
				var k: int = (int(ranks[o.prio]) << 32) | int(o.id)
				by[k] = o
				keys.append(k)
			keys.sort()
			var out := []
			for k in keys:
				out.append(by[k])
			return out
	list = list.duplicate()
	list.sort_custom(func(a, b):
		if absf(a.prio - b.prio) >= 9.999999747378752e-06:
			return a.prio < b.prio
		return a.id < b.id)
	return list


func _age(id: int) -> int:
	if not _born.has(id):
		_born[id] = frame
	return frame - int(_born[id])


func _dots(sp: Spline2D, upto: float, tex: String, color: Color, out: Array, owner := 0) -> void:
	var n0 := out.size()
	var l := 0.0
	var fr := Rect2(0, 0, 4, 4)
	while l + DOT_STEP < upto:  # oracle: 14 dots on a 141.6 long trail, 13 on a 13x long one
		var p := sp.get_point(l)
		out.append([tex, fr, Vector2.ZERO, Transform2D(0.0, p - Vector2(2, 2)), color])
		l += DOT_STEP
	_tag(out, n0, owner)


## The parts [texture, c32, rect, origin, flags, m16] of the ops of a creep trail's dots (what _dots and _quads make
## of them); DrawCore keeps them while the trail's spline, its shown length and its kind stay.
func _nat_trail_parts(sp: Spline2D, shown: float, kind: String) -> Array:
	var tex := "Textures/path_dot_%s[4444].png" % kind
	var col := Color(1, 1, 1, 180.0 / 255.0)
	var fr := Rect2(0, 0, 4, 4)
	var parts := []
	var l := 0.0
	while l + DOT_STEP < shown:
		var p := sp.get_point(l)
		parts.append(_op_parts([tex, fr, Vector2.ZERO, Transform2D(0.0, p - Vector2(2, 2)), col], 0))
		l += DOT_STEP
	return parts


## A quad's op without its batch and view: [texture, c32, rect, origin, flags, m16], as _quads makes them.
static func _op_parts(q: Array, flags: int) -> Array:
	var r: Rect2 = q[1]
	var o: Vector2 = q[2]
	return [q[0], c32(q[4]), [r.position.x, r.position.y, r.size.x, r.size.y], [o.x, o.y], q[6] if q.size() > 6 else flags,
		m16(q[3], q[5] if q.size() > 5 else 0.0)]


var _cv := {}
var _cv_z := 0.0
var _cv_t := Vector2.ZERO


## The draw list of one frame of `world` (GameWorld) with its Simulator, camera and tutorial.
func build(world: GameWorld, level: LevelData, at_frame: int) -> Dictionary:
	frame = at_frame
	ops = []
	_okeys = {}
	_ks = []
	_batch = 0
	var sim: Simulator = world.sim
	# System::Update: the transition first; while it fades out the game is not updated (oracle frame 10670: the
	# tutorial menu's button pulse and ui_top stand where they were when the fade began, frame 10667)
	_fade_update(Simulator.DT)
	_paused = fade_state == 2
	# World::Update: a World menu (the won screen) gets the frame's time first; everything after it then runs with
	# a zero time (the toolbar and banners; the tutorial menu keeps the real one: oracle menu probe, frame 10478)
	_ui_dt = 0.0 if _paused else sim.frame_time
	if won != null:
		if not _paused:
			won.update(Simulator.DT)
		_ui_dt = 0.0
	elif world_menu != null:
		if not _paused:
			world_menu.update(Simulator.DT)
		_ui_dt = 0.0
	_world = world
	var cam: GameCamera = world.camera
	var z: float = cam.m_zoom
	var t: Vector2 = cam.m_t
	# (the same camera gives the same views: the arrays are kept, and so DrawCore's ops made with them)
	if _cv.is_empty() or not (_same_f(_cv_z, z) and _same_f(_cv_t.x, t.x) and _same_f(_cv_t.y, t.y)):
		_cv = camera_views(z, t)
		_cv_z = z
		_cv_t = t
	var cv := _cv
	var view: Array = cv.view
	var view2: Array = cv.view2
	var screen2 := m16(Transform2D(Vector2(2, 0), Vector2(0, 2), Vector2.ZERO))
	var backdrop := level.xml.value("BackdropTexture", "Backdrops/dirt01.png")
	ops.append(["fill", backdrop, 0, 0, [-1.0, -1.0, 481.0, 322.0], 0.0, 0xFFFFFFFF, view])
	if statics.is_empty():
		build_statics(level.xml.value("Sprite", "level1"))
	ops.append(["static", "ground", 1, view])
	_update_objects(world)
	_update_pointers(world)
	if _paused:
		_frame_time = 0.0
	_update_floaters(sim)
	# World::Draw (0x2bbe..): Visualizer::Draw(group 0: dirt), the creep trails under the ground creeps,
	# Draw(1: ground), the parallax layers, DrawShadows, Draw(2: air) through the parallax effect, Draw(3) with an
	# identity view, the creep trails' second pass, the build trails, DrawBars, DrawInterfaces, DrawFloaters
	_begin(view, "World::Draw")
	var q := []
	_draw_group_ops(0, view2, 0.0)
	_begin(view, "Visualizer::DrawCreepTrailsInternal")
	_core.draw_trails(ops, _okeys, sim.trail_sim, _batch, view2, keys_on)
	_begin(view, "World::Draw")
	_draw_group_ops(1, view2, 0.0)
	# parallax layers
	ops.append(["static", "parallax", 1, cv.par])
	# Visualizer::DrawShadows (0x2c76e8): the game objects' shadows in the game object map's walk order, then the
	# projectiles' in theirs; each "blobshadow" at its entity's position, unturned, at its bitmap's depth
	_begin(view, "World::Draw (DrawShadows)")
	_core.draw_shadows(ops, _okeys, _batch, view2, keys_on)
	# the air groups: QuadBatch::Begin(identity view, the parallax effect): AddEntry's matrix is
	# System::UpdateProjection's perspective x the parallax view, so a quad's model z (an effect's bitmap depth 1, a
	# flyer's or a mortar shell's height) lifts it towards the camera; group 2 (air), then group 3 (the mortar shells)
	var persp: Array = cv.persp
	for g in [2, 3]:
		_begin(IDENTITY, "World::Draw")
		_draw_group_ops(g, persp, 1.0)
	_begin(view, "Visualizer::DrawCreepTrailsInternal")
	# build trail
	_begin(view, "Visualizer::DrawBuildTrails")
	q = []
	var ts: TrailSim = sim.trail_sim
	if ts.build_trail != 0:
		var len := ts.bt_spline.total_length() if ts.bt_spline.table.size() > 0 else 0.0
		if len > 0.0:
			_dots(ts.bt_spline, len, "Textures/path_dot[4444].png", Color.WHITE, q, KEY_BUILD_DOT)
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
			# a new sprite tree does not play (Sprite::Initialize); each button is held on its state's frame and
			# Visualizer::UpdateInterfaces runs the tree's clocks from the frame it is made in (oracle: the arrow made
			# at 1404 is on frame 1 at 1405)
			itf_seen[itf.id] = true
			if not _itf_clocks.has(itf.id):
				_itf_clocks[itf.id] = SpriteClock.make(ingame, "trailmenu")
			var clk: SpriteClock = _itf_clocks[itf.id]
			var insts: Array = ingame.defs["trailmenu"].instances
			for i in insts.size():
				if states.has(insts[i].name):
					clk.kids[i].hold(SpriteDraw.label_range(ingame, insts[i].def, states[insts[i].name]).x)
					# Visualizer::UpdateButton: the arrow is shown while BlinkTrailMenu names the button; one that
					# turns visible, or does not play, starts its clip over (frame 0, looping)
					var bi: Array = ingame.defs[insts[i].def].instances
					for j in bi.size():
						if String(bi[j].name).begins_with("label_arrow"):
							var arrow: SpriteClock = clk.kids[i].kids[j]
							var on: bool = ctl.get("%s/label_arrow" % insts[i].name, false)
							var was := arrow.visible
							arrow.visible = on
							if (on and not was) or not arrow.playing:
								arrow.playing = true
								arrow.once = false
								arrow.frame = 0
								arrow.time = 0.0
			clk.update(_dt)
			var n0 := q.size()
			SpriteDraw.flatten_clock(ingame, clk, xf, Color.WHITE, q, ctl)
			_tag(q, n0, KEY_ITF + int(itf.id))
		elif itf.kind == "delete":
			var n0 := q.size()
			SpriteDraw.flatten(ingame, "button_delete", 0, xf, Color.WHITE, _age(itf.id), q, {"@depth": true})
			_tag(q, n0, KEY_ITF + int(itf.id))
	_quads(q, view2, 4)
	if pc_interfaces_extra.is_valid():
		pc_interfaces_extra.call(self, sim, view2, z)
	for id in _itf_clocks.keys():
		if not itf_seen.has(id):
			_itf_clocks.erase(id)
	_draw_floaters(view, view2)
	# TutorialSystem::Draw -> TutorialMenu::Draw: the black panel behind the message (a PrimitiveBatch with the
	# ScreenScaleX matrix; its view is an uninitialised stack matrix in the original) over label_popup_bg's box, then
	# the menu where its clocks stand (GameMenu: after its outro it stays on the outro's last frame, 75 up)
	_tutorial_update(tut)
	var tmenu := _tut_menu
	# a hidden TutorialMenu (no tutorial, or between its steps) still begins its batch (oracle, level 11 frame 299)
	if tmenu.switch_visible():
		var bg := tmenu.item_box("label_popup_bg")
		ops.append(["pbegin", 1, [2.000000238418579, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0]])
		ops.append(["pview", IDENTITY])
		ops.append(["prect", [bg.position.x, bg.position.y, bg.size.x, bg.size.y], 0xff000000])
	_begin(IDENTITY, "AbstractMenu::Draw (TutorialMenu)")
	if tmenu.switch_visible():
		tmenu.draw_ops(ops, _batch, screen2, false, "label_popup_bg", false, Rect2(), 0.0, Color())
		_menu_label(tmenu, "label_popup_text", "white_small", String(_tut_last.get("text", "")), 7, screen2, _typed_count())
	# UserInterface::Draw -> Toolbar::Draw: the toolbar menu and its text fields, the top-right menu (ui_top), the
	# banner (ToolbarBanner: its black band and text) and the simple banner (the last ten seconds' countdown)
	_begin(view, "UserInterface::Draw")
	_draw_pointers(view2)
	_toolbar(sim, screen2, tut.has_flag("HideToolbar"))
	_begin(IDENTITY, "AbstractMenu::Draw (ui_top)")
	q = []
	# (its clip's place follows the level frame, also under the won screen; it stands still while the System fades out)
	if not _paused:
		_ui_top_age = frame
	_sprite("ui_top", "iphone", Transform2D(0.0, Vector2(240, 160)), _ui_top_age, q, Color.WHITE, {"@depth": true})
	_quads(q, screen2)
	_begin(IDENTITY, "Toolbar::Draw")
	_draw_larvae(screen2)
	_banners(sim, screen2)
	_damage_flash()
	# World::Update makes the won screen when the simulation has won (an update ran with all waves done, Simulator+0x100;
	# level 0: frame 10477): its intro starts at once
	# (StartAnimation's zero update) and the System's menu update runs it once more with a zero time
	if won == null and sim.won:
		if won_data.is_empty():
			won_data = Campaign.get_campaign().won_data(level.name, sim, _text, best_score)
		won = WonMenu.make(ingame, _text, won_data)
		won.on_continue = start_fade
		won.start_animation()
		world.menu_input = won.input
	# World::Update makes the game over menu once the hive is destroyed (oracle, level 11 with no input: the hive
	# dies in the update of frame 4537, the menu is drawn from 4538, in alpha 0 until 4550)
	if won == null and world_menu == null and lost_menu.is_valid() and sim.hive_destroyed_update >= 0 \
			and sim.update_count >= sim.hive_destroyed_update + LOST_MENU_UPDATES:
		lost_menu.call()
	if won != null:
		won.draw(self, screen2)
	elif world_menu != null:
		world_menu.draw(self)
	# System::Draw: the transition's black over the normalised screen area
	if fade_alpha != 0.0:
		ops.append(["pbegin", 1, IDENTITY])
		ops.append(["prect", [-1.0, -1.0, 481.0, 322.0], c32(Color(0, 0, 0, clampf(fade_alpha, 0.0, 1.0)))])
	# a transition asked for in this frame's input (StartTransition) gets its first time step in the next frame
	if _fade_request:
		_fade_request = false
		if fade_state != 2:
			fade_state = 2
			fade_t = 0.0
	var out := {"level": level.name, "frame": frame, "screen": [480, 320], "pixels": [960, 640],
		"statics": statics, "ops": ops}
	if keys_on:
		out["keys"] = _okeys
		out["cam"] = [z, t]
	return out


## TutorialMenu (menu "menu_popup"): made with the level (its constructor plays the next button's pulse clips,
## popup_continue, and moves the button to NormalizedScreenSizeX - 32 = 449); each frame TutorialMenu::Update
## (0x319510) shows the next button unless HideTutorialNextButton is up, shows the close-up of the message's
## character (TutorialSystem+0xa4) at x = slide x 88 - 88 and runs the menu's clocks; TutorialSystem's Enable /
## Disable start its intro / outro after that update (oracle: intro at level frame 115, idle at 135).
func _tutorial_update(tut: Tutorial) -> void:
	if _tut_menu == null:
		_tut_menu = _core.make_menu("menu_popup", "iphone")
		_tut_menu.origin = Vector2(240.0 + 3.0517578125e-05, 160.0)
		_tut_menu.items_do_play("popup_continue")
		_tut_menu.set_pos("button_close", Vector2(481 - 32, 43.0))
		for n in ["button_yes", "button_no"]:
			_tut_menu.set_visible(n, false)
		_tut_menu.on_update = func(dt: float) -> void: _tutorial_menu_update(dt, _tut_state(tut))
	# TutorialSystem::Update runs the menu's Update before its own step: the menu sees the tutorial as the frame
	# before left it (oracle: the next button turns visible one frame after the port's flag goes, frame 453)
	if _tut_prev.is_empty():
		_tut_prev = _tut_state(tut)
	_tutorial_menu_update(_frame_time, _tut_prev)
	# the close-up's slide (+0xa0) goes out only while TutorialSystem::IsActive is false, which is the menu's state:
	# not before its outro is over (the port's tutorial lets it go when the menu is disabled, 20 frames earlier;
	# nothing in the simulation reads it before the next intro)
	if tut.menu_shown:
		_vslide = tut.slide
	elif not tut_active():
		var s := F32.sub(_vslide, F32.mul(_frame_time, 4.0))
		_vslide = s if s >= 0.0 else 0.0
	if tut.menu_shown and tut.steps.has(tut.step):
		var key := String(tut.steps[tut.step].key)
		var orig := String(_text.get(key, ""))
		_tut_last = {"text": Pc.text(key, orig), "len": orig.to_utf8_buffer().size()}
	if tut.menu_shown and (_tut_menu.anim == GameMenu.NONE or _tut_menu.anim == GameMenu.OUTRO):
		_tut_menu.start_animation(GameMenu.INTRO)
	elif not tut.menu_shown and _tut_menu.anim == GameMenu.IDLE:
		_tut_menu.exit()
	_tut_prev = _tut_state(tut)


## The message's characters to show: the tutorial's typed count; a PC text (Pc.text, another length than the
## original the simulation types) is shown in step with it, whole once the original is typed out.
func _typed_count() -> int:
	var t := String(_tut_last.get("text", ""))
	var n := int(_tut_last.get("len", 0))
	if n <= 0 or t.to_utf8_buffer().size() == n:
		return _tut_count
	if _tut_count >= n:
		return t.length()
	return int(float(_tut_count) * t.length() / n)


## TutorialSystem::IsActive (0x301210): the menu runs (an animation started) and its outro is not over.
func tut_active() -> bool:
	return _tut_menu != null and not _tut_menu.outro_done and _tut_menu.anim != GameMenu.NONE


func _tut_state(tut: Tutorial) -> Dictionary:
	return {"hide": tut.has_flag("HideTutorialNextButton"), "chr": tut.chr, "shown": tut.shown, "slide": _vslide if not tut.menu_shown else tut.slide}


func _tutorial_menu_update(dt: float, st: Dictionary) -> void:
	var m := _tut_menu
	m.set_visible("button_close", not st.hide)
	_tut_count = int(st.shown)  # LabelMenuItem::SetTextEntryEnd(TutorialSystem+0x98)
	# ButtonMenuItem::UpdateAnimation: "active" while a finger holds it (its pulse, popup_continue in frames 0..8,
	# stands still then: oracle frames 455, 456)
	m.goto_and_stop("button_close", "active" if _world.close_button.get("pressed", false) else "idle")
	var x := F32.sub(F32.mul(float(st.slide), 88.0), 88.0)
	var chars := ["worker", "soldier", "spitter", "bomber", "queen"]
	for i in chars.size():
		m.set_visible("label_character_" + chars[i], i == int(st.chr))
		m.set_pos("label_character_" + chars[i], Vector2(x, 0.0))
	m.update(dt)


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
	if _ui == null:
		_ui = _core.make_menu("ui", "iphone")
	# Toolbar::Update: each button on its state's label, a locked kind's text fields hidden, the arrow a BlinkToolbar
	# flag names shown (its clip from frame 0 when it turns visible: DoGotoAndPlay(0), oracle frame 887); then the
	# menu's clocks. The intro starts when HideToolbar goes (oracle: level frame 827, idle at 857).
	var targets := _flag_targets(sim.tutorial, "BlinkToolbar")
	for k in ["worker", "soldier", "spitter", "bomber"]:
		var on := sim.unit_enabled(k)
		var pressed := false
		for b in _world.toolbar:
			if b.kind == k:
				pressed = b.pressed
		_ui.goto_and_stop("button_" + k, "disabled" if not on else ("active" if pressed else "idle"))
		_ui.set_visible("label_%s_unitcount" % k, on)
		_ui.set_visible("label_%s_cost" % k, on)
		var show: bool = ("label_arrow_" + k) in targets
		_ui.arrow_show("label_arrow_" + k, show)
	_ui.update(_ui_dt)
	_update_larvae(sim)
	# Toolbar::Update scales the food's label by GetTextScale(+0xf8) (1 + 0.35 x (5 t)^2 while t > 0, else 1) and
	# counts +0xf8 down; the simulation's update comes after it and calls Toolbar::SetResources (0x387b..), where a
	# rise of the food sets +0xf8 = 0.2: the label grows from the next frame (oracle, level26.larva frame 3060)
	_food_scale = 1.0
	if 0.0 < _food_pulse:
		var k := F32.mul(_food_pulse, 5.0)
		_food_scale = F32.add(F32.mul(F32.mul(k, k), 0.3499999940395355), 1.0)
		_food_pulse = F32.sub(_food_pulse, _ui_dt)
	if sim.food != _food_seen:
		if _food_seen < sim.food:
			_food_pulse = 0.20000000298023224
		_food_seen = sim.food
	# Toolbar::Update counts the flash down by the frame's time; Toolbar::ShowHiveWarning (0x381bf4, from
	# Simulator::HitTarget on the hive, damage share d) sets it to 0.7 min(10 max(d, 0.025), 1) when that is more.
	# The frame of the hit draws it whole (oracle, level 11 with no input: 0.175 at 2453, 0.175 - 1/60 at 2454)
	if _hive_flash > 0.0:
		_hive_flash = F32.sub(_hive_flash, _ui_dt)
	for d in sim.hive_warnings:
		var v := F32.mul(minf(maxf(F32.mul(maxf(float(d), 0.02500000037252903), 10.0), 0.0), 1.0), 0.699999988079071)
		if _hive_flash <= 0.0:
			Sound.cue("hive_warning")  # ShowHiveWarning plays it when no flash is on
		if _hive_flash < v:
			_hive_flash = v
	sim.hive_warnings.clear()
	if not hidden and _ui.anim == GameMenu.NONE:
		_ui.start_animation(GameMenu.INTRO)
	_begin(IDENTITY, "AbstractMenu::Draw (Toolbar)")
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
	# started (UpdateInfo+4: the frames' steps summed in float32, which drifts from frame / 60: oracle, level 11
	# frames 4530 and 4550); the port counts from the level's start plus BOOT_FRAMES.
	# The colour is set in Toolbar::Update from the bar's progress, which the simulation's update then moves on: it
	# follows the previous frame's share (oracle, level 11 frame 2454: a new wave's empty bar still pulses)
	var bar_col := Color(0.63, 0.0, 0.0, 1.0)
	var prev_share := _bar_share
	_bar_share = share
	if prev_share > 0.85:
		# all in float32 (sinf): level 0 frame 10600 and level 11 frames 4530, 4550 need both this and the summed time
		var v := F32.add(0.5, F32.mul(0.5, F32.r(sin(F32.mul(10.0, _game_time(frame + boot_frames))))))
		bar_col = Color(v + (1.0 - v) * 0.63, v * 0.25, 0.0, 1.0)
	# (the quads of the menu's tree as it stands, the bar's cut to the share and coloured: the item's colour times the
	# bar's, the menu's intro fading it in)
	var fr := Atlas.frame("$sym_465[4444]")
	_ui.draw_ops(ops, _batch, view2, true, "", true, fr[1], share, bar_col)
	# the text fields (LabelMenuItem::Draw: in the item's world colour, 0 while it or the menu is hidden; before the
	# intro, oracle frame 300, they are all drawn in colour 0)
	var small := "white_small"
	var bold := "white_small_bold"
	for k in ["worker", "soldier", "spitter", "bomber"]:
		_ui_label("label_%s_unitcount" % k, small, str(sim.owned.get(k, 0)), 0, view2)
		_ui_label("label_%s_cost" % k, bold, str(int(GameData.num(sim.game.creeps[k], "Cost", 0.0))), 6, view2)
	var n_waves: int = waves.size()
	if not tut_active():  # Toolbar::ShowScore(not TutorialSystem::IsActive)
		_ui_label("label_score", "white_menu_medium", str(sim.score), 7, view2)
		_ui_label("label_score_title", small, _text.get("game_ui_score", "Score:"), 3, view2)
	_menu_label(_ui, "label_resources_text", bold, str(sim.food), 7, view2, -1, _food_scale)
	_ui_label("label_resources", small, _text.get("game_ui_resources", "Food:"), 3, view2)
	_ui_label("label_wave", bold, "%d/%d" % [mini(sim.spawns.wave_index + 1, n_waves), n_waves], 7, view2)
	_ui_label("label_wave_text", small, _text.get("game_ui_wave", "wave"), 3, view2)
	if pc_toolbar_extra.is_valid():
		pc_toolbar_extra.call(self, sim, hidden)


## The milk larvae brought home: Simulator::Update hands the Player's count (+0x1c) to
## Toolbar::SetResourceGeneratorCount (0x387df0), which adds an "icon_foodlarva" sprite (Sprite::Initialize: not
## playing) per new one; each whole second Toolbar::ResourceGeneratorTick (0x381da0) plays every icon once more
## (+0xe6 cleared, a finished one back to frame 0, playing, once). Toolbar::UpdateFoodLarvae (0x381e6c, from
## Toolbar::Update) puts icon i at (box right - i x step, box top) of the item label_foodlarva (+0xbc), step 20 or
## the box's width / count when they would not fit, and runs its clock.
func _update_larvae(sim: Simulator) -> void:
	while _larvae.size() < sim.food_generators:
		_larvae.append(SpriteClock.make(ingame, "icon_foodlarva"))
	if sim.generator_ticks != _generator_ticks:
		_generator_ticks = sim.generator_ticks
		for k in _larvae:
			k.once = false
			k.restart_if_done()
			k.playing = true
			k.once = true
	for k in _larvae:
		k.update(_ui_dt)


## Toolbar::Draw (0x384f04), after the menu and ToolbarTop: the icons in its QuadBatch (identity view), before the
## banners.
func _draw_larvae(view2: Array) -> void:
	if _larvae.is_empty():
		return
	var box := _ui.item_box("label_foodlarva")
	var n := _larvae.size()
	var step := 20.0
	if box.size.x < F32.mul(float(n), 20.0):
		step = F32.div(box.size.x, float(n))
	var x0 := F32.add(box.size.x, box.position.x)
	var q := []
	for i in n:
		var p := Vector2(F32.add(x0, F32.mul(float(i), -step)), box.position.y)
		SpriteDraw.flatten_clock(ingame, _larvae[i], Transform2D(0.0, Vector2.ONE, 0.0, p), Color.WHITE, q, {"@depth": true})
	_quads(q, view2)


## Toolbar::Draw's end (0x384f04): while the flash is on (t = Toolbar+0x100 > 0), a red frame around the screen
## that fades towards its middle: four ShadedQuads (identity matrix), each from a screen edge (colour
## (255, 0, 0, 255) x a, a = Interpolate(t / 0.7, 2) x 0.6, bytes truncated) to an inner edge (colour 0) set in by
## clamp((t + 0.5) / 0.7, 0, 1) x 0.1875 x the screen width; over the normalised screen area (x, y, w, h).
func _damage_flash() -> void:
	if _hive_flash <= 0.0:
		return
	var t := _hive_flash
	var k := F32.mul(t, 1.4285714626312256)
	var a := F32.mul(F32.add(F32.sub(F32.mul(k, F32.sub(1.0, k)), F32.sub(1.0, k)), 1.0), 0.6000000238418579)
	var w := minf(maxf(F32.mul(F32.add(t, 0.5), 1.4285714626312256), 0.0), 1.0)
	var c := int(F32.mul(a, 255.0)) if a > 0.0 else 0
	var col := c | (c << 24)  # Color4B (r, 0, 0, a): little-endian 0xAABBGGRR
	var x := FLASH_AREA.position.x
	var y := FLASH_AREA.position.y
	var sw := FLASH_AREA.size.x
	var sh := FLASH_AREA.size.y
	var d := F32.mul(F32.mul(w, -0.1875), sw)
	var ix0 := F32.sub(x, d)
	var iy0 := F32.sub(y, d)
	var iy1 := F32.add(F32.add(F32.add(iy0, d), d), sh)
	var ix1 := F32.add(F32.add(F32.add(ix0, d), d), sw)
	var cols := [col, col, 0, 0]
	ops.append(["shaded", 1, [x, F32.add(y, sh), x, y, ix0, iy1, ix0, iy0], cols, IDENTITY])
	ops.append(["shaded", 1, [x, y, F32.add(x, sw), y, ix0, iy0, ix1, iy0], cols, IDENTITY])
	ops.append(["shaded", 1, [F32.add(x, sw), y, F32.add(x, sw), F32.add(y, sh), ix1, iy0, ix1, iy1], cols, IDENTITY])
	ops.append(["shaded", 1, [F32.add(x, sw), F32.add(y, sh), x, F32.add(y, sh), ix1, iy1, ix0, iy1], cols, IDENTITY])


func _ui_label(item: String, font: String, text: String, align: int, view2: Array) -> void:
	_menu_label(_ui, item, font, text, align, view2)


## _label_at for an item of a native menu (DrawMenu.label_ops: its box and colour, the glyphs' ops kept).
func _menu_label(m: DrawMenu, item: String, font: String, text: String, align: int, view2: Array, count := -1, s := 1.0) -> void:
	if text == "":
		return
	_begin(IDENTITY, "LabelMenuItem::Draw")
	ops.append(["font", "LabelMenuItem::Draw"])
	m.label_ops(ops, _batch, view2, item, font, text, align, count, s)


## LabelMenuItem: SetText lays the text out in its box (FontLayout::CreateMultiline, line alignment 0); Draw
## (0x29b660) aligns it again in (0, 0, box size) and draws it, scale s, through the matrix
## (lb.w / 2 - lb.x + box.x - lb.w / 2 s, lb.h / 2 - lb.y + box.y - lb.h / 2 s), lb the layout's bounds: a
## QuadBatch::Begin (identity view), the font mark, a quad per glyph (the first `count`; -1 all).
func _label_at(box: Rect2, font: BmFont, text: String, align: int, color: Color, view2: Array, count := -1, s := 1.0) -> void:
	if text == "":
		return
	var lay := _layout(font, text, box, align)
	var ents: Array = lay[0]
	var lb: Rect2 = lay[1]
	var tx := F32.add(F32.add(F32.sub(F32.mul(lb.size.x, 0.5), lb.position.x), box.position.x), F32.mul(F32.mul(lb.size.x, -0.5), s))
	var ty := F32.add(F32.add(F32.sub(F32.mul(lb.size.y, 0.5), lb.position.y), box.position.y), F32.mul(F32.mul(lb.size.y, -0.5), s))
	_begin(IDENTITY, "LabelMenuItem::Draw")
	ops.append(["font", "LabelMenuItem::Draw"])
	# the glyphs' ops depend on the layout, the place, the scale, the count and the colour only: the toolbar's texts
	# are the same from one update to the next, so their parts are kept (_label_parts) and only the ops made again
	var ci := c32(color)
	var parts: Array = []
	var hits: Array = _label_cache.get(text, [])
	for h in hits:
		if is_same(h[0], lay) and h[1] == count and h[2] == ci and _same_f(h[3], tx) and _same_f(h[4], ty) and _same_f(h[5], s):
			parts = h[6]
			break
	if parts.is_empty():
		var q := font.draw(ents, Transform2D(Vector2(s, 0), Vector2(0, s), Vector2(tx, ty)), color, count)
		for e: Array in q:
			parts.append(_op_parts(e, 0))
		if _label_cache.size() > 512:
			_label_cache.clear()
			hits = []
		hits.append([lay, count, ci, tx, ty, s, parts])
		if hits.size() > 8:
			hits.pop_front()
		_label_cache[text] = hits
	# (what _quads does with them: no keys are pending after _begin)
	_ks = []
	var b := _batch
	for p: Array in parts:
		ops.append(["quad", b, p[0], p[1], p[2], p[3], p[4], p[5], view2])


## text -> [[layout, count, c32, tx, ty, scale, ops' parts]] (_label_at)
var _label_cache := {}


## a == b, and the same sign when both are zero (-0.0 and 0.0 are written differently in the list)
static func _same_f(a: float, b: float) -> bool:
	return a == b and (a != 0.0 or (1.0 / a) == (1.0 / b))


## A text laid out in its box (create_multiline, then aligned in (0, 0, box size)) and the layout's bounds, as
## [entries, bounds]. The same text in the same box with the same font and alignment always gives the same layout, and
## the toolbar's and menus' texts rarely change, so it is made once (the layouts are only read).
static var _layouts := {}


static func _layout(font: BmFont, text: String, box: Rect2, align: int) -> Array:
	# per text, [font, box, alignment] -> layout: a key equal (==) to one already there finds it, as the search
	# through a list of them did (the boxes of the toolbar's intro, a new one each frame, made that list long)
	var hits: Dictionary = _layouts.get(text, {})
	var key := [font, box, align]
	var found: Variant = hits.get(key)
	if found != null:
		return found
	var ents := font.create_multiline(text, box, align, 0)
	font.align_entries(ents, Rect2(Vector2.ZERO, box.size), align, 0)
	var lay := [ents, font.bounds(ents)]
	if _layouts.size() > 1024:
		_layouts.clear()
		hits = {}
	hits[key] = lay
	_layouts[text] = hits
	return lay


## Toolbar's banners, driven as Simulator::Update drives them: ToolbarBanner (ui_banner) shows "Final Wave" when the
## last wave starts (Simulator::NewWave) and "20 seconds left" when the level's time left
## (SpawnSystem::GetTotalTimeLeft) rounds to 20 (Toolbar::SetTimeLeft); ToolbarSimpleBanner (ui_banner2) counts the
## last ten seconds; the ant limit's "Ant Limit Reached!" (Simulator::TryBuyAnt) shows on the simple banner from the
## input, before the clocks run. Each runs its menu's clocks (UserInterface::Update) before the simulator's Shows:
## ToolbarBanner::Update (0x39e4..) starts the outro as soon as the intro is over; ToolbarSimpleBanner::Update after
## its hold time (Show's second argument: 0 for the countdown (SetTimeLeft 0x3779d4), 0.5 s for the ant limit).
## ToolbarBanner::Draw: a PrimitiveBatch (identity) rect over label_banner_bg's box in colour (0, 0, 0, its sprite
## alpha), then the menu (ui_banner) and its text; then the simple banner's menu and text.
func _banners(sim: Simulator, view2: Array) -> void:
	if _banner == null:
		_banner = _core.make_menu("ui_banner", "iphone")
		_banner.on_update = _banner_update
		_simple = _core.make_menu("ui_banner2", "iphone")
		_simple.on_update = _simple_update
	for e in sim.events:
		if e[0] == "MaxCount":
			# Simulator::TryBuyAnt at the level's limit: Toolbar::ShowCustomSimpleBanner("game_ui_maxcount", 0.5)
			# (0x37b558: mov r2, #0x3f000000; ToolbarSimpleBanner::Show stores it in +0x7c). The buy button fires in
			# World::Input, before UserInterface::Update: the intro already runs this frame (oracle level26.larva,
			# frames 2690-2770: the banner's alpha equal frame by frame)
			_simple_text = _text.get("game_ui_maxcount", "")
			_simple_hold = 0.5
			_simple.start_animation(GameMenu.INTRO)
	_banner_update(_ui_dt)
	_simple_update(_ui_dt)
	var waves: Array = sim.spawns.waves
	if waves.size() > 0:
		if sim.spawns.wave_index == waves.size() - 1 and _last_wave != sim.spawns.wave_index:
			_banner_text = _text.get("game_ui_finalwave", "Final Wave")
			_banner.start_animation(GameMenu.INTRO)
		_last_wave = sim.spawns.wave_index
		var last: Dictionary = waves[waves.size() - 1]
		var left := maxf(0.0, F32.sub(F32.add(float(last.start), float(last.length)), sim.spawns.time))
		var n := int(ceilf(left) + 0.5)
		if n == 20 and _time_left != 20:
			_time_left = 20
			Sound.cue("counter")  # Toolbar::SetTimeLeft
			_banner_text = _text.get("game_ui_shorttime", "20 seconds left")
			_banner.start_animation(GameMenu.INTRO)
		if left <= 10.0 and n != _time_left and n != 0:
			_time_left = n
			_simple_text = str(n)
			Sound.cue("counter")
			_simple_hold = 0.0
			_simple.start_animation(GameMenu.INTRO)
	var bg := _banner.item_box("label_banner_bg")
	ops.append(["pbegin", 1, IDENTITY])
	ops.append(["prect", [bg.position.x, bg.position.y, bg.size.x, bg.size.y], c32(Color(0, 0, 0, _banner.item_color("label_banner_bg").a))])
	_begin(IDENTITY, "AbstractMenu::Draw (ToolbarBanner)")
	_banner.draw_ops(ops, _batch, view2, false, "", false, Rect2(), 0.0, Color())
	if _banner_text != "":
		_menu_label(_banner, "label_banner", "white_menu_big", _banner_text, 0, view2)
	_begin(IDENTITY, "AbstractMenu::Draw (ToolbarSimpleBanner)")
	_simple.draw_ops(ops, _batch, view2, false, "", false, Rect2(), 0.0, Color())
	if _simple_text != "":
		_menu_label(_simple, "label_banner", "white_menu_big", _simple_text, 0, view2)


func _banner_update(dt: float) -> void:
	if _banner.anim == GameMenu.IDLE:
		_banner.start_animation(GameMenu.OUTRO)
	_banner.update(dt)


func _simple_update(dt: float) -> void:
	if _simple.anim == GameMenu.IDLE:
		if _simple_hold <= 0.0:
			_simple.start_animation(GameMenu.OUTRO)
		else:
			_simple_hold = F32.sub(_simple_hold, dt)
	_simple.update(dt)


## System::StartTransition: the fade out starts with the next frame's System::UpdateTransition.
func start_fade() -> void:
	_fade_request = true


## System::UpdateTransition(dt): t += dt; below 0.25 the alpha is t x 4.2105265 (fading out) or 1 minus that (in);
## at 0.25 a fade out switches to the next screen (on_fade_done) and fades in, a fade in ends.
func _fade_update(dt: float) -> void:
	if fade_state != 0:
		fade_t = F32.add(fade_t, dt)
		if fade_t < 0.25:
			var a := F32.mul(fade_t, 4.210526466369629)
			if fade_state == 1:
				a = F32.sub(1.0, a)
			fade_alpha = clampf(a, 0.0, 1.0)
		elif fade_state == 2:
			fade_alpha = 1.0
			fade_state = 1
			fade_t = 0.0
			if on_fade_done.is_valid():
				on_fade_done.call()
		else:
			fade_state = 0
			fade_alpha = 0.0
			fade_t = 0.0


var _gt_n := 0
var _gt := 0.0
## UpdateInfo+4 after n frames: the 1/60 steps (float32) summed in float32.
func _game_time(n: int) -> float:
	if n < _gt_n:
		_gt_n = 0
		_gt = 0.0
	while _gt_n < n:
		_gt = F32.add(_gt, Simulator.DT)
		_gt_n += 1
	return _gt


## DrawCore's look-ups (native/src/draw_core.cpp): a definition's facts (SpriteClock.DefInfo), the instances drawn at
## a frame (SceneFile.active_at), a label's frame, the creeps' "done" trigger, the comparison sort.
func _nat_def(name: String) -> Array:
	var info := SpriteClock.info_for(ingame, name)
	var insts := []
	for i in info.insts:
		insts.append([String(i.def), String(i.name), int(i.start), int(i.end), bool(i.visible), float(i.depth)])
	var fr: Array = info.fr
	return [not info.def.is_empty(), info.bitmap, not fr.is_empty(), fr[0] if not fr.is_empty() else "",
		fr[1] if not fr.is_empty() else Rect2(), info.origin, insts, int(info.def.get("frames", 1)),
		(info.def.get("labels", {}) as Dictionary).is_empty()]


func _nat_active(name: String, frame: int) -> Array:
	return SpriteClock.info_for(ingame, name).active(frame, true)


func _nat_active_all(name: String, frame: int) -> Array:
	return SpriteClock.info_for(ingame, name).active(frame, false)


## Per instance of a definition at a frame: SceneFile.inst_state and the values an instance moved, turned, scaled or
## tinted by code is worked out from ([inst x, y, rot, sx, sy, rgba, key x, y, rot, sx, sy, rgba]).
func _nat_inst_states(name: String, frame: int) -> Array:
	var out := []
	var insts: Array = ingame.defs[name].instances
	for idx in insts.size():
		var inst: Dictionary = insts[idx]
		var k := SceneFile.key_at(inst.keys, frame)
		var kc: Array = k.get("rgba", [1.0, 1.0, 1.0, 1.0])
		var r: Array = inst.rgba
		var st: Array = ingame.inst_state(name, frame, idx)
		out.append([st[0], st[1], st[2], PackedFloat64Array([inst.x, inst.y, inst.rot, inst.sx, inst.sy, r[0], r[1], r[2],
			r[3], k.get("x", 0.0), k.get("y", 0.0), k.get("rot", 0.0), k.get("sx", 1.0), k.get("sy", 1.0), kc[0], kc[1],
			kc[2], kc[3]])])
	return out


func _nat_bounds(name: String) -> Array:
	return ingame.shape_points(name, "bounds")


## A text's layout in its box for DrawMenu.label_ops: per glyph its sheet rect and place (x + offset x, y + offset y),
## the layout's bounds and the font's page.
func _nat_layout(font_name: String, text: String, box: Rect2, align: int) -> Array:
	var font := BmFont.get_font(font_name)
	var lay := _layout(font, text, box, align)
	var out := PackedFloat64Array()
	for e: Array in lay[0]:
		var g: Array = e[0]
		out.append_array([g[1], g[2], g[3], g[4], e[1] + e[3], e[2] + e[4]])
	return [out, lay[1], font.page]


func _nat_label(name: String, label: String) -> int:
	return SpriteClock.info_for(ingame, name).label_frame(label)


func _nat_trigger_done(c: Dictionary) -> void:
	CreepSim.trigger_animation(c, "done")


func _nat_sort(pairs: Array) -> PackedInt64Array:
	var list := []
	for p in pairs:
		list.append({"prio": p[0], "id": p[1]})
	var out := PackedInt64Array()
	for o in _sort_objects(list):
		out.append(int(o.id))
	return out
