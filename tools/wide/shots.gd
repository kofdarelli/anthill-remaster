extends SceneTree
## Pictures of the real game window (main.gd, as played) at a chosen window size, for looking at widescreen.
##   ANTHILL_HD=1 ANTHILL_WIDE=1 godot --audio-driver Dummy [--screen 1] --path game -s ../tools/wide/shots.gd -- boot OUT W H RUN
## RUN "a": the boot menus with the oracle's taps (title 360, territory 500, map 600), level 0 from its map button
## with the recorded touches (build/oracle/level0.play.jsonl), level frames 1500 and 5000, the won screen (10530).
## RUN "b": the same to level frame 1500, then the pause button where it is drawn, the pause menu.
## RUN "e": level frame 5000, then the camera dragged against the level's top left edge (what lies beyond it).
## RUN "p": level 20 from build/oracle/level20.mortar.play.jsonl (immortal hive): the off-screen mortar bug's pointer
## at the window's edge, frames 6000 and 6750 (level20_<f>).
## RUN "m": the menus only (title, territory, map), then the map's Back clicked where it is drawn (pinned to the
## window's bottom left corner) and checked: the map closes ("map_back").
## Taps go in as mouse events at the window point where the item is drawn (Wide.to_window), so the window's own
## mapping and the HUD's touch remap are what is used. Writes OUT/<W>x<H>_<name>.png. Needs a window (not --headless).

var main: Node
var out := ""
var tag := ""
var steps := 0
var _want := Vector2i.ZERO


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	out = a[1]
	var size := Vector2i(int(a[2]), int(a[3]))
	var run_name: String = a[4] if a.size() > 4 else "a"
	tag = "%dx%d" % [size.x, size.y]
	DirAccess.make_dir_recursive_absolute(out)
	root.borderless = true
	root.size = size
	_want = size
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	main = load("res://main.gd").new()
	root.add_child(main)
	if main.save == null:
		main._ready()
	main.set_physics_process(false)
	main.save.persist = false
	main.save.unlocked = {"level0": true}
	main.save.best = {}
	_run.call_deferred(run_name)


func vp() -> Vector2:
	return root.get_visible_rect().size


func mouse(p: Vector2, pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = pressed
	e.position = Wide.to_window(p, vp())
	main._unhandled_input(e)


## A tap at the screen point where the item is drawn: down in one frame, up in the next.
func tap(p: Vector2) -> void:
	mouse(p, true)
	main._physics_process(0.0)
	mouse(p, false)


func step(n: int) -> void:
	for i in n:
		main._physics_process(0.0)
		steps += 1
		if steps % 300 == 0:
			await process_frame


func shot(name: String) -> void:
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var p := out.path_join("%s_%s.png" % [tag, name])
	img.save_png(p)
	print("shot %s %dx%d (window %s, viewport %s)" % [p, img.get_width(), img.get_height(), root.size, vp()])


func _run(run_name: String) -> void:
	main.set_physics_process(false)  # (ready turned it on again): this script steps the game itself
	var rootdir := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	for i in 30:
		if root.size == _want:
			break
		root.size = _want
		await process_frame
	print("window ", root.size, " wanted ", _want, " viewport ", vp())
	var taps := {}
	for line in FileAccess.get_file_as_string(rootdir.path_join("build/oracle/draws/boot_log.jsonl")).split("\n"):
		if line.begins_with("[\"tap\""):
			var r: Array = JSON.parse_string(line)
			taps[int(r[1])] = Vector2(r[3], r[4])
	var shots := {360: "title", 500: "territory", 600: "map"} if run_name in ["a", "m"] else {}
	for f in range(1, 700):
		if taps.has(f):
			tap(taps[f])
		else:
			await step(1)
		if shots.has(main.flow.frame):
			await shot(shots[main.flow.frame])
		if main.sim != null:
			break
		if run_name == "m" and main.flow.frame == 601:
			var c: CampaignScreens = main.flow.campaign
			var bb: Rect2 = c.control.button_box("button_mainmenu")
			tap(bb.get_center() + Wide.hud_side("corners", bb.get_center(), false) * Wide.margin(vp()))
			await step(30)
			print("map closed by the pinned Back: ", c.sub == null)
			await shot("map_back")
			quit(0)
			return
	if run_name == "p":
		# level 20 from the recording level20.mortar (its touches, the hive kept alive as scripts/immortal_hive.py does):
		# the mortar bug off the screen and its pointer at the window's edge (frame 6750), on the screen (6000 is off too)
		main._load_level("level20")
		const RP := preload("res://tests/replay_play.gd")
		main.replay = RP.read_touches(rootdir.path_join("build/oracle/level20.mortar.play.jsonl"))
		main.run.after_update = func() -> void:
			if not main.sim.hive.is_empty():
				main.sim.hive.hp = main.sim.hive.maxhp
		for f in [6000, 6750]:
			await step(f + 1 - main.frame)
			await shot("level20_%d" % f)
		quit(0)
		return
	# the level again from its first frame without the menus' fade-in, as the recording was made (tools/oracle/play.py:
	# level frame 0 = boot frame 316), so the recorded touches play the same game; the pause and won menus are kept
	main._load_level("level0")
	const ReplayPlay := preload("res://tests/replay_play.gd")
	main.replay = ReplayPlay.read_touches(rootdir.path_join("build/oracle/level0.play.jsonl"))
	if run_name == "w":
		for f in [10480, 10530, 10600]:
			await step(f + 1 - main.frame)
			await shot("won_%d" % f)
	elif run_name == "a":
		for f in [1500, 5000, 10530]:
			await step(f + 1 - main.frame)
			await shot("level0_%d" % f if f < 10500 else "won")
			print("frame %d won %s" % [f, main.sim.won if main.sim != null else "left"])
	elif run_name == "e":
		# the camera against the level's top left edge: a one-finger drag on empty ground pans the free camera
		await step(5001 - main.frame)
		main.replay = {}
		for k in 2:
			var p := Vector2(60, 100)
			mouse(p, true)
			await step(1)
			for i in 20:
				var e := InputEventMouseMotion.new()
				e.position = Wide.to_window(p + Vector2(10, 6) * (i + 1), vp())
				main._unhandled_input(e)
				await step(1)
			mouse(p + Vector2(200, 120), false)
			await step(30)
		await shot("edge")
	else:
		await step(1501 - main.frame)
		main.replay = {}  # the recording's next touches would land in the pause menu
		var pb: Rect2 = main.menus.pause_box
		tap(pb.get_center() + Wide.hud_shift("top", pb.get_center(), false, vp()))
		await step(40)
		print("pause open: ", main.menus.is_pause())
		await shot("pause")
	quit(0)
