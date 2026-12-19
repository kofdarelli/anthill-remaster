extends SceneTree
## Pictures of PC play in the real game window (main.gd with Pc on, default settings, nothing saved): the options menu
## (its original page, Picture, Keys, Keys scrolled to the bindings, the Reset box, with the keyboard's highlight on Yes
## and the pointer over No), the controls guide (and with the pointer over Change keys), the best scores' two pages, the
## credits' first two panes, the upgrades menu's help and "Skip upgrade?" boxes, a level with
## the toolbar's key hints and the trail pop-up's. Needs a window (not --headless).
##   ANTHILL_HD=1 ANTHILL_WIDE=1 godot --audio-driver Dummy [--screen 1] --path game -s ../tools/pc/shots.gd -- boot OUT W H
## Writes OUT/<W>x<H>_<name>.png.

var main: Node
var out := ""
var tag := ""
var _want := Vector2i.ZERO


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	out = a[1]  # a[0] is "boot" (main.gd's own argument: the game from its boot)
	_want = Vector2i(int(a[2]), int(a[3]))
	tag = "%dx%d" % [_want.x, _want.y]
	DirAccess.make_dir_recursive_absolute(out)
	Pc.on = true
	Pc.persist = false
	Pc.s = Pc.DEFAULTS.duplicate(true)
	Pc.s.window_size = [_want.x, _want.y]
	Pc.s.hd = Atlas.hd
	Pc.s.wide = Wide.on
	Pc.keys = Pc.default_keys()
	Pc._loaded = true
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	main = load("res://main.gd").new()
	root.add_child(main)
	if main.save == null:
		main._ready()
	main.set_physics_process(false)
	# only this script's events: the real pointer over the window would move the hover look (Pc.pointer)
	main.set_process_unhandled_input(false)
	main.set_process_input(false)
	main.save.persist = false
	main.save.unlocked = {"level0": true}
	main.save.best = {}
	_run.call_deferred()


func vp() -> Vector2:
	return root.get_visible_rect().size


func mouse(p: Vector2, pressed: bool, button := MOUSE_BUTTON_LEFT) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	e.position = Wide.to_window(p, vp())
	main._unhandled_input(e)


func tap(p: Vector2) -> void:
	mouse(p, true)
	main._physics_process(0.0)
	mouse(p, false)


func key(code: Key) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = true
	main._unhandled_input(e)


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
	var p := out.path_join("%s_%s.png" % [tag, name])
	img.save_png(p)
	print("shot %s %dx%d" % [p, img.get_width(), img.get_height()])


func _menu_ready() -> bool:
	var f: GameFlow = main.flow
	return f.current != null and f.next_menu == null and f.fade_state == 0 and f.current.menu.anim != GameMenu.OUTRO


func _wait_menu(name: String) -> void:
	for i in 1500:
		if main.flow.current != null and main.flow.current.name == name and _menu_ready():
			break
		await step(1)
		if i % 300 == 299:
			print("  waiting for %s: state %d frame %d current %s" % [name, main.flow.state, main.flow.frame,
				main.flow.current.name if main.flow.current != null else "-"])
	await step(70)  # the intro's fade in and slide


func _run() -> void:
	main.set_physics_process(false)
	for i in 30:
		if root.size == _want:
			break
		root.mode = Window.MODE_WINDOWED
		root.borderless = true
		root.size = _want
		await process_frame
	print("window ", root.size, " viewport ", vp())
	await step(40)
	key(KEY_SPACE)  # the logos end
	print("  logos: state %d frame %d done %s" % [main.flow.state, main.flow.frame, main.flow._logos_done])
	await _wait_menu("menu_main")
	await shot("main_menu")
	tap(main.flow.current.menu.item_box("button_options").get_center())
	await _wait_menu("menu_options")
	await shot("options_game")
	var o: OptionsScreen = main.flow.options
	key(KEY_DOWN)  # the keyboard's highlight on Music Volume
	await step(2)
	await shot("options_game_focus")
	tap(o._tab_box(1).get_center())
	await step(3)
	await shot("options_picture")
	tap(o._tab_box(2).get_center())
	await step(3)
	await shot("options_keys")
	o.row = 2  # the keyboard's highlight on Controls guide's Show
	o._keyboard = true
	await step(2)
	await shot("options_keys_focus")
	o._keyboard = false
	o.wheel(4)
	o.row = 6
	o.slot = 0
	o._keyboard = true
	await step(3)
	await shot("options_keys_bindings")
	o.wheel(30)
	o.row = 26
	o.capture = ["fullscreen", 1]
	await step(3)
	await shot("options_keys_end")
	o.capture = []
	o._keyboard = false
	o.show_page(0)
	await step(2)
	tap(main.flow.current.menu.item_box("button_resetprogress").get_center())
	await step(40)
	await shot("options_reset")
	key(KEY_RIGHT)  # the keyboard's highlight on Yes, the pointer over No
	Pc.pointer = o.confirm.button_box("button_dontrate").get_center()
	await step(2)
	await shot("options_reset_focus")
	Pc.pointer = Vector2(-1e9, -1e9)
	o._confirm_done(false)
	await step(2)
	# the controls guide (as the first Play shows it)
	main.flow.show_controls_guide()
	await _wait_menu("menu_rate")
	await shot("controls_guide")
	var g: MenuScreen = main.flow.current
	Pc.pointer = g.button_box("button_dontrate").get_center()  # the pointer over Change keys
	await step(2)
	await shot("controls_guide_hover")
	Pc.pointer = Vector2(-1e9, -1e9)
	# the best scores with two pages, the second shown (Next pressed)
	for lv in Campaign.get_campaign().order().slice(0, 9):
		main.save.best[lv] = 1000 + lv.length() * 37
	main.flow.transition_to(ExtraScreens.best_scores(main.flow, main.flow._start_main_menu), 1)
	await _wait_menu("menu_rate")
	await shot("best_scores")
	tap(main.flow.current.button_box("button_rate").get_center())
	await step(3)
	await shot("best_scores_2")
	main.save.best = {}
	# the credits (the original's CreditsMenu), the first pane and the next one 5 s later
	main.flow.start_credits_menu()
	await _wait_menu("menu_credits")
	await shot("credits")
	await step(300)
	await shot("credits_2")
	# the upgrades menu's first-visit help, then (three levels won, nothing bought) "Skip upgrade?" on Back
	main.save.seen = {}
	for lv in ["level0", "level1", "level2"]:
		main.save.best[lv] = 99999
	main.flow.start_upgrade_menu()
	await _wait_menu("menu_upgrades")
	await step(30)
	await shot("upgrades_help")
	var um: MenuScreen = main.flow.current
	if um.overlay != null:
		tap(um.overlay.button_box("button_rate").get_center())
	await step(10)
	tap(um.button_box("button_mainmenu").get_center())
	await step(40)
	await shot("upgrades_reminder")
	if um.overlay != null:
		tap(um.overlay.button_box("button_dontrate").get_center())
	await step(5)
	main.save.best = {}
	# a level: the toolbar's key hints, then the trail pop-up's
	main._start_level("level11")
	await step(700)
	await shot("level_hints")
	var sim: Simulator = main.sim
	var at: Vector2 = main.world.camera.to_world(Vector2(240, 170))
	sim.create_trail_menu(at)
	await step(20)
	await shot("popup_hints")
	quit(0)
