extends SceneTree
## Left-button drags in the real game window, with the mouse's events given to the window as the system gives them (in
## window pixels, through Input.parse_input_event: the window's own stretch to the logical viewport and widescreen
## are in the way, as for a player). In a level a press on the hill's white handle (or within a comfortable reach of
## it) and a drag draws a trail; a left drag never moves the view. Needs a window (not --headless).
##   ANTHILL_HD=1 ANTHILL_WIDE=1 godot --audio-driver Dummy [--screen 1] --path game -s ../tools/pc/leftdrag.gd -- boot MODE LEVEL W H
## MODE: windowed (W x H), full (the screen's size, as the Borderless mode of the options) or exclusive (Exclusive
## fullscreen, the options' Fullscreen). Prints one line per case
## and "leftdrag: N failed"; exit code 1 when one failed.

var main: Node
var fails := 0
var win := Vector2i.ZERO


func check(what: String, ok: bool) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func vp() -> Vector2:
	return root.get_visible_rect().size


## A point in the original's screen units -> window pixels.
func px(p: Vector2) -> Vector2:
	var l := Wide.to_window(p, vp())
	return l * Vector2(root.size) / vp()


func mouse(p: Vector2, pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = pressed
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	e.position = px(p)
	e.global_position = e.position
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func motion(p: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = px(p)
	e.global_position = e.position
	e.button_mask = MOUSE_BUTTON_MASK_LEFT
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func step(n: int) -> void:
	for i in n:
		main._physics_process(0.0)
		if i % 100 == 99:
			await process_frame


func key(code: Key) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = true
	main._unhandled_input(e)


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()  # boot MODE LEVEL W H
	win = Vector2i(int(a[3]), int(a[4]))
	Pc.on = true
	Pc.persist = false
	Pc.s = Pc.DEFAULTS.duplicate(true)
	Pc.s.hd = Atlas.hd
	Pc.s.wide = Wide.on
	Pc.keys = Pc.default_keys()
	Pc._loaded = true
	main = load("res://main.gd").new()
	root.add_child(main)
	if main.save == null:
		main._ready()
	main.set_physics_process(false)
	main.save.persist = false
	main.save.unlocked = {"level0": true, "level11": true}
	main.save.best = {}
	_run.call_deferred(a[1], a[2])


func _run(mode: String, level: String) -> void:
	for i in 30:
		if mode == "exclusive":
			root.mode = Window.MODE_EXCLUSIVE_FULLSCREEN
		elif mode == "full":
			root.mode = Window.MODE_FULLSCREEN
		else:
			root.mode = Window.MODE_WINDOWED
			root.borderless = false
			root.size = win
		await process_frame
	Wide.apply(root)
	await process_frame
	print("window ", root.size, " viewport ", vp(), " mode ", mode, " level ", level, " wide ", Wide.on, " hd ", Atlas.hd)
	main.flow._logos_end()
	await step(5)
	main._start_level(level)
	await step(60)
	await _ready_level(level)
	var tut: Tutorial = main.sim.tutorial
	var ts: TrailSim = main.sim.trail_sim
	var cam: GameCamera = main.world.camera
	print("ready: tutorial step '%s', trail state %d" % [tut.step, ts.bt_state])
	var handle := cam.to_screen(ts.end_point())
	print("handle at screen units ", handle, " window pixel ", px(handle))
	var dir := (Vector2(240, 160) - handle).normalized()
	for c in [["on the handle", Vector2.ZERO], ["20 units off", Vector2(20, 0)], ["60 units off", Vector2(0, 60)],
			["120 units off (nothing there)", Vector2(-120, 0)]]:
		var start: Vector2 = handle + c[1]
		var t0: Vector2 = cam.trans
		var n0: int = ts.bt_points.size()
		mouse(start, true)
		await step(2)
		for i in 24:
			motion(start + dir * 90.0 * float(i + 1) / 24.0)
			await step(1)
		await step(2)
		var t1: Vector2 = cam.trans
		var n1: int = ts.bt_points.size()
		mouse(start + dir * 90.0, false)
		await step(30)
		var moved := t1 - t0
		print("  %s: view moved %s, trail points %d -> %d" % [c[0], moved, n0, n1])
		check("%s: the view stays" % c[0], moved.length() < 0.01)
		if c[1].length() <= 60.0:
			check("%s: the trail is drawn" % c[0], n1 > n0)
		if c[1].length() > 60.0:
			check("%s: no trail started" % c[0], n1 == n0)
		await _ready_level(level)
		tut = main.sim.tutorial
		ts = main.sim.trail_sim
		cam = main.world.camera
		handle = cam.to_screen(ts.end_point())
	print("leftdrag: %d failed" % fails)
	quit(1 if fails > 0 else 0)


## The level started and brought to where a trail can be drawn (level 0: its "click and hold the handle" step).
func _ready_level(level: String) -> void:
	main._start_level(level)
	await step(60)
	var tut: Tutorial = main.sim.tutorial
	if level == "level0":
		for k in tut.steps:
			if tut.steps[k].key == "tutorial_level0_step4":
				tut.step = k
				tut.target = k
				tut._new_state()
	for f in 3000:
		if not tut.has_flag("FreezeSimulatorInput") and not tut.has_flag("DisableNewTrail") and not tut.has_flag("FreezeAllInput") \
				and (tut.menu_idle() or not tut.menu_shown) and main.sim.trail_sim.bt_state == 1:
			break
		await step(1)
	await step(30)
