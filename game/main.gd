## Level 0, live and playable: the port's Simulator and GameWorld step 60 times a second (the original's fixed
## GameTime step), the Visualizer turns their state into a draw list each frame and the Painter draws it.
## Mouse: the left button is the finger (Began / Moved / Ended at the pointer, in the 480 x 320 screen units the
## original's touches use); the wheel zooms about the pointer, as a pinch would (a desktop addition).
## Optional user args: -- <level> [replay] [shot frames, comma separated] [shot dir]: "replay" feeds the recorded
## touches (build/oracle/<level>.play.jsonl) instead of the mouse; at each shot frame the window's picture is saved
## as <shot dir>/<level>_<frame>_window.png, and after the last one the game quits.
extends Node2D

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


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var level_name: String = args[0] if args.size() > 0 else "level0"
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	if args.size() > 1 and args[1] == "replay":
		const ReplayPlay := preload("res://tests/replay_play.gd")
		replay = ReplayPlay.read_touches(root.path_join("build/oracle/%s.play.jsonl" % level_name))
	if args.size() > 2:
		for f in args[2].split(","):
			shots[int(f)] = true
		shot_dir = args[3] if args.size() > 3 else root.path_join("build/shots")
	var game := GameData.load_all()
	level = LevelData.load_level(level_name, game)
	var rng := Randomizer.new()
	var rs: Dictionary = level.geo.rand_level_ctor
	rng.set_state(int(rs.z), int(rs.w))
	sim = Simulator.new(level, rng)
	sim.load_level()
	world = GameWorld.new(sim)
	sim.make_interfaces = true
	world.enable_ui()
	sim.update()
	add_child(painter)
	Engine.physics_ticks_per_second = 60


func _screen(p: Vector2) -> Vector2:
	var vp := get_viewport().get_visible_rect().size
	return p * Vector2(480.0, 320.0) / vp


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
	# one touch event of each kind per update at most, in order, as the recordings feed them
	var moved: Variant = null
	for t in pending:
		if t[0] == "Moved":
			moved = t
		else:
			if moved != null:
				world.touch("Moved", moved[1])
				moved = null
			world.touch(t[0], t[1])
	if moved != null:
		world.touch("Moved", moved[1])
	pending.clear()
	for t in replay.get(frame, []):
		world.touch(t[0], t[1])
	sim.events.clear()
	world.input()
	sim.update()
	world.input_handler.post_update(Simulator.DT)
	painter.list = vis.build(world, level, frame)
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
