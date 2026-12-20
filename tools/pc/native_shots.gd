extends SceneTree
## Pictures at the monitor's own size (Borderless play): a window of W x H pixels, the render checked to be at that size
## (the picture is the viewport's own pixels, not a smaller one scaled up), level 0 and the campaign's map menu. Needs a
## window (not --headless).
##   ANTHILL_HD=1 ANTHILL_WIDE=1 godot --audio-driver Dummy [--screen 1] --path game -s ../tools/pc/native_shots.gd -- boot OUT W H
## Writes OUT/<W>x<H>_native_level0.png and _map.png and prints the window's, viewport's and picture's sizes.

var main: Node
var out := ""
var want := Vector2i.ZERO


func vp() -> Vector2:
	return root.get_visible_rect().size


func step(n: int) -> void:
	for i in n:
		main._physics_process(0.0)
		if i % 200 == 199:
			await process_frame


func shot(name: String) -> void:
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var p := out.path_join("%dx%d_native_%s.png" % [want.x, want.y, name])
	img.save_png(p)
	print("shot %s %dx%d (window %s, logical viewport %s, scale %s)" % [p, img.get_width(), img.get_height(), root.size, vp(), Vector2(root.size) / vp()])


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	out = a[1]
	want = Vector2i(int(a[2]), int(a[3]))
	DirAccess.make_dir_recursive_absolute(out)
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
	main.set_process_unhandled_input(false)
	main.set_process_input(false)
	main.save.persist = false
	main.save.unlocked = {"level0": true, "level1": true, "level2": true}
	main.save.best = {"level0": 5000}
	_run.call_deferred()


func _run() -> void:
	for i in 30:
		if root.size == want:
			break
		root.mode = Window.MODE_WINDOWED
		root.borderless = true
		root.size = want
		await process_frame
	Wide.apply(root)
	await step(10)
	main.flow._logos_end()
	await step(700)
	main.flow._start_campaign_menu()
	await step(200)
	main.flow.campaign._open_territory(0)
	await step(120)
	await shot("map")
	main._start_level("level0")
	await step(900)
	await shot("level0")
	quit()
