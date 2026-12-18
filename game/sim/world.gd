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


func input() -> void:
	var gi: Dictionary = input_handler.gi
	var tut: Tutorial = sim.tutorial
	var consumed := false  # UserInterface::Input || TutorialSystem::Input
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
	elif not consumed and gi.slide:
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


## The camera part of World::Update, after the tutorial's update (Simulator.update takes the CenterCamera
## flag into center_camera_request and calls this before the simulation part).
func update_camera(dt: float) -> void:
	var cc: Dictionary = sim.center_camera_request
	if not cc.is_empty():
		sim.center_camera_request = {}
		var pos: Vector2 = sim.level.markers.get(String(cc.get("Position", "")), Vector2.ZERO)
		camera.set_focus_target(pos, float(cc.get("Zoom", "-1")))
	camera.update(dt, sim.camera_shake_offset)
	sim.camera_shake_offset = null
	camera.touched = false
