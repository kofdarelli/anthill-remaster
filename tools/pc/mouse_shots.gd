extends SceneTree
## Pictures of the Options menu's Keys page with mouse bindings (Mouse Right, Mouse Back, Wheel Up on three actions) and
## of its Picture page in each window mode (the resolution row follows the mode). Needs a window (not --headless).
##   ANTHILL_HD=1 ANTHILL_WIDE=1 godot --audio-driver Dummy [--screen 1] --path game -s ../tools/pc/mouse_shots.gd -- boot OUT W H
## Writes OUT/<W>x<H>_keys_mouse.png, _picture_windowed.png, _picture_borderless.png and _picture_exclusive.png.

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


func tap(p: Vector2) -> void:
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = pressed
		e.position = Wide.to_window(p, vp())
		main._unhandled_input(e)
		if pressed:
			main._physics_process(0.0)


func shot(name: String) -> void:
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var p := out.path_join("%dx%d_%s.png" % [want.x, want.y, name])
	img.save_png(p)
	print("shot %s %dx%d" % [p, img.get_width(), img.get_height()])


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
	Pc.s.window_mode = 0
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
	main.save.unlocked = {"level0": true}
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
	main.flow.start_options_menu(2)
	await step(200)
	var o: OptionsScreen = main.flow.options
	# Mouse Right on Worker, Mouse Back on Soldier's second key, Wheel Up on Spitter: by clicking the slots
	var bind := func(action: String, slot: int, button: MouseButton) -> void:
		var rows: Array = o._rows()
		for i in rows.size():
			if rows[i].kind == "key" and rows[i].action == action:
				o.scroll = i
		tap(o._row_box(0).position + Vector2(100.0 if slot == 0 else 150.0, 9.0))
		await step(2)
		for pressed in [true, false]:
			var e := InputEventMouseButton.new()
			e.button_index = button
			e.pressed = pressed
			e.position = Wide.to_window(Vector2(240, 160), vp())
			main._unhandled_input(e)
	await bind.call("unit1", 0, MOUSE_BUTTON_RIGHT)
	await bind.call("unit2", 1, MOUSE_BUTTON_XBUTTON1)
	await bind.call("unit3", 0, MOUSE_BUTTON_WHEEL_UP)
	var rows: Array = o._rows()
	for i in rows.size():
		if rows[i].kind == "key" and rows[i].action == "unit1":
			o.scroll = i - 1
	await step(5)
	await shot("keys_mouse")
	o.show_page(1)
	await step(3)
	await shot("picture_windowed")
	Pc.s.window_mode = 1
	await step(3)
	await shot("picture_borderless")
	Pc.s.window_mode = 2
	await step(3)
	await shot("picture_exclusive")
	quit()
