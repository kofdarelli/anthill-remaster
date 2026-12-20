## imf::World, the parts between the touches and the simulator: World::Input (decompile 92085, machine code
## in build/world_input.asm) and the camera part of World::Update (92829): the tutorial's CenterCamera flag,
## Camera::Update, then the "touched" mark cleared.
##
## World::Input(gi): the user interface and the tutorial menu get the input first (not ported yet: taps on
## buttons do not move the camera anyway); FreezeAllInput stops everything. A pinch (free camera only, not
## FreezeZoom) zooms: zoom = finger distance / distance at the start x the zoom base, around the pinch centre,
## and adds the ratio to a counter that sends "zoomed" past 5. Without a pinch the zoom base is reset, and
## the simulator gets the input (unless FreezeSimulatorInput). Then, unless FreezeScroll, the camera pans by
## minus the pinch-centre move, or the one-finger drag's move when the simulator did not take it; the moved
## distance adds to a counter that sends "scrolled" past 300.
class_name GameWorld
extends RefCounted

var sim: Simulator
var camera: GameCamera
var input_handler := InputHandler.new()
var zoom_total := 0.0  # World+0xec
var scroll_total := 0.0  # World+0xf0
## PC play turns it off: a one-finger drag that no button, handle or trail took does not pan (the mouse's left button
## draws; the view moves by the right or middle drag, the keys and edge scrolling). The phone keeps the original's.
var finger_pans := true
## Simulator::Input(gi) -> consumed (Simulator.input).
var simulator_input: Callable


func _init(simulator: Simulator) -> void:
	sim = simulator
	var r: Array = sim.level.geo.pf_init.rect
	camera = GameCamera.new(Rect2(r[0], r[1], r[2], r[3]))
	# World::InitializeStep3: centre on the hive (World::center_camera), then Camera::Update(0)
	camera.update_transform()
	camera.set_center_at(sim.hive.pos)
	camera.update(0.0)
	sim.camera_update = update_camera
	sim.camera = camera
	simulator_input = sim.input


func touch(kind: String, pts: Array) -> void:
	match kind:
		"Began": input_handler.began(pts)
		"Moved": input_handler.moved(pts)
		"Ended": input_handler.ended(pts)


## World::Input: a World menu (the won screen, World+0xa4) takes the input alone.
var menu_input: Callable


func input() -> void:
	# Ingame::Input (0x2ae784): while Ingame+0x50 holds the level's LoadingMenu (fading out; the same overlay that
	# gives the first Simulator updates dt 0) the input goes to that menu and World::Input is not called: no pinch,
	# pan, toolbar or trail on level frames 0-53 (oracle level21: World::Input first reached on frame 54, the
	# first frame whose input follows Simulator.HOLD_UPDATES updates)
	if sim.update_count < Simulator.HOLD_UPDATES:
		return
	var gi: Dictionary = input_handler.gi
	if menu_input.is_valid():
		menu_input.call(gi)
		return
	var tut: Tutorial = sim.tutorial
	var consumed := false
	if ui_on:
		consumed = _user_interface_input(gi) or _tutorial_input(gi)
	if tut.has_flag("FreezeAllInput"):
		return
	var pinch := false
	if not consumed and not tut.has_flag("FreezeZoom") and gi.zoom and camera.mode == 2:
		camera.touched = true
		camera.vel = Vector2.ZERO
		var ratio := F32.div(gi.zoom_len, gi.zoom_start_len)
		camera.apply_zoom_delta(ratio)
		camera.change_zoom_origin(Vector2(F32.add(gi.zoom_center.x, camera.trans.x), F32.add(gi.zoom_center.y, camera.trans.y)))
		zoom_total = F32.add(zoom_total, ratio)
		pinch = true
		consumed = true
	else:
		camera.reset_zoom_base()
		if zoom_total > 5.0:
			zoom_total = -1.0
			tut.signal_event("zoomed")
		if not consumed and not tut.has_flag("FreezeSimulatorInput") and simulator_input.is_valid():
			consumed = simulator_input.call(gi)
	if tut.has_flag("FreezeScroll"):
		return
	var d: Vector2
	if pinch:
		d = gi.zoom_delta
	elif finger_pans and not consumed and gi.slide:
		d = gi.slide_delta
	else:
		if scroll_total > 300.0:
			scroll_total = -1.0
			tut.signal_event("scrolled")
		return
	if camera.mode != 2:
		return
	camera.touched = true
	camera.vel = Vector2.ZERO
	camera.apply_translation_delta(Vector2(-d.x, -d.y))
	scroll_total = F32.add(scroll_total, F32.sqrt32(F32.mla(F32.mul(d.x, d.x), d.y, d.y)))


## The menus' buttons (ButtonMenuItem): the toolbar's buy buttons and the tutorial menu's next button
## (button_close), screen polygons from the sprite scene (UiLayout). Off in the replay's commands mode.
var ui_on := false
var toolbar: Array = []
var close_button := {}
var tut_captured := false  # TutorialMenu+0xa8: a finger came down on the message panel


func enable_ui() -> void:
	ui_on = true
	var items: Dictionary = UiButtons.data().get("items", {})
	for k in ["worker", "soldier", "spitter", "bomber"]:
		if items.has("button_" + k):
			toolbar.append({"kind": k, "points": items["button_" + k], "pressed": false})
	close_button = {"points": items.get("button_close", []), "pressed": false}


## UserInterface::Input -> Toolbar::Input (AbstractMenu::Input over its items): a buy button fires
## Toolbar::OnBuyAnt -> Simulator::TryBuyAnt. The toolbar takes nothing while the tutorial hides it; a kind
## not enabled yet is a disabled item.
func _user_interface_input(gi: Dictionary) -> bool:
	if sim.tutorial.has_flag("HideToolbar"):
		return false
	for b in toolbar:
		b.disabled = not sim.unit_enabled(b.kind)
		var r := UiButtons.item_input(b, gi)
		if r[1]:
			sim.events.append(["TryBuyAnt", b.kind])
			sim.try_buy_ant(b.kind)
		if r[0]:
			return true
	return false


## TutorialSystem::Input -> TutorialMenu::Input (0x31d18c), while the message panel is shown: its next button
## (button_close, visible while the step shows it), then the panel itself takes a tap or a finger that came
## down on it (GetLabelBackgroundArea).
func _tutorial_input(gi: Dictionary) -> bool:
	var tut: Tutorial = sim.tutorial
	if not tut.menu_idle():
		return false
	close_button.visible = tut.next_enabled()
	var r := UiButtons.item_input(close_button, gi)
	if r[1]:
		tut.on_next_pressed()
	if r[0]:
		return true
	var area := tut.label_area()
	if gi.tap:
		return _in_rect(area, gi.tap_pos) and _capture()
	if gi.down and (tut_captured or gi.began):
		return _in_rect(area, gi.down_pos) and _capture()
	tut_captured = false
	return false


func _capture() -> bool:
	tut_captured = true
	return true


## The label area test: x in [x, x + w), y in [y, y + h).
static func _in_rect(r: Rect2, p: Vector2) -> bool:
	return r.position.x <= p.x and p.x < F32.add(r.position.x, r.size.x) and r.position.y <= p.y and p.y < F32.add(r.position.y, r.size.y)


## The camera part of World::Update, after the tutorial's update (Simulator.update takes the CenterCamera
## flag into center_camera_request and calls this before the simulation part).
func update_camera(dt: float) -> void:
	var cc: Dictionary = sim.center_camera_request
	if not cc.is_empty():
		sim.center_camera_request = {}
		# Variant::AsFpVector2: a marker name, or "x;y" (level 1's spawn_bug: "1012;484")
		var pos: Vector2 = Simulator.flag_position(sim.level, String(cc.get("Position", "")))
		camera.set_focus_target(pos, float(cc.get("Zoom", "-1")))
	camera.update(dt, sim.camera_shake_offset)
	sim.camera_shake_offset = null
	camera.touched = false
