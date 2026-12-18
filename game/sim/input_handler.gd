## imf::InputHandler (decompile 29343-30330): turns touches (logical 480x320 screen points, one per finger)
## into the frame's GameInput, which the game reads in its next update and PostUpdate clears.
##
## GameInput fields (offsets in the original): tap +0x10 (pos +0x14), hold +0x1c (+0x20), slide = one-finger
## drag +0x28 (pos +0x2c, delta since the last move +0x34, start +0x3c), pan = two fingers +0x44 (average
## +0x48, delta +0x50, start +0x58), zoom = pinch +0x60 (centre +0x64 and +0x6c, centre delta +0x74, finger
## distance +0x7c, at the start +0x80), down +0x84 (just began +0x85, pos +0x88), up +0x90 (pos +0x94).
## A tap is a release within 0.2 s of the touch with at most 5 of movement (the distances from the touch
## point, summed over the moves); a hold is the same finger still down after 0.2 s (every frame from then on).
## The multi-touch list (AddMultiTouch and the rest) only feeds the touch markers and is left out.
class_name InputHandler
extends RefCounted

var gi := {}

var time_stamp := 0.0
var touching := false
var last_touch := Vector2.ZERO
var potential_tap := false
var tap_location := Vector2.ZERO
var tap_time := 0.0
var movement := 0.0
var potential_slide := false
var slide_start := Vector2.ZERO
var slide_last := Vector2.ZERO
var potential_pan := false
var pan_start := Vector2.ZERO
var pan_last := Vector2.ZERO
var potential_zoom := false
var zoom_p1 := Vector2.ZERO
var zoom_p2 := Vector2.ZERO
var zoom_start := Vector2.ZERO
var zoom_last := Vector2.ZERO
var zoom_start_len := 0.0


func _init() -> void:
	gi = {"tap": false, "tap_pos": Vector2.ZERO, "hold": false, "hold_pos": Vector2.ZERO,
		"slide": false, "slide_pos": Vector2.ZERO, "slide_delta": Vector2.ZERO, "slide_start": Vector2.ZERO,
		"pan": false, "pan_pos": Vector2.ZERO, "pan_delta": Vector2.ZERO, "pan_start": Vector2.ZERO,
		"zoom": false, "zoom_center": Vector2.ZERO, "zoom_delta": Vector2.ZERO, "zoom_len": 0.0, "zoom_start_len": 0.0,
		"down": false, "began": false, "down_pos": Vector2.ZERO, "up": false, "up_pos": Vector2.ZERO}


func began(pts: Array) -> void:
	if pts.size() == 1:
		gi.down = true
		gi.began = true
		gi.down_pos = pts[0]
		touching = true
		last_touch = pts[0]
		if not potential_tap:
			potential_tap = true
			tap_location = pts[0]
			tap_time = time_stamp
			movement = 0.0


func moved(pts: Array) -> void:
	if potential_tap:
		if pts.size() == 1:
			var p: Vector2 = pts[0]
			var dy := F32.sub(p.y, tap_location.y)
			var dx := F32.sub(p.x, tap_location.x)
			movement = F32.add(F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy)), movement)
		else:
			potential_tap = false
	if pts.size() == 1:
		var p: Vector2 = pts[0]
		gi.down = true
		gi.began = false
		gi.down_pos = p
		touching = true
		last_touch = p
		if not potential_slide:
			potential_slide = true
			slide_start = p
			slide_last = p
		else:
			gi.slide_pos = p
			gi.slide = true
			gi.slide_start = slide_start
			gi.slide_delta = Vector2(F32.sub(p.x, slide_last.x), F32.sub(p.y, slide_last.y))
			slide_last = p
	else:
		gi.slide = false
		potential_slide = false
	_update_pan(pts)
	_update_zoom(pts)


static func _average(pts: Array) -> Vector2:
	var sx := 0.0
	var sy := 0.0
	for p in pts:
		sx = F32.add(sx, p.x)
		sy = F32.add(sy, p.y)
	var n := float(pts.size())
	return Vector2(F32.div(sx, n), F32.div(sy, n))


func _update_pan(pts: Array) -> void:
	if pts.size() < 2:
		return
	var a := _average(pts)
	if not potential_pan:
		pan_start = a
		potential_pan = true
		pan_last = a
	var last := pan_last
	gi.pan_pos = a
	pan_last = a
	gi.pan = true
	gi.pan_delta = Vector2(F32.sub(a.x, last.x), F32.sub(a.y, last.y))
	gi.pan_start = pan_start


## InputHandler::FindCorrespondingPointIndex: the nearest point (none when all are 3.4e38 or more away).
static func _nearest(p: Vector2, pts: Array) -> int:
	var best := 3.4028234663852886e38
	var at := -1
	for i in pts.size():
		var q: Vector2 = pts[i]
		var dx := F32.sub(q.x, p.x)
		var dy := F32.sub(q.y, p.y)
		var d := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
		if d < best:
			best = d
			at = i
	return at


func _update_zoom(pts: Array) -> void:
	if pts.size() < 2:
		return
	var a: Vector2 = pts[0]
	var b: Vector2 = pts[1]
	if potential_zoom:
		a = pts[maxi(_nearest(zoom_p1, pts), 0)]
		b = pts[maxi(_nearest(zoom_p2, pts), 0)]
	var dx := F32.sub(a.x, b.x)
	var dy := F32.sub(a.y, b.y)
	var l := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
	if not (0.0 < l):
		return
	zoom_p1 = a
	zoom_p2 = b
	var c := Vector2(F32.mul(F32.add(b.x, a.x), 0.5), F32.mul(F32.add(b.y, a.y), 0.5))
	var start_len: float
	if not potential_zoom:
		zoom_start = c
		potential_zoom = true
		zoom_last = c
		zoom_start_len = l
		start_len = l
	else:
		start_len = zoom_start_len
	var last := zoom_last
	zoom_last = c
	gi.zoom_center = c
	gi.zoom_start_len = start_len
	gi.zoom = true
	gi.zoom_len = l
	gi.zoom_delta = Vector2(F32.sub(c.x, last.x), F32.sub(c.y, last.y))


func ended(pts: Array) -> void:
	if touching:
		touching = false
		gi.down = false
		gi.up_pos = last_touch
		gi.up = true
	var tapped := false
	if potential_tap:
		if pts.size() == 1 and F32.sub(time_stamp, tap_time) < 0.20000000298023224 and movement <= 5.0:
			gi.tap_pos = pts[0]
			gi.tap = true
			tapped = true
		potential_tap = false
	if not tapped:
		gi.tap = false
	if potential_slide:
		potential_slide = false
		gi.slide = false
	if potential_pan:
		potential_pan = false
		gi.pan = false
	if potential_zoom:
		potential_zoom = false
		gi.zoom = false


## InputHandler::PostUpdate(dt), after the frame's update: the one-frame events end, the clock runs, a held
## finger becomes a hold.
func post_update(dt: float) -> void:
	gi.up = false
	gi.slide = false
	gi.pan = false
	gi.tap = false
	gi.hold = false
	time_stamp = F32.add(time_stamp, dt)
	gi.zoom_delta = Vector2.ZERO
	if potential_tap and F32.sub(time_stamp, tap_time) > 0.20000000298023224 and movement <= 5.0:
		gi.hold = true
		gi.hold_pos = tap_location
	if touching:
		gi.down = true
		gi.began = false
		gi.down_pos = last_touch
