## The game, live and playable. With no user args it starts as the original does (GameFlow: the logos, the loading
## menu, the main menu, the campaign and its maps); a map's level button starts the level, and the level's end leads
## back to the map: the won screen's Continue (the score saved, SaveData), Play Again, the pause menu (Continue,
## Restart, Close) and the game over menu (Play again, Close). Progress is kept in user://progress.json only.
## In a level the port's Simulator and GameWorld step 60 times a second (the original's fixed GameTime step), the
## Visualizer turns their state into a draw list each frame and the Painter draws it.
## Mouse: the left button is the finger (Began / Moved / Ended at the pointer, in the 480 x 320 screen units the
## original's touches use); the wheel zooms about the pointer, as a pinch would (a desktop addition).
## PC play (Pc.on): the keyboard, the right and middle buttons, Shift+wheel, the touchpad's gestures and edge scrolling
## (PcGame in a level, MenuNav and OptionsScreen in the menus), the settings (window, HD, widescreen) applied, the game
## paused when the window loses focus. Under `-s` scripts Pc is off and none of it runs.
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
var pcg: PcGame = null  # PC play's input in a level
var _drag := {}  # the right / middle button held: {"button", "pos" (screen units), "moved"}
var _ticks := 0  # updates so far (a key's tap counts its release in them)
var fingers := {}  # the touch screen's fingers down: index -> screen point
var _tap_end: Array = []  # a key's tap on a menu button: [physics frame of its release, point]
## Smooth motion (Painter, Smoother): the window paints a blend of the last two draw lists on every frame, on a PC
## monitor faster than the 60 updates a second and on a phone alike. -1: by the settings (the window of the real game
## only: never under a test script, a replay or a screenshot run), 0 / 1: forced off / on (tests/smooth_bench.gd).
var smooth_mode := -1
var keep_keys := false  # tests/smooth_bench.gd: the lists carry keys and the camera even when painting plain frames
var tick_us := 0
var _list_source: Array = []  # what made the last draw list: a new source (a level, another menu) is not blended


func _init() -> void:
	if Pc.on:
		Pc.ensure()
		pcg = PcGame.new(self)
		# the settings decide HD and widescreen unless the environment does (ANTHILL_HD / ANTHILL_WIDE)
		if OS.get_environment("ANTHILL_HD") == "":
			Atlas.set_hd(bool(Pc.get_s("hd")))
		if OS.get_environment("ANTHILL_WIDE") == "":
			Wide.on = bool(Pc.get_s("wide"))
		Pc.listeners.append(_pc_changed)


func _enter_tree() -> void:
	if Pc.on:
		Pc.apply_window(get_window())
		Wide.apply(get_window())
		Pc.apply_audio()
	elif Pc.phone:
		# the phone fills its screen, folded (2376 x 968) or open (2160 x 1856), with widescreen; tried on the PC in a
		# window of the phone's shape (ANTHILL_PHONE_SIZE, default the folded screen at half size)
		Wide.apply(get_window())
		Pc.apply_audio()
		if not OS.has_feature("mobile"):
			var sz := OS.get_environment("ANTHILL_PHONE_SIZE").split("x")
			get_window().size = Vector2i(int(sz[0]), int(sz[1])) if sz.size() == 2 else Vector2i(1188, 484)


## One line in the log: the native library is loaded and computes float32 like the original (5.0 * 3.1 + 0.7, rounded per step).
func _native_check() -> void:
	var p = ClassDB.instantiate("NativeProbe") if ClassDB.class_exists("NativeProbe") else null
	print("native: %s" % ("MISSING" if p == null else "loaded, f32 %.9f" % p.mul_add_f32(5.0, 3.1, 0.7)))


func _ready() -> void:
	if save != null:
		return  # already readied (tests/chain.gd calls _ready before the tree's first frame)
	(Engine.get_main_loop() as SceneTree).auto_accept_quit = false  # closing goes through Sound.end (_notification)
	Sound.out()  # the sound's players, in the tree before the first sound
	var args := OS.get_cmdline_user_args()
	save = SaveData.load_from("user://progress.json")
	_native_check()
	if not (OS.get_cmdline_args().has("-s") or OS.get_cmdline_args().has("--script")):
		Atlas.warm()  # every picture loads in the background now, not at its first appearance in play
	add_child(painter)
	Engine.physics_ticks_per_second = 60
	# a frame that is late catches up with at most 6 updates (as 9 Heroes' STEP * 6): a slow machine plays slower
	# instead of spending ever longer in catch-up updates (the spiral)
	Engine.max_physics_steps_per_frame = 6
	if pcg != null:
		painter.keys = false  # F2 / F3 are bindings here
	if args.is_empty() or args[0] == "boot":
		flow = GameFlow.new(save)
		flow.on_start_level = _start_level
		return
	standalone = true
	level_name = args[0]
	var root := GameRoot.path()
	if args.size() > 1 and args[1] == "replay":
		var ReplayPlay: GDScript = load("res://tests/replay_play.gd")  # a test file, left out of the phone build: loaded only here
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
	run = LevelRun.make(name, not standalone, flow.text if flow != null else {}, [] if standalone else save.upgrades,
		0 if standalone else save.used_stars())
	sim = run.sim
	world = run.world
	level = run.level
	vis = run.vis
	vis.keys_on = painter.smooth or keep_keys
	menus = run.menus
	frame = 0
	if pcg != null:
		world.finger_pans = false
		sim.trail_sim.reach_scale = PcGame.HANDLE_REACH
		vis.pc_toolbar_extra = pcg.draw_toolbar_hints
		vis.pc_interfaces_extra = pcg.draw_popup_hints
		pcg.release_wait = {}
		pcg.press = {}
	vis.best_score = save.best_score(level_name)
	if standalone:
		return
	vis.on_fade_done = _to_map
	menus.on_restart = func() -> void: _fade_then(_restart)
	menus.on_exit = func() -> void: _fade_then(_leave)
	menus.on_lost = func() -> void:
		if sim.spawns.inf != null:
			save.level_won(level_name, sim.score)


func _start_level(name: String) -> void:
	_load_level(name)
	vis.boot_frames = flow.frame
	vis.fade_state = 1  # the System's fade in, begun by the menus' transition
	vis.fade_t = 0.0
	vis.fade_alpha = 1.0


## The won screen's Continue (the score was saved as the screen came: _update): the System's transition to the menus, which open on the level's map.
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
	if not is_inside_tree():
		return p  # tests/chain.gd before the tree's first frame: its points are screen units already
	return Wide.to_screen(p, get_viewport().get_visible_rect().size)


## Widescreen: a touch that begins on a pinned HUD button goes to the button where the original has it (Wide).
func _hud(kind: String, pts: Array) -> Array:
	if not Wide.on or not is_inside_tree():
		return pts
	return Wide.remap_touch(kind, pts, world, vis.won != null or vis.world_menu != null, get_viewport().get_visible_rect().size)


func _unhandled_input(e: InputEvent) -> void:
	if pcg != null and _pc_input(e):
		return
	if _touch_input(e):
		return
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


## Real fingers (the phone's touch screen): each finger by its index, as AnthillMainLoop::input_event keeps them; per
## update the fingers that came down (Began), every finger down when one moved (Moved: two of them make the
## InputHandler's pinch zoom and two-finger pan), the fingers lifted (Ended). The touch screen's copy of the first
## finger as a mouse is dropped.
func _touch_input(e: InputEvent) -> bool:
	if e is InputEventScreenTouch:
		var st := e as InputEventScreenTouch
		var p := _screen(st.position)
		if st.pressed:
			fingers[st.index] = p
			pending.append(["Began", [p]])
		elif fingers.has(st.index):
			fingers.erase(st.index)
			pending.append(["Ended", [p]])
		down = not fingers.is_empty()
		return true
	if e is InputEventScreenDrag:
		var sd := e as InputEventScreenDrag
		if fingers.has(sd.index):
			fingers[sd.index] = _screen(sd.position)
			pending.append(["Moved", fingers.values()])
		return true
	return e is InputEventMouse and e.device == InputEvent.DEVICE_ID_EMULATION


## The wheel: a pinch of one step about the pointer (GameWorld's pinch path: zoom from the base, then the
## translation corrected so the point under the pointer stays).
func _zoom_at(p: Vector2, ratio: float) -> void:
	if sim == null or vis.world_menu != null or vis.won != null:
		return  # the menus (and a World menu) have no camera to zoom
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
	var t0 := Time.get_ticks_usec()
	_update()
	tick_us = Time.get_ticks_usec() - t0
	_perf.u.append(tick_us)


## One update (simulation, input, draw list), 60 times a second. tick_us: what the last one took (tools/pc/perf_probe.gd).
func _update() -> void:
	_ticks += 1
	if sim == null:
		_menus_process()
		return
	_key_tap_release()
	if pcg != null:
		pcg.pre_step()
	# one touch event of each kind per update at most, in order, as the recordings feed them
	var moved: Variant = null
	for t in pending:
		if t[0] == "Moved":
			moved = t
		else:
			if moved != null:
				world.touch("Moved", _hud("Moved", moved[1]))
				moved = null
			# a key's tap is already where the button is: no widescreen move
			world.touch(t[0], t[1] if t.size() > 2 else _hud(t[0], t[1]))
	if moved != null:
		world.touch("Moved", _hud("Moved", moved[1]))
	pending.clear()
	# widescreen: the trail drawing's edge scroll starts as far from the window's edge as on the phone's screen
	sim.trail_sim.edge_margin = Wide.margin(get_viewport().get_visible_rect().size) if Wide.on and is_inside_tree() else Vector2.ZERO
	# and the pointers at the screen's edge (a boss off the screen) stand at the window's edge
	vis.edge_margin = sim.trail_sim.edge_margin
	var list := run.step(replay.get(frame, []))
	if sim == null:
		# the level's fade out ended in this frame: the System switches to the menus and they run and draw in the
		# same frame (oracle, level 0 won: the menus' black from level frame 10682, the frame the fade ended)
		_menus_process()
		frame += 1
		return
	if menus != null and sim.won and vis.won != null and not vis.won.on_restart.is_valid():
		vis.won.on_restart = func() -> void: _fade_then(_restart)
		save.level_won(level_name, sim.score)  # now, not at Continue: Play Again or closing the app keeps the win
	_push(list, [run])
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
		Sound.end(get_tree())


## The menus (GameFlow) while no level runs: the mouse's touches go to its input, its step gives the draw list.
func _menus_process() -> void:
	_key_tap_release()
	for t in pending:
		# widescreen: a finger on a menu button pinned to the window's corner goes to the button where the original
		# has it (a key's tap is there already)
		flow.touch(t[0], t[1] if t.size() > 2 or not Wide.on or not is_inside_tree() \
			else Wide.remap_menu_touch(t[0], t[1], get_viewport().get_visible_rect().size))
	pending.clear()
	var list := flow.step()
	if sim == null:
		var cur: MenuScreen = flow.current
		_push(list, [flow, flow.state, cur, cur.overlay if cur != null else null, flow.next_menu])


## A draw list for the painter. `source` names what made it (the level's run, the menus' screen): a list from another
## source than the last one is painted as it is, not blended with it.
func _push(list: Dictionary, source: Array) -> void:
	var snap := source.size() != _list_source.size()
	if not snap:
		for i in source.size():
			if not is_same(source[i], _list_source[i]):
				snap = true
				break
	_list_source = source
	painter.push(list, snap)


## Whether the window paints blended frames now (see smooth_mode).
func _smooth_wanted() -> bool:
	if smooth_mode >= 0:
		return smooth_mode == 1
	if not shots.is_empty() or not replay.is_empty() or DisplayServer.get_name() == "headless":
		return false
	if get_tree().current_scene != self:
		return false  # a script that holds the game itself (tools/*/shots.gd, tests/chain.gd) wants plain frames
	if Pc.on:
		return bool(Pc.get_s("smooth"))
	return Pc.phone


## Every rendered frame: the painter blends the last two draw lists by how far the next update is.
func _process(_dt: float) -> void:
	_perf_frame(_dt)
	var on := _smooth_wanted()
	if on != painter.smooth:
		painter.smooth = on
		if vis != null:
			vis.keys_on = on or keep_keys


# ---- PC play -------------------------------------------------------------------------------------------------

## A setting changed (the options menu, F2 / F3 / F11): the window, the art, the stretch follow it.
func _pc_changed(k: String) -> void:
	match k:
		"hd":
			Atlas.set_hd(bool(Pc.get_s("hd")))
			painter.refilter()
		"wide":
			if is_inside_tree():
				Wide.set_on(bool(Pc.get_s("wide")), get_window())
		"window_mode", "window_size", "fs_size", "vsync", "fps_cap", "monitor":
			if is_inside_tree():
				Pc.apply_window(get_window())
		"music", "sound":
			Pc.apply_audio()
	painter.queue_redraw()


## The window lost focus: a level pauses (World::DoPause, as the pause button does).
func _exit_tree() -> void:
	Atlas.stop()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_CLOSE_REQUEST:
			Sound.end(get_tree())  # the window closed: the sound stopped and let go first, then quit
			return
		NOTIFICATION_APPLICATION_PAUSED:
			Sound.set_paused(true)  # the phone's app sent away (Menus::OnSleep / OnWake: SetMusicPaused)
			if Pc.phone:
				_phone_pause()
		NOTIFICATION_APPLICATION_RESUMED:
			Sound.set_paused(false)
		NOTIFICATION_WM_GO_BACK_REQUEST:
			if Pc.phone:
				_phone_back()
	if pcg == null:
		return
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			if sim != null:
				pcg.actions.append("pause")
		NOTIFICATION_WM_MOUSE_EXIT:
			pcg.mouse_in = false
		NOTIFICATION_WM_MOUSE_ENTER:
			pcg.mouse_in = true


## The phone's app sent away in a level: the pause menu, as its pause button opens it.
func _phone_pause() -> void:
	if sim != null and menus != null and vis.world_menu == null and vis.won == null and vis.fade_state == 0:
		menus.open_pause()


## The phone's Back (gesture or key): in a level the pause menu (Continue when it is open), in the menus their Back
## button, as the PC's Back key; on the main menu the app closes.
func _phone_back() -> void:
	var menus_now := _key_menus()
	if sim != null and menus_now.is_empty():
		_phone_pause()
		return
	var p: Variant = MenuNav.back_point(menus_now)
	if p != null:
		_key_tap(p)
	elif sim == null and flow != null and flow.state == 1 and flow.current != null and flow.current.menu.def_name == "menu_main":
		Sound.end(get_tree())


## The menus a key works on now: a World menu or the won screen in a level, else the menus' current screen (the
## options menu's Reset box first). Empty while a menu moves or the screen fades.
func _key_menus() -> Array:
	if sim != null:
		return [vis.world_menu, vis.won].filter(func(m): return m != null)
	if flow == null or flow.state != 1 or flow.current == null or flow.next_menu != null or flow.fade_state != 0:
		return []
	if flow.current.overlay != null:
		return [flow.current.overlay]  # a message box over the menu takes the keys alone
	if flow.current.key_menus.is_valid():
		return flow.current.key_menus.call()
	return [flow.current]


## A key's tap on a menu button: a finger down on its centre now, up two updates later (a tap, as the mouse's).
func _key_tap(p: Variant) -> void:
	if p == null or not _tap_end.is_empty():
		return
	pending.append(["Began", [p], true])
	_tap_end = [_ticks + 2, p]


func _key_tap_release() -> void:
	if not _tap_end.is_empty() and _ticks >= int(_tap_end[0]):
		pending.append(["Ended", [_tap_end[1]], true])
		_tap_end = []


## PC play's input; true when it took the event.
func _pc_input(e: InputEvent) -> bool:
	if e is InputEventKey:
		return _pc_key(e as InputEventKey)
	if e is InputEventMouseMotion:
		var mm := e as InputEventMouseMotion
		var p := _screen(mm.position)
		pcg.mouse_screen = p
		pcg.mouse_in = true
		Pc.pointer = p
		if down:
			pcg.left_move(p)
			if pcg.holding_press():
				return true  # the press waits for the hill's handle: its moves with it (PcGame)
		if not _drag.is_empty():
			var d: Vector2 = p - _drag.pos
			_drag.moved = float(_drag.moved) + d.length()
			_drag.pos = p
			if sim != null:
				pcg.pan -= d  # the view follows the pointer, as under a finger
			return true
		return false
	if e is InputEventMagnifyGesture:
		var g := e as InputEventMagnifyGesture
		if sim != null:
			pcg.zooms.append([g.factor, _screen(g.position)])
		return true
	if e is InputEventPanGesture:
		var pg := e as InputEventPanGesture
		if sim != null:
			pcg.pan += pg.delta * 8.0
		elif flow != null and flow.options != null and flow.current == flow.options.screen:
			flow.options.wheel(signi(int(signf(pg.delta.y))))
		return true
	if not e is InputEventMouseButton:
		return false
	var mb := e as InputEventMouseButton
	var p := _screen(mb.position)
	if mb.button_index != MOUSE_BUTTON_LEFT and _mouse_binding(mb, p):
		return true
	match mb.button_index:
		MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if not pcg.release_wait.is_empty():
					pending.append(["Ended", [pcg.release_wait.pos]])
					pcg.release_wait = {}
				if pcg.left_down(p):
					down = true
					return true  # held back for the hill's handle (PcGame.left_down)
				return false  # the finger, as always
			if pcg.left_up(p):
				down = false
				return true  # its release waits for the hold to select the trail under it
			return false
		MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE:
			if mb.pressed:
				_drag = {"button": mb.button_index, "pos": p, "moved": 0.0}
			elif not _drag.is_empty() and _drag.button == mb.button_index:
				var click: bool = float(_drag.moved) <= 5.0
				_drag = {}
				if click and mb.button_index == MOUSE_BUTTON_RIGHT:
					_right_click(p)
			return true
		MOUSE_BUTTON_XBUTTON1:
			if mb.pressed:
				_back_action()
			return true
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT:
			if not mb.pressed:
				return true
			var up := mb.button_index == MOUSE_BUTTON_WHEEL_UP
			var horiz := mb.button_index in [MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT] or mb.shift_pressed
			var f := mb.factor if mb.factor > 0.0 else 1.0
			if sim != null:
				if horiz:
					var dx := -1.0 if mb.button_index in [MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_UP] else 1.0
					pcg.pan += Vector2(dx * PcGame.WHEEL_PAN * f, 0.0)
				elif mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
					var r := pow(PcGame.WHEEL_ZOOM, f)
					pcg.zooms.append([r if up else 1.0 / r, p])
				return true
			# the menus: the Keys page scrolls; the best scores turn pages
			var dir := -1 if up or mb.button_index == MOUSE_BUTTON_WHEEL_LEFT else 1
			if flow != null and flow.options != null and flow.current == flow.options.screen:
				flow.options.wheel(dir)
			else:
				_key_tap(MenuNav.page_point(_key_menus(), dir))
			return true
	return false


## The mouse's side Back button (XBUTTON1): what the Back key does, wherever (a level: pause or cancel; a menu: its own
## back first, then its Back button).
func _back_action() -> void:
	if sim == null and flow != null and flow.state == 0:
		flow._logos_end()
		return
	var menus_now := _key_menus()
	if sim != null and menus_now.is_empty():
		pcg.back()
		return
	for m in menus_now:
		if m is MenuScreen and (m as MenuScreen).on_key.is_valid() and (m as MenuScreen).on_key.call("back"):
			return
	_key_tap(MenuNav.back_point(menus_now))


var _bound_down := {}  # mouse button index -> true while the press a binding took has not been let go


## A mouse button other than the left one, before its hard-coded use (right-drag, the wheel's zoom, the side Back):
## while the Keys page waits for a key the button is the new binding; otherwise a button some binding holds runs that
## binding's actions, in a level and in the menus, as a key does. True when it took the event.
func _mouse_binding(mb: InputEventMouseButton, p: Vector2) -> bool:
	var i := int(mb.button_index)
	if _options_capturing():
		if mb.pressed:
			flow.options.mouse_event(mb)
		return true  # a button that cannot be bound is let go as well
	if not mb.pressed:
		return _bound_down.erase(i)
	if not Pc.mouse_used(i):
		return false
	# on a key slot of the Keys page a right click clears the slot, whatever is bound to the button
	if i == MOUSE_BUTTON_RIGHT and flow != null and flow.options != null and flow.current == flow.options.screen \
			and not flow.options.slot_at(p).is_empty():
		return false
	if sim == null and flow != null and flow.state == 0:
		if Pc.actions_of(mb, "menu").is_empty():
			return false
		flow._logos_end()  # any key or bound button ends the logos
		_bound_down[i] = true
		return true
	if _bound(mb, p):
		_bound_down[i] = true
		return true
	return false


func _options_capturing() -> bool:
	return flow != null and flow.options != null and flow.current == flow.options.screen and not flow.options.capture.is_empty()


## A right click: in a level the pop-up's cancel or a selected trail's deselection; in the menus (the pause menu
## too) Back, as the Back key (on the Keys page over a key: that key cleared).
func _right_click(p: Vector2) -> void:
	if sim == null and flow != null and flow.state == 0:
		flow._logos_end()  # the logos: any click ends them
		return
	var menus_now := _key_menus()
	if sim != null and menus_now.is_empty():
		pcg.actions.append("cancel")
		return
	if flow != null and flow.options != null and flow.current == flow.options.screen and flow.options.right_click(p):
		return
	for m in menus_now:
		if m is MenuScreen and (m as MenuScreen).on_key.is_valid() and (m as MenuScreen).on_key.call("back"):
			return
	_key_tap(MenuNav.back_point(menus_now))


func _pc_key(k: InputEventKey) -> bool:
	if not k.pressed:
		return false
	# the Keys page waiting for a key takes the next one, whatever it is
	if not k.echo and _options_capturing():
		return flow.options.key_event(k)
	# the logos: any key ends them (Logos::Input, as a finger does)
	if not k.echo and sim == null and flow != null and flow.state == 0:
		flow._logos_end()
		return true
	return _bound(k, Vector2.ZERO)


## The actions a key or a bound mouse button stands for, run as the key would: in a level (no menu open) the game's,
## elsewhere the menus'. A wheel notch moves the view or zooms once (a held key does it every frame); p is a mouse
## button's point in screen units. True when it took the event.
func _bound(k: InputEvent, p: Vector2) -> bool:
	var echo: bool = k is InputEventKey and (k as InputEventKey).echo
	var notch := k is InputEventMouseButton and (k as InputEventMouseButton).button_index in Pc.WHEELS
	var both := Pc.actions_of(k, "both")
	if not echo:
		for a in both:
			match a:
				"hd":
					Pc.set_s("hd", not Atlas.hd)
					return true
				"wide":
					Pc.set_s("wide", not Wide.on)
					return true
				"fullscreen":
					Pc.set_s("window_mode", 1 if int(Pc.get_s("window_mode")) == 0 else 0)
					return true
	var menus_now := _key_menus()
	if sim != null and menus_now.is_empty():
		if echo:
			return true
		# a level's own action on the key takes it alone (Space: draw trail here, Next / OK in the menus)
		var game := Pc.actions_of(k, "game")
		var acts := game if not game.is_empty() else both
		for a in acts:
			if notch and sim != null:
				_notch(a, k as InputEventMouseButton, p)
			match a:
				"unit1", "unit2", "unit3", "unit4", "delete_trail":
					pcg.actions.append(a)
				"pause":
					pcg.actions.append("pause")
				"back":
					pcg.back()
				"confirm":
					pcg.actions.append("next")
		return not acts.is_empty()
	# a menu: its own keys first (the options menu), then the highlight
	var acts := Pc.actions_of(k, "menu") + both
	if sim != null and not echo and "pause" in Pc.actions_of(k, "game") and vis.world_menu != null \
			and main_pause():
		acts = ["back"]  # P again: Continue
	for a in acts:
		if echo and not a.begins_with("menu_"):
			continue
		for m in menus_now:
			if m is MenuScreen and (m as MenuScreen).on_key.is_valid() and (m as MenuScreen).on_key.call(a):
				return true
		match a:
			"menu_up":
				MenuNav.move(menus_now, Vector2.UP)
			"menu_down":
				MenuNav.move(menus_now, Vector2.DOWN)
			"menu_left":
				MenuNav.move(menus_now, Vector2.LEFT)
			"menu_right":
				MenuNav.move(menus_now, Vector2.RIGHT)
			"confirm":
				_key_tap(MenuNav.activate_point(menus_now))
			"back":
				_key_tap(MenuNav.back_point(menus_now))
			"page_up":
				_key_tap(MenuNav.page_point(menus_now, -1))
			"page_down":
				_key_tap(MenuNav.page_point(menus_now, 1))
			_:
				continue
		return true
	return false


## A wheel notch bound to a camera or zoom action: one step, as Shift+wheel and the wheel do.
func _notch(a: String, mb: InputEventMouseButton, p: Vector2) -> void:
	var f := mb.factor if mb.factor > 0.0 else 1.0
	match a:
		"cam_up":
			pcg.pan += Vector2(0.0, -PcGame.WHEEL_PAN * f)
		"cam_down":
			pcg.pan += Vector2(0.0, PcGame.WHEEL_PAN * f)
		"cam_left":
			pcg.pan += Vector2(-PcGame.WHEEL_PAN * f, 0.0)
		"cam_right":
			pcg.pan += Vector2(PcGame.WHEEL_PAN * f, 0.0)
		"zoom_in":
			pcg.zooms.append([pow(PcGame.WHEEL_ZOOM, f), p])
		"zoom_out":
			pcg.zooms.append([1.0 / pow(PcGame.WHEEL_ZOOM, f), p])


func main_pause() -> bool:
	return menus != null and menus.is_pause()


# ---- frame-time log ------------------------------------------------------------------------------------------
## Every 5 s one line in the log (logcat on the phone, the log file on the PC): frames per second, the worst frames,
## and what an update and a paint took. Measures the real build on the real device.
var _perf := {"t": 0.0, "f": [], "u": [], "p": []}


func _perf_frame(dt: float) -> void:
	_perf.f.append(dt * 1000.0)
	_perf.p.append(painter.draw_us)
	_perf.t += dt
	if _perf.t < 5.0:
		return
	var f: Array = _perf.f.duplicate()
	f.sort()
	var u: Array = _perf.u.duplicate()
	u.sort()
	var pp: Array = _perf.p.duplicate()
	pp.sort()
	var q := func(a: Array, x: float) -> float: return 0.0 if a.is_empty() else float(a[mini(a.size() - 1, int(a.size() * x))])
	print("PERF fps %.0f  frame ms p50 %.1f p99 %.1f max %.1f  update ms p50 %.2f max %.2f (%d)  paint ms p50 %.2f max %.2f  smooth %s" % [
		f.size() / _perf.t, q.call(f, 0.5), q.call(f, 0.99), f.back(), q.call(u, 0.5) / 1000.0, (u.back() if not u.is_empty() else 0) / 1000.0,
		u.size(), q.call(pp, 0.5) / 1000.0, pp.back() / 1000.0, painter.smooth])
	_perf = {"t": 0.0, "f": [], "u": [], "p": []}
