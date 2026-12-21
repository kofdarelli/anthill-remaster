extends SceneTree
## Level 0's tutorial played the way a player plays it, in the real window: main.gd's _physics_process runs on its own
## at 60 updates a second while the frames are drawn uncapped (VSync off, no fps cap), and the mouse's events go to
## the window in window pixels (Input.parse_input_event). Left drags draw the trails from the white handle the game
## shows, keys pick from the pop-up and buy ants, the wheel zooms, a right drag pans. It goes through every step,
## the soldier trail, the "Victory!" step that asks for worker trails to the corpses, and then draws trails again
## later in the level. Prints the tutorial step, the trail state and the flags at each moment.
##   ANTHILL_HD=1 ANTHILL_WIDE=1 godot --audio-driver Dummy --screen 1 --path game -s ../tools/pc/tutorial_play.gd -- boot MODE W H [SPEED]
## MODE: windowed (W x H), full (borderless over the screen) or exclusive (exclusive fullscreen). SPEED (default 1):
## Engine.time_scale, the updates still run on their own from the engine's physics ticks, SPEED times as many a second.
## Prints "tutorial_play: N failed"; exit code 1 when one failed.

var main: Node
var fails := 0
var win := Vector2i.ZERO
var mode := ""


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


func _button(p: Vector2, pressed: bool, b := MOUSE_BUTTON_LEFT) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = b
	e.pressed = pressed
	e.button_mask = (1 << (b - 1)) if pressed else 0
	e.position = px(p)
	e.global_position = e.position
	Input.parse_input_event(e)


func _motion(p: Vector2, b := MOUSE_BUTTON_LEFT) -> void:
	var e := InputEventMouseMotion.new()
	e.position = px(p)
	e.global_position = e.position
	e.button_mask = 1 << (b - 1)
	Input.parse_input_event(e)


## Real frames: the window draws as fast as it can, the game's updates run at 60 a second on their own.
func frames(n: int) -> void:
	for i in n:
		await process_frame


## Updates of the game (physics ticks), however many drawn frames they take.
func updates(n: int) -> void:
	var t0: int = main._ticks
	while main._ticks < t0 + n:
		await process_frame
		# the window lost the focus (another window came up): the level paused; the player's Continue
		if main.menus != null and main.menus.is_pause():
			print("  (the window lost the focus: the pause menu closed)")
			main.menus._close()


## A left drag from a to b over n updates, with several mouse moves per update (a real mouse reports at 125-1000 Hz).
func drag(a: Vector2, b: Vector2, n := 30, hold := 2, b_button := MOUSE_BUTTON_LEFT) -> void:
	_button(a, true, b_button)
	await updates(hold)
	for i in n:
		for k in 4:
			_motion(a.lerp(b, (float(i) + float(k + 1) / 4.0) / float(n)), b_button)
			await frames(1)
		await updates(1)
	await updates(2)
	_button(b, false, b_button)
	await updates(2)


func click(p: Vector2) -> void:
	_button(p, true)
	await updates(2)
	_button(p, false)
	await updates(3)


func wheel(p: Vector2, up: bool, n: int) -> void:
	for i in n:
		var b := MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
		_button(p, true, b)
		_button(p, false, b)
		await updates(2)


func action(a: String) -> void:
	main.pcg.actions.append(a)
	await updates(3)


func sim() -> Simulator:
	return main.sim


func tut() -> Tutorial:
	return main.sim.tutorial


func ts() -> TrailSim:
	return main.sim.trail_sim


func cam() -> GameCamera:
	return main.world.camera


func state(what: String) -> String:
	var t := tut()
	var fl: Array = []
	for w in t.flags:
		fl.append(w.name)
	var s := "%s | update %d step '%s' running %s menu %s | build_trail %d bt_state %d selected %d creep trails %d | flags %s" % [
		what, sim().update_count, t.step, t.running, t.menu_shown, ts().build_trail, ts().bt_state, ts().selected_trail,
		ts().creep_trails.size(), fl]
	var ih: InputHandler = main.world.input_handler
	s += " | ih touching %s down %s zoom %s | main.down %s pending %d | won %s waves_done %s menu_input %s" % [ih.touching, ih.gi.down,
		ih.potential_zoom, main.down, main.pending.size(), sim().won, sim().all_waves_done(), main.world.menu_input.is_valid()]
	s += " | tut_captured %s release_wait %s press %s hold_pending %s retracting %s interfaces %s menu_idle %s gi %s" % [main.world.tut_captured,
		main.pcg.release_wait, main.pcg.press, ts().hold_pending, ts().build_retracting, sim().interfaces.map(func(i): return i.kind),
		tut().menu_idle(), ih.gi]
	return s


func say(what: String) -> void:
	print(state(what))


## Until the step is one of `names` (or `limit` updates pass).
func wait_step(names: Array, limit := 6000) -> bool:
	var t0: int = sim().update_count
	while not tut().step in names:
		if sim().update_count - t0 > limit:
			say("  waited too long for %s" % [names])
			return false
		await updates(1)
	await updates(1)
	return true


## Until the hill's handle waits for a finger and the input reaches it.
func wait_handle(limit := 600) -> bool:
	var t0: int = sim().update_count
	while not (ts().build_trail != 0 and ts().bt_state == 1 and not ts().build_retracting and not tut().has_flag("FreezeAllInput")
			and not tut().has_flag("FreezeSimulatorInput") and not tut().has_flag("DisableNewTrail")):
		if sim().update_count - t0 > limit:
			say("  no handle after %d updates" % limit)
			return false
		await updates(1)
	return true


func handle() -> Vector2:
	return cam().to_screen(ts().end_point())


## The next button's tap: the key bound to it (the tutorial's next), when the step shows the button.
func next() -> void:
	var t0: int = sim().update_count
	while not (tut().menu_idle() and tut().next_enabled() and tut().shown >= tut().total):
		if sim().update_count - t0 > 900:
			say("  next button never ready")
			return
		await updates(1)
	await action("next")


## A trail drawn from the handle towards the world point `to` (on screen, kept 60 units in from the edges). Returns
## the trail's points added.
func draw_trail(name: String, to: Vector2) -> int:
	if not await wait_handle():
		check("%s: the handle is there" % name, false)
		return 0
	var h := handle()
	var t := cam().to_screen(to)
	t = Vector2(clampf(t.x, 60.0, 420.0), clampf(t.y, 70.0, 250.0))
	if h.distance_to(t) < 80.0:
		t = h + (Vector2(240, 160) - h).normalized() * 100.0
	var n0 := 0
	say("  %s: handle at screen %s (window %s), drag to %s" % [name, h, px(h), t])
	_button(h, true)
	await updates(2)
	var drawing := ts().bt_state == 0
	for i in 30:
		for k in 4:
			_motion(h.lerp(t, (float(i) + float(k + 1) / 4.0) / 30.0))
			await frames(1)
		await updates(1)
	n0 = ts().bt_points.size()
	await updates(2)
	_button(t, false)
	await updates(4)
	say("  %s: drawing %s, trail points %d" % [name, drawing, n0])
	check("%s: the press on the handle starts the drawing" % name, drawing)
	check("%s: the trail is drawn" % name, n0 > 3)
	return n0


## The view moved (right drags) and zoomed (the wheel) so that the handle stands elsewhere on the screen, then a trail
## drawn from it there and cancelled (Esc): the handle must take the press wherever the player finds it.
func tour(name: String) -> void:
	var spots := [Vector2(110, 110), Vector2(370, 110), Vector2(110, 220), Vector2(370, 220)]
	var zooms := [0, 4]
	if sim().won:
		return
	for zi in zooms.size():
		if zooms[zi] != 0:
			await wheel(handle(), zooms[zi] > 0, absi(zooms[zi]))
			await updates(20)
		for s in spots:
			if not await wait_handle():
				check("%s: the handle is there" % name, false)
				return
			var h := handle()
			await drag(h, s, 20, 2, MOUSE_BUTTON_RIGHT)
			await updates(30)
			h = handle()
			if main.pcg._on_hud(h):
				print("  %s: handle at %s is under a HUD button (the button takes the press, as in the original): skipped" % [name, h.round()])
				continue
			var to := h + (Vector2(240, 160) - h).normalized() * 70.0 if h.distance_to(Vector2(240, 160)) > 20.0 else h + Vector2(70, 0)
			var n0 := ts().bt_points.size()
			_button(h, true)
			await updates(2)
			var drawing := ts().bt_state == 0
			for i in 20:
				for k in 3:
					_motion(h.lerp(to, (float(i) + float(k + 1) / 3.0) / 20.0))
					await frames(1)
				await updates(1)
			var n1 := ts().bt_points.size()
			_button(to, false)
			await updates(4)
			var what := "%s: handle at screen %s (zoom %.2f, window pixel %s)" % [name, h.round(), cam().zoom, px(h).round()]
			if not drawing or n1 <= n0:
				say("  " + what + " not drawn")
			check(what + ": drawn", drawing and n1 > n0)
			await action("cancel")
			await updates(40)


func key(code: Key, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)


## Hold Space (the draw-trail key) and drag from `a`, far from the handle, to `b`: the trail starts at the handle and
## follows the pointer. Without Space the same far press must draw nothing and leave the view where it is.
func space_drag(name: String, a: Vector2, b: Vector2) -> void:
	await wait_handle()
	var h := handle()
	check("%s: the press is far from the handle (%d units)" % [name, a.distance_to(h)], a.distance_to(h) > 48.0 * PcGame.HANDLE_REACH + 20.0)
	# without the key: a drag away from the handle (a held finger that comes within the handle's reach starts drawing
	# there, in the original too)
	var t0: Vector2 = cam().trans
	var n0 := ts().bt_points.size()
	var away := a + (a - h).normalized() * 60.0
	away = Vector2(clampf(away.x, 20.0, 460.0), clampf(away.y, 95.0, 240.0))
	_button(a, true)
	await updates(2)
	for i in 20:
		_motion(a.lerp(away, float(i + 1) / 20.0))
		await updates(1)
	var n1 := ts().bt_points.size()
	var moved: Vector2 = cam().trans - t0
	_button(away, false)
	await updates(10)
	check("%s: a far press without %s draws nothing (points %d -> %d, drawing %s)" % [name, Pc.key_of("draw_trail"), n0, n1, ts().bt_state == 0], n1 == n0)
	check("%s: and does not move the view (%s)" % [name, moved], moved.length() < 0.01)
	await wait_handle()
	# with the key held
	key(KEY_SPACE, true)
	await updates(2)
	n0 = ts().bt_points.size()
	_button(a, true)
	await updates(3)
	var drawing := ts().bt_state == 0
	for i in 30:
		for k in 3:
			_motion(a.lerp(b, (float(i) + float(k + 1) / 3.0) / 30.0))
			await frames(1)
		await updates(1)
	n1 = ts().bt_points.size()
	var end := cam().to_screen(ts().end_point())
	await updates(2)
	_button(b, false)
	await updates(3)
	key(KEY_SPACE, false)
	await updates(3)
	say("  %s: %s + drag from %s to %s: drawing %s, points %d -> %d, trail end at %s" % [name, Pc.key_of("draw_trail"), a, b, drawing, n0, n1, end])
	check("%s: %s + a far press starts the trail at the handle" % [name, Pc.key_of("draw_trail")], drawing)
	check("%s: the trail follows the pointer (end %s, pointer %s)" % [name, end.round(), b.round()], n1 > n0 + 3 and end.distance_to(b) < 40.0)
	if not drawing:
		await draw_trail(name + " (from the handle instead)", cam().to_world(b))  # the tutorial goes on


## A trail selected (a click on it: PC's click-to-select; or a finger held still 0.2 s on it, as at a slow start of a
## drag), then the player clicks and drags from the hill's handle, as the step asks: the original's tap on the handle
## deselects the trail; on the PC the click on the handle became a hold that selected the trail again, every time, and
## no drag from the handle drew (the stuck "clean up"). Now the click deselects and the drag draws.
func selected_then_handle(name: String) -> void:
	await wait_handle()
	var tr: Dictionary = ts().creep_trails[ts().creep_trails.size() - 1]
	var tab: Array = tr.main.table
	var mid: Array = tab[tab.size() * 2 / 3]
	var on := cam().to_screen(Vector2(mid[2], mid[3]))
	await click(on)
	await updates(30)
	say("  %s: a trail clicked" % name)
	check("%s: the click selects the trail" % name, ts().selected_trail != 0)
	var h := cam().to_screen(Vector2(sim().hive.pos))
	await click(h)
	await updates(30)
	say("  %s: a click on the handle" % name)
	check("%s: a click on the handle deselects the trail, as the original's tap does" % name, ts().selected_trail == 0)
	await click(on)  # selected again, then a drag from the handle
	await updates(30)
	h = cam().to_screen(Vector2(sim().hive.pos))
	var n0 := ts().bt_points.size()
	_button(h, true)
	var drew := false
	await updates(2)
	for i in 25:
		_motion(h.lerp(h + Vector2(-90, 40), float(i + 1) / 25.0))
		await updates(1)
		drew = drew or ts().bt_state == 0
	var n1 := ts().bt_points.size()
	_button(h + Vector2(-90, 40), false)
	await updates(5)
	say("  %s: drag from the handle with a trail selected: drawing %s points %d -> %d" % [name, drew, n0, n1])
	check("%s: with a trail selected, a drag from the handle draws" % name, drew)
	await action("cancel")
	await updates(60)


## A point in the field, well away from the handle, towards `b` (a Space drag starts there and ends at b).
func far_start(b: Vector2) -> Vector2:
	var h := handle()
	for c in [h + (b - h) * 0.55 + (b - h).orthogonal().normalized() * 70.0, h + Vector2(-130, 60), h + Vector2(130, 60),
			h + Vector2(-130, -40), h + Vector2(130, -40)]:
		var p := Vector2(clampf(c.x, 40.0, 440.0), clampf(c.y, 95.0, 235.0))
		if p.distance_to(h) > 48.0 * PcGame.HANDLE_REACH + 30.0 and p.distance_to(b) > 40.0:
			return p
	return Vector2(60, 200)


## The player who presses and holds the handle while the hill has no trail waiting there (just after a trail
## cancelled on its pop-up, while it retracts): a hold there selects a trail that starts at the hill. The press must still draw.
func hold_on_handle(name: String) -> void:
	await wait_handle()
	var h := handle()
	# a long trail, then its pop-up's cancel (Esc): it retracts for about 0.3 s, longer than a finger needs to hold
	await drag(h, h + Vector2(-150, 60), 25)
	var t0: int = sim().update_count
	while main.pcg._trail_menu().is_empty() and sim().update_count - t0 < 60:
		await updates(1)
	await updates(10)
	await action("cancel")
	say("  %s: a long trail cancelled (retracting %s)" % [name, ts().build_retracting])
	_button(h, true)
	await updates(40)
	say("  %s: held 40 updates on the handle" % name)
	var to := h + Vector2(-90, 40)
	var n0 := ts().bt_points.size()
	var drew := false
	for i in 25:
		_motion(h.lerp(to, float(i + 1) / 25.0))
		await updates(1)
		drew = drew or ts().bt_state == 0
	var n1 := ts().bt_points.size()
	_button(to, false)
	await updates(5)
	say("  %s: then dragged: drawing %s, points %d -> %d" % [name, drew, n0, n1])
	check("%s: no trail is selected by the hold on the handle" % name, ts().selected_trail == 0)
	check("%s: the held press on the handle draws once the hill's trail is there" % name, drew and n1 > 2)
	if ts().selected_trail != 0:
		# what the player then does: drag from the handle again, click it, drag again
		for t in ["drag again", "click", "drag after the click"]:
			h = handle()
			if t == "click":
				await click(h)
				await updates(20)
				say("  %s: after a click on the handle" % name)
				continue
			n0 = ts().bt_points.size()
			await drag(h, h + Vector2(-90, 40), 25)
			say("  %s: %s: points %d -> %d" % [name, t, n0, ts().bt_points.size()])
	await action("cancel")
	await updates(60)


func pick(kind: String) -> void:
	var t0: int = sim().update_count
	while main.pcg._trail_menu().is_empty():
		if sim().update_count - t0 > 120:
			say("  no trail menu")
			check("the trail pop-up opens", false)
			return
		await updates(1)
	await updates(30)
	await action("unit%d" % (PcGame.UNITS.find(kind) + 1))
	await updates(3)


## Buy keys pressed until the step moves on (five of the kind bought; the food comes in meanwhile).
func buy(kind: String, step_name: String) -> void:
	var t0: int = sim().update_count
	while tut().step == step_name and sim().update_count - t0 < 3600:
		await action("unit%d" % (PcGame.UNITS.find(kind) + 1))
		await updates(25)


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()  # boot MODE W H
	mode = a[1]
	win = Vector2i(int(a[2]), int(a[3]))
	if a.size() > 4:
		Engine.time_scale = float(a[4])
	Pc.on = true
	Pc.persist = false
	Pc.s = Pc.DEFAULTS.duplicate(true)
	Pc.s.hd = Atlas.hd
	Pc.s.wide = Wide.on
	Pc.s.vsync = false
	Pc.s.fps_cap = 0
	Pc.s.edge_scroll = false
	Pc.s.guide_seen = true
	Pc.s.window_mode = {"windowed": 0, "full": 1, "exclusive": 2}[mode]
	Pc.s.window_size = [win.x, win.y]
	Pc.keys = Pc.default_keys()
	Pc._loaded = true
	main = load("res://main.gd").new()
	root.add_child(main)
	if main.save == null:
		main._ready()
	main.save.persist = false
	main.save.unlocked = {"level0": true}
	main.save.best = {}
	_run.call_deferred()


func _run() -> void:
	for i in 20:
		Pc.apply_window(root)
		await process_frame
	Wide.apply(root)
	await process_frame
	print("window ", root.size, " viewport ", vp(), " mode ", mode, " (", root.mode, ") wide ", Wide.on, " hd ", Atlas.hd,
		" vsync ", DisplayServer.window_get_vsync_mode(), " max_fps ", Engine.max_fps, " physics ", Engine.physics_ticks_per_second, " time scale ", Engine.time_scale)
	main.flow._logos_end()
	await frames(5)
	main._start_level("level0")
	var t0 := Time.get_ticks_msec()
	var f0 := Engine.get_frames_drawn()
	await wait_step(["welcome"])
	say("start")
	await wait_step(["the_basics"])
	await next()
	await wait_step(["scroll"])
	say("scroll")
	# a right drag moves the view (twice: past the 300 the tutorial counts)
	for i in 3:
		await drag(Vector2(300, 200), Vector2(100, 150), 30, 2, MOUSE_BUTTON_RIGHT)
		if tut().step != "scroll":
			break
	await wait_step(["zoom"], 300)
	say("zoom")
	for i in 4:
		await wheel(Vector2(240, 160), i % 2 == 0, 6)
		if tut().step != "zoom":
			break
	await wait_step(["the_hive"], 300)
	await next()
	await wait_step(["do_path"])
	say("do_path")
	var lv: LevelData = sim().level
	await wait_handle()
	var r1 := cam().to_screen(Simulator.flag_position(lv, "res1"))
	r1 = Vector2(clampf(r1.x, 60.0, 420.0), clampf(r1.y, 90.0, 250.0))
	await space_drag("do_path", far_start(r1), r1)
	await wait_step(["do_trail_menu"], 300)
	say("do_trail_menu")
	await pick("worker")
	await wait_step(["do_build_worker"], 300)
	say("do_build_worker")
	await updates(80)
	await buy("worker", "do_build_worker")
	await wait_step(["deleting_trails1"], 600)
	await next()
	await wait_step(["deleting_trails2"], 300)
	say("deleting_trails2")
	await updates(150)
	# a click on the trail selects it (PC: the click becomes a hold)
	var tr: Dictionary = ts().creep_trails[0]
	var tab: Array = tr.main.table
	var mid: Array = tab[tab.size() / 2]
	await click(cam().to_screen(Vector2(mid[2], mid[3])))
	await updates(30)
	await wait_step(["deleting_trails3"], 300)
	say("deleting_trails3")
	await action("delete_trail")
	await wait_step(["do_build_worker2"], 300)
	say("do_build_worker2")
	await draw_trail("do_build_worker2 (worker trail to res2)", Simulator.flag_position(lv, "res2"))
	await pick("worker")
	await wait_step(["do_build_soldier"], 300)
	await next()
	await wait_step(["do_build_soldier1"], 300)
	await next()
	await wait_step(["do_build_soldier2"], 300)
	say("do_build_soldier2")
	await updates(60)
	await draw_trail("do_build_soldier2 (soldier trail)", Simulator.flag_position(lv, "res1") + Vector2(0, -120))
	await pick("soldier")
	await wait_step(["do_build_soldier3"], 300)
	say("after the soldier trail")
	await next()
	await wait_step(["do_build_soldier4"], 300)
	say("do_build_soldier4")
	await updates(100)
	await buy("soldier", "do_build_soldier4")
	await wait_step(["more_and_more"], 2400)
	await next()
	await wait_step(["pre_exit2"], 300)
	await next()
	await wait_step(["interlude"], 300)
	say("interlude")
	var ok := await wait_step(["clean up"], 9000)
	say("clean up")
	check("the tutorial asks for worker trails to the corpses (clean up)", ok)
	# the corpses: the nearest resource to the hive, else a point off the hive
	var target := Vector2(sim().hive.pos) + Vector2(150, -80)
	var best := 1e9
	for r in sim().resources:
		var p: Vector2 = r.pos
		if p.distance_to(sim().hive.pos) < best and p.distance_to(sim().hive.pos) > 80.0:
			best = p.distance_to(sim().hive.pos)
			target = p
	await updates(60)
	say("clean up, before the worker trail")
	await selected_then_handle("clean up")
	await hold_on_handle("clean up")
	var tg := cam().to_screen(target)
	tg = Vector2(clampf(tg.x, 60.0, 420.0), clampf(tg.y, 90.0, 250.0))
	await space_drag("clean up (worker trail to the corpses)", far_start(tg), tg)
	await pick("worker")
	say("clean up, after the worker trail")
	await next()
	await updates(200)
	say("after the tutorial")
	await tour("after the tutorial")
	for i in 1:
		await draw_trail("later trail %d" % (i + 1), Vector2(sim().hive.pos) + Vector2(-150 + 300 * i, 120))
		await pick("worker")
		await updates(300)
		say("later %d" % (i + 1))
	check("the level still runs at the end (the tests fit in level 0's waves: won %s)" % sim().won, not sim().won)
	var secs := float(Time.get_ticks_msec() - t0) / 1000.0
	print("frames drawn %d in %.1f s (%.0f fps), updates %d" % [Engine.get_frames_drawn() - f0, secs,
		float(Engine.get_frames_drawn() - f0) / secs, sim().update_count])
	print("tutorial_play: %d failed" % fails)
	quit(1 if fails > 0 else 0)
