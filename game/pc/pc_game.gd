## PC play in a level: the keyboard and the mouse's other buttons, turned into what a finger does or into the very
## calls a finger's button would make, at the same point of the frame (before World::Input). The simulation's rules are
## not touched: a key that buys an ant runs Toolbar::OnBuyAnt's TryBuyAnt, a key that picks from the trail pop-up runs
## TrailMenuResult, Delete runs the delete button's CancelCreepTrail, each only when the button itself could fire;
## the camera moves through Camera::ApplyTranslationDelta / the pinch's zoom calls and counts towards the World's
## scroll and zoom totals (the tutorial's "scrolled" / "zoomed"), only when a finger could move it.
##
## Clicking a trail selects it: a left click (shorter than the 0.2 s hold, moving at most 5 units) that lands within
## the 24 units TrailSimulator's hold selects from, on no button, is turned into a held finger: its release is put off
## until the held finger has selected the trail (the InputHandler's hold at 0.2 s, TrailSimulator's hold part), as a
## player holding the finger there would. Only the touches change, so a replay of the touches gives the same game.
class_name PcGame
extends RefCounted

const PAN_SPEED := 6.0  # screen units per frame (360 a second) for the camera keys
const KEY_ZOOM := 1.025  # per frame, the zoom keys (= / -)
const WHEEL_ZOOM := 1.1  # per wheel step
const WHEEL_PAN := 40.0  # screen units per Shift+wheel step
const EDGE := 6.0  # screen units from the window's edge where edge scrolling starts
const HANDLE_REACH := 1.6  # the trail handle's grab distance, times the original's 48 screen units, for the mouse
const REPEAT_FIRST := 24  # frames before a held buy key repeats
const REPEAT_EVERY := 8  # then every 8 frames (7.5 a second)
const UNITS := ["worker", "soldier", "spitter", "bomber"]

var main: Node
var pan := Vector2.ZERO  # the view's move asked for since the last frame (screen units; + right / down)
var zooms: Array = []  # [ratio, screen point]
var actions: Array = []  # key actions since the last frame
var _held := {}  # unitN -> frames held
## click-to-select: the left button's press and the release waiting for the hold
var press := {}  # {frame, pos, moved}
var release_wait := {}  # {pos, frame}
var mouse_screen := Vector2(-1, -1)  # the pointer, in screen units (edge scrolling)
var mouse_in := false


func _init(m: Node) -> void:
	main = m


func _sim() -> Simulator:
	return main.sim


func _world() -> GameWorld:
	return main.world


## A World menu (pause, game over) or the won screen takes the input alone.
func menu_open() -> bool:
	return main.vis.world_menu != null or main.vis.won != null


func _tut() -> Tutorial:
	return _sim().tutorial


func _cam_ok(flag: String) -> bool:
	if _sim() == null or menu_open():
		return false
	var t := _tut()
	if t.has_flag("FreezeAllInput") or t.has_flag(flag):
		return false
	return _world().camera.mode == 2


## The view moves by d screen units, as a finger's slide of -d does (World::Input: ApplyTranslationDelta, the scroll
## counter).
func _pan(d: Vector2) -> void:
	var cam: GameCamera = _world().camera
	cam.touched = true
	cam.vel = Vector2.ZERO
	cam.apply_translation_delta(d)
	var w := _world()
	w.scroll_total = F32.add(w.scroll_total, F32.sqrt32(F32.mla(F32.mul(d.x, d.x), d.y, d.y)))


## A zoom step about a screen point, as a pinch's frame does (zoom from the base, the origin moved, the zoom counter).
func _zoom(ratio: float, p: Vector2) -> void:
	var cam: GameCamera = _world().camera
	cam.touched = true
	cam.vel = Vector2.ZERO
	cam.reset_zoom_base()
	cam.apply_zoom_delta(ratio)
	cam.change_zoom_origin(Vector2(p.x + cam.trans.x, p.y + cam.trans.y))
	_world().zoom_total += ratio


## Before the frame's touches and World::Input: the camera keys and mouse moves, the zoom, the key actions, a click's
## release once its hold has selected.
func pre_step() -> void:
	if _sim() == null:
		pan = Vector2.ZERO
		zooms.clear()
		actions.clear()
		return
	# the camera keys, held
	var k := Vector2(float(Pc.held("cam_right")) - float(Pc.held("cam_left")), float(Pc.held("cam_down")) - float(Pc.held("cam_up")))
	var d := pan + k * PAN_SPEED
	if Pc.get_s("edge_scroll") and mouse_in and not press.has("frame"):
		var area := Wide.screen_area(main.get_viewport().get_visible_rect().size)
		var m := mouse_screen
		var e := Vector2(float(m.x > area.end.x - EDGE) - float(m.x < area.position.x + EDGE), float(m.y > area.end.y - EDGE) - float(m.y < area.position.y + EDGE))
		d += e * PAN_SPEED
	pan = Vector2.ZERO
	if d != Vector2.ZERO and _cam_ok("FreezeScroll"):
		_pan(d)
	var z := float(Pc.held("zoom_in")) - float(Pc.held("zoom_out"))
	if z != 0.0:
		zooms.append([KEY_ZOOM if z > 0.0 else 1.0 / KEY_ZOOM, Vector2(240, 160)])
	if not zooms.is_empty() and _cam_ok("FreezeZoom"):
		var ratio := 1.0
		var at: Vector2 = zooms[zooms.size() - 1][1]
		for zz in zooms:
			ratio *= float(zz[0])
		_zoom(ratio, at)
	zooms.clear()
	# a buy key held repeats
	for i in 4:
		var a := "unit%d" % (i + 1)
		if Pc.held(a):
			_held[a] = _held.get(a, 0) + 1
			var n: int = _held[a]
			if n > REPEAT_FIRST and (n - REPEAT_FIRST) % REPEAT_EVERY == 0 and not _trail_menu().size():
				actions.append(a)
		else:
			_held.erase(a)
	for a in actions:
		_do(a)
	actions.clear()
	_release_if_selected()
	_feed_handle_press()


# ---- the key actions -----------------------------------------------------------------------------------------

func _trail_menu() -> Dictionary:
	for itf in _sim().interfaces:
		if itf.kind == "trail_menu":
			return itf
	return {}


## Whether a touch would reach the simulator's interfaces now (World::Input's FreezeAllInput, its
## FreezeSimulatorInput; Simulator::Input with waves left).
func _sim_input_ok() -> bool:
	var t := _tut()
	return not t.has_flag("FreezeAllInput") and not t.has_flag("FreezeSimulatorInput") and not _sim().all_waves_done()


func _do(a: String) -> void:
	if a == "pause":
		pause()
		return
	if menu_open() or not main.world.ui_on:
		return
	var sim := _sim()
	match a:
		"unit1", "unit2", "unit3", "unit4":
			var kind: String = UNITS[int(a.substr(4)) - 1]
			var tm := _trail_menu()
			if not tm.is_empty():
				# the trail pop-up's button of that kind (TrailMenu::Input -> TrailMenuResult), when it would fire
				if not _sim_input_ok():
					return
				for b in tm.buttons:
					if String(b.name) == kind and not b.disabled:
						Sound.cue("menu_select")
						sim.trail_sim.trail_menu_result(kind)
				return
			# the toolbar's buy button (Toolbar::OnBuyAnt -> TryBuyAnt): not while the tutorial hides the toolbar,
			# not for a kind not enabled yet (a disabled item)
			if sim.tutorial.has_flag("HideToolbar") or not sim.unit_enabled(kind):
				return
			sim.events.append(["TryBuyAnt", kind])
			Sound.cue("menu_select" if sim.try_buy_ant(kind) else "menu_error")
		"delete_trail":
			var ts := sim.trail_sim
			if ts.selected_trail != 0 and ts.selected_button != 0 and _sim_input_ok():
				Sound.cue("menu_error")
				ts.cancel_creep_trail(ts.selected_trail)
		"cancel":
			# Esc / a right click: the pop-up's cancel button, or what a tap does to a selected trail
			if not _sim_input_ok():
				return
			if not _trail_menu().is_empty():
				Sound.cue("menu_error")
				sim.trail_sim.trail_menu_result("cancel")
			elif sim.trail_sim.selected_trail != 0:
				sim.trail_sim.clear_selected_trail()
				sim.trail_sim.release_trail()
		"pause":
			pause()
		"next":
			# the tutorial's next button (TutorialMenu::Input -> OnNextPressed), while it is shown
			var t := sim.tutorial
			if t.menu_idle() and t.next_enabled():
				t.on_next_pressed()


## Esc in a level: the pop-up's cancel or the selected trail's deselection when there is one, else the pause menu.
func back() -> void:
	if _sim() == null:
		return
	var ts := _sim().trail_sim
	if (not _trail_menu().is_empty() or ts.selected_trail != 0) and _sim_input_ok():
		actions.append("cancel")
	else:
		actions.append("pause")


## World::DoPause, as ui_top's pause button does (P, Esc, the window losing focus).
func pause() -> void:
	if _sim() != null and main.menus != null and not menu_open() and main.vis.fade_state == 0:
		main.menus.open_pause()


# ---- the press the hill's handle waits for -------------------------------------------------------------------
# The hill has no trail waiting at its handle for a moment after each trail (the pop-up's pick, then StartTrail in the
# next PostUpdate) and while a cancelled one retracts (0.2 - 0.9 s). A finger held still on the handle then is a hold,
# and TrailSimulator's hold part selects the nearest creep trail within 24: every trail starts at the hill, so one is
# always there. A selected trail cancels the build trail and PostUpdate starts none while it stays selected, so no drag
# from the handle draws until the selection is cleared; the original clears it with a tap, which on the PC was a click
# that the click-to-select below turned back into a hold on the same trails (the player stuck at level 0's "clean up").
# So a left press on the handle while no trail waits there is held back (no touch yet) until the hill's trail is
# there, a selected trail deselected first as a tap does; then the press goes in as it was. Holding the "draw trail"
# key (Space) a press anywhere in the field goes in at the handle itself, the drag's points after it, as a finger put
# on the handle and moved to the pointer: the trail follows the pointer.

const HANDLE_WAIT := 90  # updates a press waits for the hill's trail before it goes in as it was
var handle_press := {}  # {pos, last, space, frame, started}


## The hill's handle on the screen: the build trail's end, else the hill (where the next one starts).
func handle_screen() -> Vector2:
	var ts := _sim().trail_sim
	var w: Vector2 = ts.end_point() if ts.build_trail != 0 and not ts.build_retracting else Vector2(_sim().hive.pos)
	return _world().camera.to_screen(w)


## A trail waits at the handle for a finger.
func trail_ready() -> bool:
	var ts := _sim().trail_sim
	return ts.build_trail != 0 and ts.bt_state == 1 and not ts.build_retracting and ts.selected_trail == 0 and not ts.hold_pending


## A trail is there or will be (PostUpdate starts one): the hill alive, new trails allowed, the input reaching them.
func trail_coming() -> bool:
	var sim := _sim()
	if sim.hive.is_empty() or not sim.hive.get("alive", true) or not main.world.ui_on:
		return false
	return _sim_input_ok() and not sim.trail_sim.should_disable_main_trail()


## On a HUD button or the tutorial's message band: the press stays theirs.
func _on_hud(p: Vector2) -> bool:
	var w := _world()
	var vp: Vector2 = main.get_viewport().get_visible_rect().size if main.is_inside_tree() else Wide.BASE
	if Wide.on and Wide.margin(vp) != Vector2.ZERO and Wide._button_shift(p, w, vp) != null:
		return true
	if not _tut().has_flag("HideToolbar"):
		for b in w.toolbar:
			if UiButtons.poly_hit(Vector2.ZERO, 1.0, b.points, p):
				return true
	return _tut().menu_idle() and GameWorld._in_rect(_tut().label_area(), p)


## The left press: true when it is held back for the handle (handle_press).
func left_down(p: Vector2) -> bool:
	release_wait = {}
	handle_press = {}
	var near := false
	if _sim() != null and not menu_open() and trail_coming():
		near = p.distance_to(handle_screen()) < 48.0 * HANDLE_REACH
	press = {"frame": main.frame, "pos": p, "moved": 0.0, "near": near}
	if _sim() == null or menu_open() or not trail_coming() or _on_hud(p):
		return false
	var space := Pc.held("draw_trail")
	if not space and (not near or trail_ready()):
		return false  # the press goes in as it is (on the waiting handle it starts the drawing itself)
	handle_press = {"pos": p, "last": p, "space": space, "frame": main.frame, "started": false}
	return true


## A press held back for the handle, not in yet: the pointer's moves wait with it.
func holding_press() -> bool:
	return not handle_press.is_empty() and not handle_press.started


## Before the frame's touches: the held-back press goes in once the hill's trail waits (see above).
func _feed_handle_press() -> void:
	if not handle_press.is_empty() and handle_press.get("move_next", false):
		# the update after the press: the pointer's place (one point per update reaches the simulation: the press and
		# a move in the same update would leave only the move, away from the handle)
		handle_press.move_next = false
		main.pending.append(["Moved", [handle_press.last], true])
		return
	if not holding_press():
		return
	var ts := _sim().trail_sim
	if ts.selected_trail != 0 and _sim_input_ok():
		# what a tap does to a selected trail (TrailSimulator::Input): deselected; PostUpdate starts the hill's trail
		ts.clear_selected_trail()
		ts.release_trail()
	var hp := handle_press
	var at: Vector2
	if trail_ready():
		at = handle_screen() if hp.space else hp.pos
	elif main.frame - int(hp.frame) > HANDLE_WAIT or not trail_coming():
		hp.started = true
		if hp.space:
			return  # nothing to draw from: the press is dropped
		at = hp.pos  # the press as it was
	else:
		return
	hp.started = true
	# straight to the world's input (a key's tap is marked so: no widescreen HUD move, the press is in the field)
	Wide._touch_shift = {}
	main.pending.append(["Began", [at], true])
	hp.move_next = hp.last != at


# ---- click to select a trail ---------------------------------------------------------------------------------

func left_move(p: Vector2) -> void:
	if press.has("pos"):
		press.moved = maxf(press.moved, p.distance_to(press.pos))
	if not handle_press.is_empty():
		handle_press.last = p


## The left button's release: true when it is put off (the click becomes a hold on a trail) or dropped (a press held
## back for the handle that never went in: a click on the handle with a trail selected deselects it, as a tap does).
func left_up(p: Vector2) -> bool:
	var pr := press
	press = {}
	var hp := handle_press
	handle_press = {}
	if _sim() == null or pr.is_empty() or menu_open():
		return false
	if not hp.is_empty():
		if hp.started:
			return false
		var ts := _sim().trail_sim
		if ts.selected_trail != 0 and _sim_input_ok():
			ts.clear_selected_trail()
			ts.release_trail()
		return true
	if main.frame - int(pr.frame) >= 12 or float(pr.moved) > 5.0:
		return false  # a hold or a drag already
	if pr.get("near", false):
		return false  # a click on the hill's handle is not one on the trails that start there
	if not _on_trail(pr.pos) or _on_button():
		return false
	release_wait = {"pos": p, "frame": main.frame}
	return true


## A creep trail (not retracting) within 24 world units of the screen point, as the hold part looks for one.
func _on_trail(p: Vector2) -> bool:
	var w := _world().camera.to_world(p)
	for t in _sim().trail_sim.creep_trails:
		if t.retracting:
			continue
		var c: Variant = TrailSim._closest_point(t.main, w)
		if c != null and (c as Vector2).distance_squared_to(w) < 576.0:
			return true
	return false


## The press went to a button (toolbar, tutorial, pop-up, delete button) or the trail drawing: a click there stays one.
func _on_button() -> bool:
	var w := _world()
	for b in w.toolbar:
		if b.pressed:
			return true
	if w.close_button.get("pressed", false) or w.tut_captured:
		return true
	for itf in _sim().interfaces:
		if itf.get("pressed", false):
			return true
		for b in itf.get("buttons", []):
			if b.pressed:
				return true
	var ts := _sim().trail_sim
	return ts.build_trail != 0 and ts.bt_state == 0


## The held click's release, once the hold has selected (or after 0.6 s if it did not).
func _release_if_selected() -> void:
	if release_wait.is_empty():
		return
	if _sim().trail_sim.selected_trail != 0 and main.frame - int(release_wait.frame) >= 1 or main.frame - int(release_wait.frame) > 36:
		main.pending.append(["Ended", [release_wait.pos]])
		release_wait = {}


# ---- the key hints -------------------------------------------------------------------------------------------

## After the toolbar's text fields: each buy button's key, small, in its top right corner, in the toolbar's lettering
## (white_small_bold), fading with the button; dimmed while its kind is locked.
func draw_toolbar_hints(vis: Visualizer, sim: Simulator, hidden: bool) -> void:
	if not Pc.get_s("key_hints") or hidden or vis._ui == null:
		return
	var items: Dictionary = UiButtons.data().get("items", {})
	var font := BmFont.get_font("white_small_bold")
	for i in 4:
		var kind: String = UNITS[i]
		var pts: Array = items.get("button_" + kind, [])
		if pts.is_empty():
			continue
		var box := Rect2(Vector2(pts[0][0], pts[0][1]), Vector2.ZERO)
		for p in pts:
			box = box.expand(Vector2(p[0], p[1]))
		var col: Color = vis._ui.item_color("button_" + kind)
		if col.a <= 0.0:
			continue
		if not sim.unit_enabled(kind):
			col = Color(col.r, col.g, col.b, col.a * 0.45)
		var t := Pc.key_of("unit%d" % (i + 1))
		if t == "":
			continue
		# the top right corner: the count stands top left, the price bottom right
		# a mouse button's name ("Mouse Right") is longer than a key's: smaller to stay on the button
		var w := font.text_width(t)
		vis._label_at(Rect2(box.end.x - 24.0, box.position.y + 1.0, 20.0, 12.0), font, t, 2, col, MenuScreen.SCREEN2, -1, minf(0.9, 26.0 / maxf(w, 1.0)))


## After the interfaces: the trail pop-up's keys at its buttons (worker, soldier, spitter: their buy keys; cancel:
## Esc), in world units scaled with the menu (1 / zoom), as the menu keeps its size on screen.
func draw_popup_hints(vis: Visualizer, sim: Simulator, view2: Array, z: float) -> void:
	if not Pc.get_s("key_hints"):
		return
	var font := BmFont.get_font("white_small_bold")
	var s := 1.0 / z
	for itf in sim.interfaces:
		if itf.kind != "trail_menu":
			continue
		for b in itf.buttons:
			var name := String(b.name)
			var t := Pc.key_of("back") if name == "cancel" else Pc.key_of("unit%d" % (UNITS.find(name) + 1))
			if t == "" or (name != "cancel" and UNITS.find(name) < 0):
				continue
			var c := Vector2.ZERO
			for p in b.points:
				c += Vector2(p[0], p[1])
			c /= maxf(1.0, float(b.points.size()))
			# towards the wedge's outer edge, where the icon leaves room
			var at: Vector2 = itf.pos + b.offset + c * 1.3 * s  # as UiButtons.button_input places the polygon
			var col := Color(1, 1, 1, 0.45) if b.disabled else Color.WHITE
			var sc := minf(s, 28.0 * s / maxf(font.text_width(t), 1.0))
			vis._label_at(Rect2(at.x - 12.0 * s, at.y - 6.0 * s, 24.0 * s, 12.0 * s), font, t, 0, col, view2, -1, sc)
