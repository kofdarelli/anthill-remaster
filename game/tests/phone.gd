## Phone mode, headless, through main.gd as the app runs it: real fingers (InputEventScreenTouch / ScreenDrag, as the
## Android touch screen sends them; the mouse copy of the first finger dropped). The boot menus with the oracle's taps
## (build/oracle/draws/boot_log.jsonl) as finger taps to level 0, which must start and play; the main menu's Exit hidden
## and no PC layer; then level 11 and a two-finger pinch that must zoom the camera out.
##   ANTHILL_PHONE=1 godot --headless --audio-driver Dummy --path game -s res://tests/phone.gd
extends SceneTree

var main: Node
var fails := 0


func check(what: String, ok: bool) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


## A screen point (480 x 320 units) -> the window point a finger touches.
func win(p: Vector2) -> Vector2:
	if not main.is_inside_tree():
		return p  # main._screen takes points as screen units before the tree's first frame (as tests/chain.gd)
	return p * main.get_viewport().get_visible_rect().size / Wide.SCREEN


func finger(i: int, p: Vector2, down: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.index = i
	e.position = win(p)
	e.pressed = down
	main._unhandled_input(e)


func drag(i: int, p: Vector2) -> void:
	var e := InputEventScreenDrag.new()
	e.index = i
	e.position = win(p)
	main._unhandled_input(e)


func run(n: int) -> void:
	for i in n:
		main._physics_process(0.0)


func _initialize() -> void:
	check("phone mode (ANTHILL_PHONE=1): Pc off", Pc.phone and not Pc.on)
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	main = load("res://main.gd").new()
	get_root().add_child(main)
	if main.save == null:
		main._ready()
	main.save.persist = false
	Pc.persist = false
	main.save.unlocked = {"level0": true}
	check("no PC input layer", main.pcg == null)
	# the mouse copy of a finger is dropped
	var em := InputEventMouseButton.new()
	em.button_index = MOUSE_BUTTON_LEFT
	em.pressed = true
	em.device = InputEvent.DEVICE_ID_EMULATION
	main._unhandled_input(em)
	check("the touch screen's mouse copy dropped", main.pending.is_empty())
	var taps := {}
	for line in FileAccess.get_file_as_string(root.path_join("build/oracle/draws/boot_log.jsonl")).split("\n"):
		if line.begins_with("[\"tap\""):
			var r: Array = JSON.parse_string(line)
			taps[int(r[1])] = Vector2(r[3], r[4])
	var exit_hidden := false
	for f in range(1, 700):
		if main.flow != null and main.flow.current != null and main.flow.current.menu.def_name == "menu_main":
			exit_hidden = main.flow.current.menu.item_state("button_exit") == null or main.flow.current.buttons.get("button_exit", {}).get("hidden", false)
		if taps.has(f):
			finger(0, taps[f], true)
			run(1)
			finger(0, taps[f], false)
		else:
			run(1)
		if main.sim != null:
			break
	check("the main menu's Exit is hidden", exit_hidden)
	check("level 0 started from the map by finger taps", main.sim != null and main.level_name == "level0")
	var uc: int = main.sim.update_count if main.sim != null else 0
	run(1200)
	check("level 0 plays (%d updates in 1200 frames)" % (main.sim.update_count - uc), main.sim != null and main.sim.update_count - uc == 1200)
	check("its music started (World::Start)", Sound._music_file == "Music/time_lapse.mp3")
	# a level without a tutorial: two fingers spread apart zoom in (InputHandler's pinch)
	main._load_level("level11")
	run(120)
	var cam: GameCamera = main.world.camera
	var z0 := cam.zoom
	var c := Vector2(240, 160)
	# fingers 180 apart brought to 60: zoom out (the level opens zoomed in as far as it goes)
	finger(0, c - Vector2(90, 0), true)
	finger(1, c + Vector2(90, 0), true)
	run(1)
	for k in range(1, 21):
		drag(0, c - Vector2(90 - 3 * k, 0))
		drag(1, c + Vector2(90 - 3 * k, 0))
		run(1)
	finger(0, c - Vector2(30, 0), false)
	finger(1, c + Vector2(30, 0), false)
	run(5)
	check("pinch zoom: %.3f -> %.3f (camera mode %d)" % [z0, cam.zoom, cam.mode], absf(cam.zoom - z0) > 0.1)
	print("PHONE OK" if fails == 0 else "PHONE FAILS: %d" % fails)
	main.queue_free()
	quit(0 if fails == 0 else 1)
