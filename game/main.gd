## The game, live and playable. With no user args it starts as the original does (GameFlow: the logos, the loading
## menu, the main menu, the campaign and its maps); a map's level button starts the level, and the level's end leads
## back to the map: the won screen's Continue (the score saved, SaveData), Play Again, the pause menu (Continue,
## Restart, Close) and the game over menu (Play again, Close). Progress is kept in user://progress.json only.
## In a level the port's Simulator and GameWorld step 60 times a second (the original's fixed GameTime step), the
## Visualizer turns their state into a draw list each frame and the Painter draws it.
## Mouse: the left button is the finger (Began / Moved / Ended at the pointer, in the 480 x 320 screen units the
## original's touches use); the wheel zooms about the pointer, as a pinch would (a desktop addition).
## Optional user args: -- <level> [replay] (a level on its own, no menus) [shot frames, comma separated] [shot dir]: "replay" feeds the recorded
## touches (build/oracle/<level>.play.jsonl) instead of the mouse; at each shot frame the window's picture is saved
## as <shot dir>/<level>_<frame>_window.png, and after the last one the game quits.
extends Node2D

var run: LevelRun = null  # the level running now (its simulation, world, drawing and menus)
var sim: Simulator
var world: GameWorld
var level: LevelData
var vis := Visualizer.new()
var painter := Painter.new()
var frame := 0
var pending: Array = []  # [kind, [Vector2]] touches since the last update
var down := false
var wheel := 0.0
var replay := {}
var shots := {}
var shot_dir := ""
var save: SaveData
var flow: GameFlow = null  # the menus (state != 4: no level running)
var menus: LevelMenus = null
var level_name := ""
var standalone := false  # started on a level by its args: no menus around it


func _ready() -> void:
	if save != null:
		return  # already readied (tests/chain.gd calls _ready before the tree's first frame)
	var args := OS.get_cmdline_user_args()
	save = SaveData.load_from("user://progress.json")
	add_child(painter)
	Engine.physics_ticks_per_second = 60
	if args.is_empty() or args[0] == "boot":
		flow = GameFlow.new(save)
		flow.on_start_level = _start_level
		return
	standalone = true
	level_name = args[0]
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	if args.size() > 1 and args[1] == "replay":
		const ReplayPlay := preload("res://tests/replay_play.gd")
		replay = ReplayPlay.read_touches(root.path_join("build/oracle/%s.play.jsonl" % level_name))
	if args.size() > 2:
		for f in args[2].split(","):
			shots[int(f)] = true
		shot_dir = args[3] if args.size() > 3 else root.path_join("build/shots")
	_load_level(level_name)


## A level from its start (the level's own loading menu, then the game). From the menus the System's fade in
## continues over it (Visualizer's transition) and its clocks count from the boot frame it starts on.
func _load_level(name: String) -> void:
	level_name = name
	run = LevelRun.make(name, not standalone, flow.text if flow != null else {}, [] if standalone else save.upgrades)
	sim = run.sim
	world = run.world
	level = run.level
	vis = run.vis
	menus = run.menus
	frame = 0
	vis.best_score = save.best_score(level_name)
	if standalone:
		return
	vis.on_fade_done = _to_map
	menus.on_restart = func() -> void: _fade_then(_restart)
	menus.on_exit = func() -> void: _fade_then(_leave)


func _start_level(name: String) -> void:
	_load_level(name)
	vis.boot_frames = flow.frame
	vis.fade_state = 1  # the System's fade in, begun by the menus' transition
	vis.fade_t = 0.0
	vis.fade_alpha = 1.0


## The won screen's Continue: the best score and the levels it opens are saved, then the System's transition to
## the menus, which open on the level's map.
func _to_map() -> void:
	var won := sim.won
	if won:
		save.level_won(level_name, sim.score)
	_leave(won)


func _leave(won := false) -> void:
	var rs := [sim.rng.z, sim.rng.w]  # the shared randomizer goes on into the menus
	sim = null
	world = null
	flow.return_to_map(level_name, rs, won)


func _restart() -> void:
	var boot := vis.boot_frames
	_load_level(level_name)
	vis.boot_frames = boot
	vis.fade_state = 1
	vis.fade_t = 0.0
	vis.fade_alpha = 1.0


## A transition (the System's fade out) that ends in `then`.
func _fade_then(then: Callable) -> void:
	vis.on_fade_done = then
	vis.start_fade()


## A window point -> the original's 480 x 320 screen units (widescreen: the picture is centred in a wider viewport).
func _screen(p: Vector2) -> Vector2:
	return Wide.to_screen(p, get_viewport().get_visible_rect().size)


## Widescreen: a touch that begins on a pinned HUD button goes to the button where the original has it (Wide).
func _hud(kind: String, pts: Array) -> Array:
	if not Wide.on or not is_inside_tree():
		return pts
	return Wide.remap_touch(kind, pts, world, vis.won != null or vis.world_menu != null, get_viewport().get_visible_rect().size)


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			down = mb.pressed
			pending.append(["Began" if mb.pressed else "Ended", [_screen(mb.position)]])
		elif mb.pressed and mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			wheel += 1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
			_zoom_at(_screen(mb.position), 1.1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.1)
	elif e is InputEventMouseMotion and down:
		pending.append(["Moved", [_screen((e as InputEventMouseMotion).position)]])


## The wheel: a pinch of one step about the pointer (GameWorld's pinch path: zoom from the base, then the
## translation corrected so the point under the pointer stays).
func _zoom_at(p: Vector2, ratio: float) -> void:
	var tut: Tutorial = sim.tutorial
	if tut.has_flag("FreezeAllInput") or tut.has_flag("FreezeZoom") or world.camera.mode != 2:
		return
	var cam: GameCamera = world.camera
	cam.touched = true
	cam.vel = Vector2.ZERO
	cam.reset_zoom_base()
	cam.apply_zoom_delta(ratio)
	cam.change_zoom_origin(Vector2(p.x + cam.trans.x, p.y + cam.trans.y))
	world.zoom_total += ratio


func _physics_process(_dt: float) -> void:
	if sim == null:
		_menus_process()
		return
	# one touch event of each kind per update at most, in order, as the recordings feed them
	var moved: Variant = null
	for t in pending:
		if t[0] == "Moved":
			moved = t
		else:
			if moved != null:
				world.touch("Moved", _hud("Moved", moved[1]))
				moved = null
			world.touch(t[0], _hud(t[0], t[1]))
	if moved != null:
		world.touch("Moved", _hud("Moved", moved[1]))
	pending.clear()
	var list := run.step(replay.get(frame, []))
	if sim == null:
		# the level's fade out ended in this frame: the System switches to the menus and they run and draw in the
		# same frame (oracle, level 0 won: the menus' black from level frame 10682, the frame the fade ended)
		_menus_process()
		frame += 1
		return
	if menus != null and sim.won and vis.won != null and not vis.won.on_restart.is_valid():
		vis.won.on_restart = func() -> void: _fade_then(_restart)
	painter.list = list
	painter.queue_redraw()
	if shots.has(frame - 1):
		_save_shot(frame - 1)
	frame += 1


## The picture drawn for the previous update (the one on screen now).
func _save_shot(f: int) -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png(shot_dir.path_join("%s_%d_window.png" % [level.name, f]))
	print("shot ", f)
	shots.erase(f)
	if shots.is_empty():
		get_tree().quit()


## The menus (GameFlow) while no level runs: the mouse's touches go to its input, its step gives the draw list.
func _menus_process() -> void:
	for t in pending:
		flow.touch(t[0], t[1])
	pending.clear()
	var list := flow.step()
	if sim == null:
		painter.list = list
		painter.queue_redraw()
