## The game's chain, headless, through main.gd as the window runs it (nothing saved to user://): the boot menus with
## the oracle's taps (build/oracle/draws/boot_log.jsonl) to level 0; in the level the pause button, the pause menu's
## Continue and Restart, the game over menu's Play Again (Restart), the pause menu's Close, back on the map; then a won level 0 (sim.won set and its score given) through the won screen's Continue,
## level 1 open and the best score kept; the upgrades menu it opens (a purchase, the cheats through Buy stars, Back to
## the campaign, Upgrades again, the bought upgrade in the next level); the local best scores.
##   godot --headless --audio-driver Dummy --path game -s res://tests/chain.gd
extends SceneTree

var main: Node
var fails := 0


func check(what: String, ok: bool) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func tap(p: Vector2) -> void:
	main.pending.append(["Began", [p]])
	main._physics_process(0.0)
	main.pending.append(["Ended", [p]])


func run(n: int) -> void:
	for i in n:
		main._physics_process(0.0)


func _initialize() -> void:
	if OS.get_environment("CHAIN_ONLY") == "back":  # just the Esc / Back audit (development)
		_back_audit()
		print("fails: %d" % fails)
		quit(1 if fails else 0)
		return
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	main = load("res://main.gd").new()
	get_root().add_child(main)
	if main.save == null:
		main._ready()  # a script's tree readies its nodes on the first frame, after _initialize
	main.save.persist = false
	# a fresh player's progress, whatever the user folder holds (an owned upgrade or a seen help box changes the
	# upgrades menu after the win: no star to spend, no first-visit box)
	main.save.unlocked = {"level0": true}
	main.save.best = {}
	main.save.upgrades = []
	main.save.seen = {}
	main.save.cheats = {"stars_tier1": false, "stars_tier2": false}
	var taps := {}
	for line in FileAccess.get_file_as_string(root.path_join("build/oracle/draws/boot_log.jsonl")).split("\n"):
		if line.begins_with("[\"tap\""):
			var r: Array = JSON.parse_string(line)
			taps[int(r[1])] = Vector2(r[3], r[4])
	for f in range(1, 700):
		if taps.has(f):
			tap(taps[f])
		else:
			run(1)
		if main.sim != null:
			break
	check("level 0 started from the map (boot frame %d)" % main.flow.frame, main.sim != null and main.level_name == "level0")
	run(600)
	var pb: Rect2 = main.menus.pause_box
	tap(pb.get_center())
	run(60)
	check("pause menu open", main.menus.is_pause())
	# Continue: the menu goes at once and the game runs on
	tap(main.menus.open().menu.item_box("button_continue").get_center())
	run(1)
	var uc: int = main.sim.update_count
	run(10)
	check("Continue closes the pause menu", main.menus.open() == null and main.sim.update_count == uc + 10)
	# Restart from the pause menu: the level again from its start
	tap(pb.get_center())
	run(60)
	var old_sim: Simulator = main.sim
	tap(main.menus.open().menu.item_box("button_playagain").get_center())
	run(90)
	check("Restart from pause starts the level again", main.sim != null and main.sim != old_sim
		and main.menus.open() == null and main.level_name == "level0")
	# Play Again from the game over menu: the level again from its start
	run(30)
	main.menus.open_game_over()
	run(60)
	old_sim = main.sim
	tap(main.menus.open().menu.item_box("button_playagain").get_center())
	run(90)
	check("Play Again from game over starts the level again", main.sim != null and main.sim != old_sim
		and main.menus.open() == null)
	run(30)
	tap(pb.get_center())
	run(60)
	var close: Rect2 = main.menus.open().menu.item_box("button_close")
	tap(close.get_center())
	run(40)
	check("back on the menus after Close", main.sim == null and main.flow.state == 1)
	run(120)
	check("map0 open again", main.flow.campaign != null and main.flow.campaign.map != null)
	# a won level 0: straight to the won screen's Continue
	main._start_level("level0")
	main.sim.won = true
	main.sim.score = 1234
	main._to_map()
	check("best score kept", main.save.best_score("level0") == 1234)
	check("level 1 open", main.save.is_unlocked("level1"))
	check("back on the menus after the win", main.sim == null and main.flow.state == 1)
	run(10)
	# after a win the upgrades menu (Menus::StartPostLoadingMenu: GotoUpgradeScreen), its stars, a purchase, the cheats
	# through Buy stars, Back to the campaign menu with the level's territory open, Upgrades from there
	run(120)
	var um: MenuScreen = main.flow.current
	check("upgrades menu after the win", um != null and um.name == "menu_upgrades"
		and um.labels.label_starsleft_number[1] == str(main.save.free_stars()) and main.save.free_stars() >= 1)
	var free: int = main.save.free_stars()
	tap(um.menu.item_box("button_worker_skill0").get_center())
	run(5)
	check("Speed's info box open", main.flow.upgrades.current == 1 and main.flow.upgrades.selected == "worker_upgrade0")
	tap(um.menu.item_box("button_upgrade").get_center())
	run(5)
	check("Speed bought for 1 star", main.save.has_upgrade("worker_upgrade0") and main.save.free_stars() == free - 1
		and main.flow.upgrades.current == 0)
	tap(um.menu.item_box("button_buystars").get_center())
	run(90)
	var cm: MenuScreen = main.flow.current
	check("cheats open from Buy stars", cm != null and cm.name == "menu_rate" and cm.labels.label_title[1] == "Cheats")
	tap(cm.menu.item_box("button_rate").get_center())
	run(5)
	check("45 stars cheat on", main.save.cheats.stars_tier2 and main.save.bonus_stars() == 45
		and String(cm.labels.label_rate[1]).ends_with("On"))
	tap(cm.menu.item_box("button_rate").get_center())
	run(5)
	check("45 stars cheat off again", not main.save.cheats.stars_tier2 and main.save.bonus_stars() == 0)
	tap(cm.menu.item_box("button_mainmenu").get_center())
	run(120)
	check("Back from the cheats to the upgrades menu", main.flow.current != null and main.flow.current.name == "menu_upgrades")
	tap(main.flow.current.menu.item_box("button_mainmenu").get_center())
	run(120)
	check("Back from the upgrades to the campaign, territory open", main.flow.campaign != null
		and main.flow.current == main.flow.campaign.screen and main.flow.campaign.map != null)
	var ctl: MenuScreen = main.flow.campaign.control
	tap(ctl.menu.item_box("button_upgrades").get_center())
	run(90)
	check("upgrades open from the campaign's Upgrades", main.flow.current != null and main.flow.current.name == "menu_upgrades")
	# the bought upgrade reaches the level: worker MoveSpeed x 1.3
	main._start_level("level0")
	var ms: float = GameData.num(main.sim.game.creeps.worker, "MoveSpeed", 0.0)
	var base: float = GameData.num(GameData.load_all().creeps.worker, "MoveSpeed", 0.0)
	check("Speed upgrade in the level (MoveSpeed %s from %s)" % [ms, base], is_equal_approx(ms, F32.mul(base, F32.r(1.3))))
	main._leave()
	run(200)
	main.flow._start_main_menu()
	run(120)
	tap(main.flow.current.menu.item_box("button_gamecenter").get_center())
	run(90)
	var sm: MenuScreen = main.flow.current
	check("best scores open from Scoreloop", sm != null and sm.labels.label_title[1] == "Best scores"
		and main.save.best_score("level0") == 1234)
	tap(sm.menu.item_box("button_mainmenu").get_center())
	run(120)
	check("Back from the best scores to the main menu", main.flow.current != null and main.flow.current.name == "menu_main")
	_pc_checks()
	print("fails: %d" % fails)
	quit(1 if fails else 0)


# ---- PC play: the keyboard, the mouse's other buttons, the options menu's pages --------------------------------

func key(code: Key) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = true
	main._unhandled_input(e)


func _win(p: Vector2) -> Vector2:
	if not main.is_inside_tree():
		return p
	return Wide.to_window(p, main.get_viewport().get_visible_rect().size)


## A left click (down, up) at a screen point, as the window's mouse gives it.
func click(p: Vector2) -> void:
	mouse(MOUSE_BUTTON_LEFT, p, true)
	run(1)
	mouse(MOUSE_BUTTON_LEFT, p, false)
	run(3)


## The dialogs' round buttons (RoundButton): the controls guide's Change keys and Got it, the Reset box's Yes and No,
## each by a click (on the bubble, and on the label) and by the keyboard (the arrows, Enter, Esc).
func _dialog_checks() -> void:
	var o: OptionsScreen = main.flow.options
	o.scroll = 0
	click(o._row_box(2).get_center())  # the Keys page's Controls guide > Show
	run(90)
	var shown: MenuScreen = main.flow.current
	check("Keys > Show opens the controls guide", shown != null and shown.name == "menu_rate"
		and shown.labels.label_title[1] == "Controls")
	var hit := [""]
	var guide := func() -> MenuScreen:
		hit[0] = ""
		var g := ControlsGuide.make(main.flow, func() -> void: hit[0] = "got it", func() -> void: hit[0] = "change keys")
		main.flow.transition_to(g, 1)
		run(90)
		return g
	var g: MenuScreen = guide.call()
	check("guide: Got it and Change keys are round buttons with their own boxes",
		g.buttons.button_rate.has("box_fn") and g.buttons.button_dontrate.has("box_fn")
		and not g.labels.has("label_rate") and g.button_box("button_rate").size.x > 40.0)
	click(g.button_box("button_rate").get_center())
	check("guide: a click on Got it", hit[0] == "got it")
	g = guide.call()
	var kb := g.button_box("button_dontrate")
	click(Vector2(kb.end.x - 6.0, kb.get_center().y))  # on its label
	check("guide: a click on Change keys' label", hit[0] == "change keys")
	g = guide.call()
	mouse(MOUSE_BUTTON_LEFT, g.button_box("button_rate").get_center(), true)
	run(1)
	check("guide: Got it pressed while held", RoundButton.state_of(g, "button_rate", null) == "pressed")
	mouse(MOUSE_BUTTON_LEFT, g.button_box("button_rate").get_center(), false)
	run(3)
	g = guide.call()
	key(KEY_ENTER)
	run(5)
	check("guide: Enter presses Got it (the highlight starts there)", hit[0] == "got it")
	g = guide.call()
	key(KEY_LEFT)
	run(1)
	check("guide: Left moves the highlight to Change keys", g.focus == "button_dontrate"
		and RoundButton.state_of(g, "button_dontrate", null) == "active")
	key(KEY_ENTER)
	run(5)
	check("guide: Enter presses Change keys", hit[0] == "change keys")
	g = guide.call()
	key(KEY_ESCAPE)
	run(5)
	check("guide: Esc is Got it", hit[0] == "got it")
	# the Reset progress box
	main.flow.start_options_menu(0)
	run(120)
	o = main.flow.options
	var progress := func() -> void:
		main.save.unlocked = {"level0": true, "level1": true}
	var kept := func() -> bool: return main.save.unlocked.has("level1")
	var open_reset := func() -> MenuScreen:
		progress.call()
		click(o.screen.menu.item_box("button_resetprogress").get_center())
		run(2)
		return o.confirm
	var c: MenuScreen = open_reset.call()
	check("Reset progress opens its box with round Yes / No", c != null and c.buttons.button_rate.has("box_fn"))
	click(c.button_box("button_dontrate").get_center())
	check("reset: a click on No closes it, progress kept", o.confirm == null and kept.call())
	c = open_reset.call()
	var yb := c.button_box("button_rate")
	click(Vector2(yb.position.x + 6.0, yb.get_center().y))  # on its label
	check("reset: a click on Yes' label resets", o.confirm == null and not kept.call())
	c = open_reset.call()
	key(KEY_ESCAPE)
	run(5)
	check("reset: Esc is No", o.confirm == null and kept.call())
	c = open_reset.call()
	key(KEY_ENTER)
	run(5)
	check("reset: Enter with no choice made is No", o.confirm == null and kept.call())
	c = open_reset.call()
	key(KEY_RIGHT)
	run(1)
	check("reset: Right highlights Yes", c.focus == "button_rate" and RoundButton.state_of(c, "button_rate", null) == "active")
	key(KEY_ENTER)
	run(5)
	check("reset: Enter on Yes resets", o.confirm == null and not kept.call())
	main.save.unlocked = {"level0": true}
	o.show_page(2)


func mouse(button: MouseButton, p: Vector2, pressed: bool, shift := false) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.position = _win(p)
	e.pressed = pressed
	e.shift_pressed = shift
	e.factor = 1.0
	main._unhandled_input(e)


func motion(p: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = _win(p)
	main._unhandled_input(e)


## The credits (a tap on the main menu's Credits, the next pane after 5 s, Esc back) and the upgrades menu's two boxes
## (the first-visit help, Enter closes it; Back with stars unspent: "Skip upgrade?", Esc is No, Right + Enter leaves).
func _credits_and_upgrade_boxes() -> void:
	tap(main.flow.current.menu.item_box("button_credits").get_center())
	run(90)
	var cr: CreditsScreen = main.flow.credits
	check("Credits opens from the main menu", cr != null and main.flow.current == cr.screen and cr.pane == 0)
	run(320)
	check("the credits turn to their next pane after 5 s (pane %d)" % cr.pane, cr.pane == 1)
	key(KEY_ESCAPE)
	run(120)
	check("Esc goes back from the credits", main.flow.current != null and main.flow.current.name == "menu_main")
	main.save.seen = {}
	main.save.best = {"level0": 99999, "level1": 99999, "level2": 99999}
	main.flow.start_upgrade_menu()
	var up: UpgradeScreen = main.flow.upgrades
	for i in 400:
		run(1)
		if up.screen.overlay != null:
			break
	check("the upgrades menu's first visit shows its help box", up.screen.overlay != null
		and up.screen.overlay.buttons.button_rate.has("box_fn") and main.save.seen.get("UpgradeHelpShown", false))
	key(KEY_ENTER)
	run(5)
	check("Enter closes the help", up.screen.overlay == null and main.flow.current == up.screen)
	key(KEY_ESCAPE)
	run(5)
	check("Back with stars unspent asks \"Skip upgrade?\"", up.screen.overlay != null and up.screen.overlay.focus == "button_dontrate")
	key(KEY_ESCAPE)
	run(5)
	check("Esc is No: the upgrades menu stays", up.screen.overlay == null and main.flow.current == up.screen)
	key(KEY_ESCAPE)
	run(5)
	key(KEY_RIGHT)
	run(1)
	key(KEY_ENTER)
	run(150)
	check("Yes leaves the upgrades menu", main.flow.current != up.screen)
	main.save.best = {}
	main.flow._start_main_menu()
	for i in 300:
		run(1)
		if main.flow.current != null and main.flow.current.name == "menu_main" and main.flow.next_menu == null and main.flow.fade_state == 0:
			break
	run(30)


## The mouse's other ways in: the middle-button drag and Shift+wheel move the view, a touchpad pinch zooms, the side
## Back button and a right click go back (a level: pause and continue; the menus: Back).
func _mouse_extras() -> void:
	_level("level11", 400)
	var cam: GameCamera = main.world.camera
	var moved := func(f: Callable) -> Array:
		var t0: Vector2 = cam.trans
		var z0: float = cam.zoom
		f.call()
		run(3)
		return [cam.trans - t0, cam.zoom - z0]
	var r: Array = moved.call(func() -> void:
		mouse(MOUSE_BUTTON_MIDDLE, Vector2(300, 160), true)
		for i in 10:
			motion(Vector2(300 - 8 * (i + 1), 160 - 3 * (i + 1)))
			run(1)
		mouse(MOUSE_BUTTON_MIDDLE, Vector2(220, 130), false))
	if r[0] == Vector2.ZERO:  # at the map's edge: the other way
		r = moved.call(func() -> void:
			mouse(MOUSE_BUTTON_MIDDLE, Vector2(180, 160), true)
			for i in 10:
				motion(Vector2(180 + 8 * (i + 1), 160 + 3 * (i + 1)))
				run(1)
			mouse(MOUSE_BUTTON_MIDDLE, Vector2(260, 190), false))
	check("middle-drag moves the view (%s), no zoom" % r[0], r[0] != Vector2.ZERO and r[1] == 0.0)
	r = moved.call(func() -> void:
		for i in 3:
			mouse(MOUSE_BUTTON_WHEEL_DOWN, Vector2(240, 160), true, true)
			run(1))
	if r[0] == Vector2.ZERO:
		r = moved.call(func() -> void:
			for i in 3:
				mouse(MOUSE_BUTTON_WHEEL_UP, Vector2(240, 160), true, true)
				run(1))
	check("Shift+wheel moves the view sideways (%s), no zoom" % r[0], r[0].x != 0.0 and r[0].y == 0.0 and r[1] == 0.0)
	r = moved.call(func() -> void:
		var g := InputEventMagnifyGesture.new()
		g.factor = 0.8
		g.position = _win(Vector2(240, 160))
		main._unhandled_input(g))
	if r[1] == 0.0:
		r = moved.call(func() -> void:
			var g := InputEventMagnifyGesture.new()
			g.factor = 1.25
			g.position = _win(Vector2(240, 160))
			main._unhandled_input(g))
	check("a touchpad pinch zooms (%.3f)" % r[1], r[1] != 0.0)
	mouse(MOUSE_BUTTON_XBUTTON1, Vector2(240, 160), true)
	mouse(MOUSE_BUTTON_XBUTTON1, Vector2(240, 160), false)
	run(60)
	check("the side Back button pauses a level", main.menus.is_pause())
	mouse(MOUSE_BUTTON_RIGHT, Vector2(240, 160), true)
	mouse(MOUSE_BUTTON_RIGHT, Vector2(240, 160), false)
	run(10)
	check("a right click on the pause menu continues", main.menus.open() == null)
	mouse(MOUSE_BUTTON_XBUTTON1, Vector2(240, 160), true)
	run(60)
	mouse(MOUSE_BUTTON_XBUTTON1, Vector2(240, 160), true)
	run(10)
	check("the side Back button on the pause menu continues", main.menus.open() == null)


## The Picture page's resolution row in each window mode, on a monitor of 2560 x 1440 (usable 2560 x 1392, the taskbar
## taken off), and the settings of the first run and of an older settings file.
func _picture_page_checks(o: OptionsScreen) -> void:
	var keep_s: Dictionary = Pc.s.duplicate(true)
	Pc.fake_screen = [[2560, 1440], [2560, 1392]]
	var w: Window = o._window()
	check("a first run is Borderless with no window size chosen", Pc.DEFAULTS.window_mode == 1 and Pc.DEFAULTS.window_size == [0, 0])
	check("the monitor's own size is read in real pixels (%s)" % [Pc.native_size(w)], Pc.native_size(w) == [2560, 1440])
	# windowed: the sizes that fit, the monitor's own size among them, and the largest that fits chosen at first
	Pc.s.window_mode = 0
	Pc.s.window_size = [0, 0]
	var rows: Array = o._picture_rows()
	var r: Dictionary = rows[1]
	check("Windowed: the row is 'Window size', editable, with the monitor's own size (a window of it is made as large as fits)", r.label == "Window size" and r.enabled
		and "2560 x 1440" in r.values and "1920 x 1080" in r.values and not "3840 x 2160" in r.values)
	check("Windowed, first time: the largest that fits the usable area (%s)" % r.values[r.index], Pc.window_size(w) == [2560, 1080] and r.values[r.index] == "2560 x 1080")
	r.set.call(r.values.find("1920 x 1080"))
	check("Windowed: a size chosen is kept (%s)" % [Pc.get_s("window_size")], Pc.window_size(w) == [1920, 1080] and o._picture_rows()[1].values[o._picture_rows()[1].index] == "1920 x 1080")
	# borderless: the monitor's resolution, not editable
	Pc.s.window_mode = 1
	r = o._picture_rows()[1]
	check("Borderless: 'Resolution' shows the screen's own, greyed (%s)" % [r.values], r.label == "Resolution" and r.values == ["2560 x 1440 (screen)"] and not r.enabled)
	# exclusive fullscreen: its own resolutions, applied from the settings
	Pc.s.window_mode = 2
	Pc.s.fs_size = [0, 0]
	r = o._picture_rows()[1]
	check("Exclusive fullscreen: 'Resolution', editable, the monitor's own first chosen (%s)" % [r.values], r.label == "Resolution" and r.enabled
		and r.values[r.index] == "2560 x 1440" and "1920 x 1080" in r.values and not "3840 x 2160" in r.values and Pc.fullscreen_size(w) == [2560, 1440])
	r.set.call(r.values.find("1920 x 1080"))
	check("Exclusive fullscreen: a resolution chosen is the one applied (%s)" % [Pc.fullscreen_size(w)], Pc.fullscreen_size(w) == [1920, 1080])
	# a monitor change: a resolution this monitor does not have falls back to its own
	Pc.fake_screen = [[1920, 1080], [1920, 1040]]
	check("a resolution the monitor does not have falls back to its own", Pc.fullscreen_size(w) == [1920, 1080] and Pc.fullscreen_sizes(w)[-1] == [1920, 1080])
	Pc.fake_screen = [[2560, 1440], [2560, 1392]]
	# an older settings file keeps its choices (a window of 1440 x 960, windowed)
	_reload('{"window_mode": 0, "window_size": [1440, 960]}', false)
	check("an older file's window mode and size are kept", int(Pc.s.window_mode) == 0 and Pc.window_size(w) == [1440, 960])
	_reload('{"vsync": false}', false)
	check("a file with no window settings gets the first run's", int(Pc.s.window_mode) == 1 and Pc.s.window_size == [0, 0])
	Pc.fake_screen = []
	Pc.s = keep_s


## The row of an action on the Keys page, and a left click on one of its two slots (the page scrolled to it).
func _slot_click(o: OptionsScreen, action: String, slot: int) -> void:
	var rows: Array = o._rows()
	for i in rows.size():
		if rows[i].kind == "key" and rows[i].action == action:
			o.scroll = i
	tap(o._row_box(0).position + Vector2(100.0 if slot == 0 else 150.0, 9.0))
	run(1)


func _button(b: MouseButton) -> void:
	mouse(b, Vector2(240, 160), true)
	mouse(b, Vector2(240, 160), false)


## The settings file's text read back as Pc does at the start (a file in user://, taken away after).
func _reload(text: String, keep_settings := true) -> void:
	var path := "user://chain_mouse_bindings.json"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	var keep := Pc.s.duplicate(true)
	Pc.load_settings(path)
	if keep_settings:
		Pc.s = keep
	DirAccess.remove_absolute(path)


func _mouse_binding_keys_page(o: OptionsScreen) -> String:
	# Right, side Back and Wheel Up bound by clicking the slots, then the next button
	_slot_click(o, "unit1", 0)
	_button(MOUSE_BUTTON_RIGHT)
	var b: Variant = Pc.keys.unit1[0]
	check("a slot waiting takes Mouse Right (not a cancel)", o.capture.is_empty() and Pc.is_mouse(b) and int(b.m) == MOUSE_BUTTON_RIGHT
		and Pc.key_name(b) == "Mouse Right")
	_slot_click(o, "unit2", 1)
	_button(MOUSE_BUTTON_XBUTTON1)
	b = Pc.keys.unit2[1]
	check("a slot takes Mouse Back", o.capture.is_empty() and Pc.is_mouse(b) and int(b.m) == MOUSE_BUTTON_XBUTTON1 and Pc.key_name(b) == "Mouse Back")
	_slot_click(o, "unit3", 0)
	_button(MOUSE_BUTTON_WHEEL_UP)
	b = Pc.keys.unit3[0]
	check("a slot takes Wheel Up", o.capture.is_empty() and Pc.is_mouse(b) and int(b.m) == MOUSE_BUTTON_WHEEL_UP and Pc.key_name(b) == "Wheel Up")
	_slot_click(o, "unit4", 0)
	mouse(MOUSE_BUTTON_WHEEL_DOWN, Vector2(240, 160), true, true)
	check("modifiers are kept (Shift+Wheel Down)", Pc.key_name(Pc.keys.unit4[0]) == "Shift+Wheel Down")
	for n in [[MOUSE_BUTTON_MIDDLE, "Mouse Middle"], [MOUSE_BUTTON_WHEEL_LEFT, "Wheel Left"], [MOUSE_BUTTON_WHEEL_RIGHT, "Wheel Right"], [MOUSE_BUTTON_XBUTTON2, "Mouse Forward"]]:
		_slot_click(o, "delete_trail", 1)
		_button(n[0])
		check("names: %s" % n[1], Pc.key_name(Pc.keys.delete_trail[1]) == n[1])
	Pc.rebind("delete_trail", 1, null)
	Pc.rebind("unit4", 0, Pc._bind(KEY_4))
	# the "Mouse" column gives up a hard-coded use whose button is bound
	check("the Mouse column drops a use whose button is bound (Right, Back, Wheel Up taken; Wheel Down free)",
		Pc.mouse_alt("back") == "-" and Pc.mouse_alt("cam_up") == "-" and Pc.mouse_alt("zoom_in") == "-" and Pc.mouse_alt("zoom_out") == "Wheel down")
	# the shown rows, saved and reloaded
	var text := Pc.to_json()
	var d: Variant = JSON.parse_string(text)
	check("saved with the other bindings", d is Dictionary and d.keys.unit1[0].m == MOUSE_BUTTON_RIGHT and d.keys.unit2[1].m == MOUSE_BUTTON_XBUTTON1 and d.keys.unit3[0].m == MOUSE_BUTTON_WHEEL_UP and d.keys.unit1[1].k == KEY_KP_1)
	Pc.reset_keys()
	_reload(text)
	check("reloaded: Right, Back and Wheel Up come back with their names", Pc.key_name(Pc.keys.unit1[0]) == "Mouse Right"
		and Pc.key_name(Pc.keys.unit2[1]) == "Mouse Back" and Pc.key_name(Pc.keys.unit3[0]) == "Wheel Up" and Pc.keys.unit2[0].k == KEY_2)
	# old files (keys only) and a left button in a file
	_reload('{"keys": {"unit1": [{"k": %d, "alt": false, "ctrl": false, "shift": true}, null], "unit2": [{"m": 1, "k": 0}, {"m": 2}]}}' % KEY_Q)
	check("an old file still loads (Shift+Q), a left button in a file is dropped",
		Pc.key_name(Pc.keys.unit1[0]) == "Shift+Q" and Pc.keys.unit1[1] == null and Pc.keys.unit2[0] == null and Pc.key_name(Pc.keys.unit2[1]) == "Mouse Right")
	_reload(text)
	# Esc cancels; a left click never binds
	_slot_click(o, "unit4", 0)
	check("a slot waits", o.capture == ["unit4", 0])
	key(KEY_ESCAPE)
	check("Esc cancels the wait and keeps the key", o.capture.is_empty() and int(Pc.keys.unit4[0].k) == KEY_4)
	_slot_click(o, "unit4", 0)
	click(o._row_box(0).position + Vector2(20.0, 9.0))  # a left click elsewhere (the action's name)
	check("a left click elsewhere cancels the wait, binds nothing", o.capture.is_empty() and int(Pc.keys.unit4[0].k) == KEY_4 and not Pc.is_mouse(Pc.keys.unit4[0]))
	_slot_click(o, "unit4", 0)
	check("a left click on a slot waits again, never binds", o.capture == ["unit4", 0] and not Pc.is_mouse(Pc.keys.unit4[0]))
	key(KEY_ESCAPE)
	# a right click on a slot when nothing waits clears it, even while Right is bound
	_slot_click(o, "unit1", 0)
	_button(MOUSE_BUTTON_RIGHT)
	check("unit1 on Mouse Right", Pc.key_name(Pc.keys.unit1[0]) == "Mouse Right")
	o.scroll = 0
	var rows: Array = o._rows()
	for i in rows.size():
		if rows[i].kind == "key" and rows[i].action == "unit1":
			o.scroll = i
	var at := o._row_box(0).position + Vector2(100.0, 9.0)
	mouse(MOUSE_BUTTON_RIGHT, at, true)
	mouse(MOUSE_BUTTON_RIGHT, at, false)
	run(2)
	check("a right click on a key slot clears it (Right being bound to it)", Pc.keys.unit1[0] == null and o.page == 2)
	Pc.reset_keys()
	check("reset: the Mouse column has its uses again", Pc.mouse_alt("back") == "Right, side Back" and Pc.mouse_alt("cam_up") == "Right-drag")
	return text


## Bound buttons act in a level, from the settings file as the game reads them: Right buys (the right-click cancel gives
## way), the side Back held zooms out, Wheel Up moves the view a step per notch (the wheel's zoom gives way).
func _mouse_binding_play(lv: String, by_tap: Array, text: String) -> void:
	_reload(text)
	Pc.rebind("zoom_out", 0, {"k": 0, "m": MOUSE_BUTTON_XBUTTON1, "alt": false, "ctrl": false, "shift": false})
	Pc.rebind("cam_left", 0, {"k": 0, "m": MOUSE_BUTTON_WHEEL_UP, "alt": false, "ctrl": false, "shift": false})
	Pc.rebind("cam_right", 0, {"k": 0, "m": MOUSE_BUTTON_WHEEL_DOWN, "alt": false, "ctrl": false, "shift": false})
	_level(lv, 400)
	_button(MOUSE_BUTTON_RIGHT)
	run(31)
	var by_right := [main.sim.food, main.sim.update_count, main.sim.creeps.size()]
	check("a bound Mouse Right buys as a tap on the worker button does (%s, tap %s)" % [by_right, by_tap], by_right == by_tap)
	_level(lv, 400)
	var cam: GameCamera = main.world.camera
	var z0: float = cam.zoom
	Pc.fake_buttons[MOUSE_BUTTON_XBUTTON1] = true  # a headless Input does not follow the mouse's buttons
	check("a button held counts for held()", Pc.held("zoom_out") and not Pc.held("zoom_in"))
	mouse(MOUSE_BUTTON_XBUTTON1, Vector2(240, 160), true)
	run(10)
	var z1: float = cam.zoom
	check("the side Back held zooms out (%.3f to %.3f), and does not pause" % [z0, z1], z1 < z0 and not main.menus.is_pause())
	Pc.fake_buttons.clear()
	mouse(MOUSE_BUTTON_XBUTTON1, Vector2(240, 160), false)
	run(10)
	var z2: float = cam.zoom
	run(5)
	check("let go, it stops (%.3f)" % z2, cam.zoom == z2 and not Pc.held("zoom_out"))
	_level(lv, 400)
	var steps := func(button: MouseButton, n: int) -> Array:
		_level(lv, 400)
		cam = main.world.camera
		var t0: Vector2 = cam.trans
		var zz: float = cam.zoom
		for i in n:
			mouse(button, Vector2(240, 160), true)
			run(1)
		run(3)
		return [cam.trans - t0, cam.zoom - zz]
	var button: MouseButton = MOUSE_BUTTON_WHEEL_UP
	var one: Array = steps.call(button, 1)
	if one[0] == Vector2.ZERO:
		button = MOUSE_BUTTON_WHEEL_DOWN
		one = steps.call(button, 1)
	var three: Array = steps.call(button, 3)
	check("a bound wheel moves the view a step per notch (1: %s, 3: %s), not the zoom" % [one[0], three[0]],
		one[0].x != 0.0 and one[0].y == 0.0 and one[1] == 0.0 and three[1] == 0.0 and absf(three[0].x) > absf(one[0].x))
	_level(lv, 10)
	Pc.reset_keys()


## A bound button acts in the menus too: the middle button as Back on the options menu.
func _mouse_binding_menu() -> void:
	tap(main.flow.current.menu.item_box("button_options").get_center())
	run(90)
	var o: OptionsScreen = main.flow.options
	check("Options opens again", o != null and main.flow.current == o.screen)
	Pc.rebind("back", 1, {"k": 0, "m": MOUSE_BUTTON_MIDDLE, "alt": false, "ctrl": false, "shift": false})
	_button(MOUSE_BUTTON_MIDDLE)
	run(120)
	check("a bound Mouse Middle goes back from Options", main.flow.current != null and main.flow.current.name == "menu_main")
	Pc.reset_keys()


## PC play: a left drag that starts off the handle moves no view; one that starts on it (or near it) draws the trail.
## (tools/pc/leftdrag.sh does the same in a real window at 1440 x 960.)
func _left_drag_checks() -> void:
	_level("level11", 400)
	var cam: GameCamera = main.world.camera
	var ts: TrailSim = main.sim.trail_sim
	var h := cam.to_screen(ts.end_point())
	var dir := (Vector2(240, 160) - h).normalized()
	var drag := func(start: Vector2) -> void:
		mouse(MOUSE_BUTTON_LEFT, start, true)
		run(2)
		for i in 12:
			motion(start + dir * 90.0 * float(i + 1) / 12.0)
			run(1)
		mouse(MOUSE_BUTTON_LEFT, start + dir * 90.0, false)
		run(30)
	var t0: Vector2 = cam.trans
	drag.call(h + Vector2(-130, 0))
	check("PC: a left drag that starts off the handle does not move the view", cam.trans == t0 and not main.world.finger_pans)
	_level("level11", 400)
	cam = main.world.camera
	ts = main.sim.trail_sim
	h = cam.to_screen(ts.end_point())
	t0 = cam.trans
	var n0 := ts.bt_points.size()
	drag.call(h + Vector2(0, 60))  # within the comfortable reach (the original's 48 units, larger for the mouse)
	check("PC: a left drag from near the handle draws a trail, the view stays", ts.bt_points.size() > n0 and cam.trans == t0)


## A fresh level for the PC checks, run `n` updates in.
func _level(name: String, n: int) -> void:
	main._start_level(name)
	run(n)


## A new game with PC play on (default settings and keys, nothing saved, no HD or widescreen), brought to the logos.
func _pc_game() -> void:
	if main != null:
		get_root().remove_child(main)
		main.free()
	Pc.on = true
	Pc.persist = false
	Pc.s = Pc.DEFAULTS.duplicate(true)
	Pc.s.hd = false
	Pc.s.wide = false
	Pc.keys = Pc.default_keys()
	Pc._loaded = true
	main = load("res://main.gd").new()
	get_root().add_child(main)
	if main.save == null:
		main._ready()
	main.save.persist = false
	# a fresh player's progress, whatever the user folder holds (an owned upgrade or a seen help box changes the
	# upgrades menu after the win: no star to spend, no first-visit box)
	main.save.unlocked = {"level0": true}
	main.save.best = {}
	main.save.upgrades = []
	main.save.seen = {}
	main.save.cheats = {"stars_tier1": false, "stars_tier2": false}
	for i in 400:
		run(1)
		if main.flow.state == 0 and main.flow.frame > 30:
			break


func _pc_checks() -> void:
	# a second game with PC play on
	_pc_game()
	check("PC play on in the second game", main.pcg != null)
	# the logos: a key ends them
	key(KEY_ENTER)
	check("a key ends the logos", main.flow._logos_done)
	for i in 900:
		run(1)
		if main.flow.current != null and main.flow.current.name == "menu_main" and main.flow.next_menu == null and main.flow.fade_state == 0:
			break
	run(60)
	check("main menu reached", main.flow.current != null and main.flow.current.name == "menu_main")
	_credits_and_upgrade_boxes()
	# Options from the main menu (a tap on its button), its Picture and Keys pages
	tap(main.flow.current.menu.item_box("button_options").get_center())
	run(90)
	var o: OptionsScreen = main.flow.options
	check("Options opens from the main menu", o != null and main.flow.current == o.screen)
	tap(o._tab_box(1).get_center())
	run(2)
	var pic: Array = o._rows()
	check("Picture page shown (%d rows)" % pic.size(), o.page == 1 and pic.size() >= 6 and pic[0].label == "Window mode")
	_picture_page_checks(o)
	tap(o._tab_box(2).get_center())
	run(2)
	var kr: Array = o._rows()
	check("Keys page lists every action (%d rows)" % kr.size(), o.page == 2 and kr.size() == Pc.ACTIONS.size() + 5)
	# rebinding: a click on unit1's first key, then Q; then W (cam_up's) swaps: cam_up gets Q
	var idx := -1
	for i in kr.size():
		if kr[i].kind == "key" and kr[i].action == "unit1":
			idx = i
	o.scroll = idx
	tap(o._row_box(0).position + Vector2(100, 9))
	run(1)
	check("a click on a key waits for a new one", o.capture == ["unit1", 0])
	key(KEY_Q)
	check("unit1 rebound to Q", Pc.keys.unit1[0] != null and int(Pc.keys.unit1[0].k) == KEY_Q)
	tap(o._row_box(0).position + Vector2(100, 9))
	run(1)
	key(KEY_W)
	check("a taken key swaps (cam_up gets Q)", int(Pc.keys.unit1[0].k) == KEY_W and int(Pc.keys.cam_up[0].k) == KEY_Q)
	Pc.reset_keys()
	check("reset keys", int(Pc.keys.unit1[0].k) == KEY_1 and int(Pc.keys.cam_up[0].k) == KEY_W)
	var level_json := _mouse_binding_keys_page(o)
	_dialog_checks()
	# a rebound key works in the game: unit1 on Q buys as 1 did (below, after the comparison)
	key(KEY_ESCAPE)
	run(120)
	check("Esc goes back from Options to the main menu", main.flow.current != null and main.flow.current.name == "menu_main")
	_mouse_binding_menu()
	# keyboard buying matches tapping: the same level twice, a tap on the worker button vs the key, same events after
	var lv := "level11"
	_level(lv, 400)
	var hidden: bool = main.sim.tutorial.has_flag("HideToolbar")
	var wb: Dictionary = main.world.toolbar[0]
	var c := Vector2.ZERO
	for p in wb.points:
		c += Vector2(p[0], p[1])
	c /= float(wb.points.size())
	tap(c)
	run(30)
	var by_tap := [main.sim.food, main.sim.update_count, main.sim.creeps.size()]
	_level(lv, 400)
	key(KEY_1)
	run(1)
	run(30)
	var by_key := [main.sim.food, main.sim.update_count, main.sim.creeps.size()]
	_level(lv, 400)
	run(31)
	var none := [main.sim.food, main.sim.update_count, main.sim.creeps.size()]
	check("key 1 buys as a tap on the worker button does (food, updates, creeps: tap %s, key %s, neither %s; toolbar hidden: %s)"
		% [by_tap, by_key, none, hidden], by_tap == by_key and by_tap != none)
	_level(lv, 400)
	Pc.rebind("unit1", 0, {"k": KEY_Q, "alt": false, "ctrl": false, "shift": false})
	key(KEY_Q)
	run(31)
	var by_q := [main.sim.food, main.sim.update_count, main.sim.creeps.size()]
	check("a rebound key (Q) buys the same", by_q == by_tap)
	Pc.reset_keys()
	_mouse_binding_play(lv, by_tap, level_json)
	# the level 0 tutorial's scroll and zoom steps with the keyboard, the right button and the wheel; Enter = Next
	_level("level0", 1)
	var tut: Tutorial = main.sim.tutorial
	var seen := {}
	var dragging := false
	for f in 6000:
		seen[tut.step] = true
		if tut.step == "the_hive" or seen.has("the_hive"):
			break
		if tut.menu_idle() and tut.next_enabled() and f % 10 == 0:
			key(KEY_ENTER)
		if tut.step == "scroll" and tut.menu_idle():
			if f % 200 < 100:
				Pc.fake_held["cam_right"] = true
			else:
				Pc.fake_held.erase("cam_right")
				var p := Vector2(240 + 60 * sin(f * 0.1), 160)
				if not dragging:
					mouse(MOUSE_BUTTON_RIGHT, p, true)
					dragging = true
				motion(p)
		else:
			Pc.fake_held.erase("cam_right")
			if dragging:
				mouse(MOUSE_BUTTON_RIGHT, Vector2(240, 160), false)
				dragging = false
		if tut.step == "zoom" and tut.menu_idle() and f % 4 == 0:
			mouse(MOUSE_BUTTON_WHEEL_UP if f % 16 < 8 else MOUSE_BUTTON_WHEEL_DOWN, Vector2(240, 160), true)
		run(1)
	Pc.fake_held.clear()
	check("tutorial scroll step done with keys and right-drag", seen.has("zoom"))
	check("tutorial zoom step done with the wheel", seen.has("the_hive"))
	# Esc pauses, Enter continues
	key(KEY_ESCAPE)
	run(60)
	check("Esc opens the pause menu", main.menus.is_pause())
	key(KEY_ENTER)
	run(10)
	check("Enter continues", main.menus.open() == null)
	key(KEY_P)
	run(60)
	key(KEY_P)
	run(10)
	check("P pauses and P again continues", main.menus.open() == null)
	_left_drag_checks()
	_mouse_extras()
	_back_audit()


# ---- Esc, Backspace, the mouse's side Back and a right click on every screen ----------------------------------------

## What a screen shows, as far as going back changes it.
func _sig() -> String:
	var f: GameFlow = main.flow
	var out := ["state %d" % f.state]
	if main.sim != null:
		out.append("level")
		out.append("menu " + (main.menus.open().name if main.menus != null and main.menus.open() != null else "-"))
		out.append("won " + str(main.vis.won != null))
	elif f.state == 0:
		out.append("logos " + str(f._logos_done))
	else:
		var c: MenuScreen = f.current
		out.append(c.name if c != null else "-")
		out.append("next " + (f.next_menu.name if f.next_menu != null else "-"))
		if c != null:
			out.append("overlay " + (c.overlay.name if c.overlay != null else "-"))
		if f.options != null and c == f.options.screen:
			out.append("page %d confirm %s wait %s" % [f.options.page, f.options.confirm != null, f.options.capture])
		if f.campaign != null and c == f.campaign.screen:
			out.append("map " + str(f.campaign.sub != null))
		if f.upgrades != null and c == f.upgrades.screen:
			out.append("info %d" % f.upgrades.current)
	return " | ".join(out)


func _mouse_at(button: MouseButton, p: Vector2) -> void:
	mouse(button, p, true)
	mouse(button, p, false)


## The four ways back, by name.
const BACK_INPUTS := ["Esc", "Backspace", "side Back", "right click"]


func _press_back(how: String) -> void:
	match how:
		"Esc":
			key(KEY_ESCAPE)
		"Backspace":
			key(KEY_BACKSPACE)
		"side Back":
			_mouse_at(MOUSE_BUTTON_XBUTTON1, Vector2(1, 1))
		"right click":
			_mouse_at(MOUSE_BUTTON_RIGHT, Vector2(1, 1))


func _to_main() -> void:
	main.flow._start_main_menu()
	_settle()


## Runs until the screen has stopped changing (its transitions and intros done): the same for 30 updates in a row.
func _settle(at_least := 15) -> void:
	var last := ""
	var stable := 0
	for i in 900:
		run(1)
		var now := _sig()
		stable = stable + 1 if now == last else 0
		last = now
		var f: GameFlow = main.flow
		var moving: bool = main.sim == null and f.state == 1 and (f.next_menu != null or f.fade_state != 0 or f.current == null
			or f.current.menu.anim != GameMenu.IDLE)
		if i >= at_least and stable >= 30 and not moving:
			return


const BACK_SCREENS := ["logos", "main menu", "options: the original's page", "options: Picture", "options: Keys",
	"options: Reset progress box", "credits", "best scores", "cheats", "controls guide",
	"campaign (territories)", "map 0", "map 1", "map 2", "upgrades", "upgrades: first-visit box",
	"upgrades: an upgrade's info box", "upgrades: Skip upgrade? box", "level loading", "pause", "game over", "won"]


func _item(n: String) -> Vector2:
	return main.flow.current.menu.item_box(n).get_center()


## Opens a screen from where the game is (the main menu for the menus', a level for the level's) and returns the point
## of its own Back / Close / Continue button, or null for a screen with no way back.
func _open_screen(name: String) -> Variant:
	var f: GameFlow = main.flow
	match name:
		"logos":
			_pc_game()
			return Vector2(240, 160)  # a tap ends them
		"main menu":
			_to_main()
			return null
		"options: the original's page", "options: Picture", "options: Keys":
			_to_main()
			f.start_options_menu(2 if name.ends_with("Keys") else (1 if name.ends_with("Picture") else 0))
			_settle()
			return _item("button_mainmenu")
		"options: Reset progress box":
			_to_main()
			f.start_options_menu(0)
			_settle()
			f.options._reset_pressed()
			run(30)
			return f.options.confirm.button_box("button_dontrate").get_center()
		"credits":
			_to_main()
			f.start_credits_menu()
			_settle()
			return _item("button_mainmenu")
		"best scores":
			_to_main()
			f.transition_to(ExtraScreens.best_scores(f, f._start_main_menu), 1)
			_settle()
			return _item("button_mainmenu")
		"cheats":
			_to_main()
			f.transition_to(ExtraScreens.cheats(f, f._start_main_menu), 1)
			_settle()
			return _item("button_mainmenu")
		"controls guide":
			_to_main()
			f.show_controls_guide()
			_settle()
			return f.current.button_box("button_rate").get_center()
		"campaign (territories)", "map 0", "map 1", "map 2":
			_to_main()
			f._start_campaign_menu()
			_settle()
			if name.begins_with("map"):
				f.campaign._open_territory(int(name.right(1)))
				_settle()
			return f.campaign.control.menu.item_box("button_mainmenu").get_center()
		"upgrades", "upgrades: first-visit box", "upgrades: an upgrade's info box", "upgrades: Skip upgrade? box":
			_to_main()
			main.save.seen = {} if name.contains("first-visit") else {"UpgradeHelpShown": true}
			main.save.best = {} if name == "upgrades" else {"level0": 99999, "level1": 99999, "level2": 99999}
			f.start_upgrade_menu()
			_settle()
			if name.contains("first-visit"):
				return f.current.overlay.button_box("button_rate").get_center()
			if name.contains("info box"):
				tap(_item("button_worker_skill0"))
				run(10)
				return _item("button_cancel")
			if name.contains("Skip"):
				tap(_item("button_mainmenu"))
				run(20)
				return f.current.overlay.button_box("button_dontrate").get_center()
			return _item("button_mainmenu")
		"level loading":
			main._start_level("level11")
			run(2)
			return null
		"pause":
			_level("level11", 300)
			main.menus.open_pause()
			run(60)
			return main.menus.open().menu.item_box("button_continue").get_center()
		"game over":
			_level("level11", 300)
			main.menus.open_game_over()
			run(60)
			return main.menus.open().menu.item_box("button_close").get_center()
		"won":
			_level("level11", 300)
			main.sim.won = true
			main.sim.score = 1234
			run(400)
			if main.vis.won == null:
				return null
			return main.vis.won.menu.item_box("button_continue").get_center()
	return null


## Every screen with a way back: each of the four inputs must leave it exactly as a tap on its own Back / Close /
## Continue button does (and a screen with none must stay as it is).
func _back_audit() -> void:
	_pc_game()
	key(KEY_ENTER)
	for i in 900:
		run(1)
		if main.flow.current != null and main.flow.current.name == "menu_main" and main.flow.next_menu == null and main.flow.fade_state == 0:
			break
	run(60)
	var failed := []
	var only := OS.get_environment("BACK_ONLY")  # development: a comma separated list of screens
	for name in BACK_SCREENS:
		if only != "" and not name in only.split(","):
			continue
		var pt: Variant = _open_screen(name)
		var before := _sig()
		if pt != null:
			tap(pt)
			_settle()
		var want := _sig()
		check("back audit, %s: its own button changes the screen (%s -> %s)" % [name, before, want], pt == null or want != before)
		for how in BACK_INPUTS:
			_open_screen(name)
			_press_back(how)
			_settle()
			var got := _sig()
			var good: bool = got == (want if pt != null else before)
			check("back audit, %s: %s goes back as its button does (%s)" % [name, how, got], good)
			if not good:
				failed.append("%s / %s" % [name, how])
	print("back audit failures: %s" % [failed])
