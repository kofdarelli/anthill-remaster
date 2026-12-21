## imf::TrailSimulator, the simulation side: the trail being drawn (the "build trail"), finished ant trails
## (CreepTrail, Simulator+0xa0) and their registration at the hive (evidence C from the machine code; the
## splines are checked against the original's in tests/spline_check.gd).
##
## The drawing input (TrailSimulator::Input, ActiveTrailInput, ReleaseTrail, selecting by holding) is
## ported from the machine code (docs/PORT.md, "trail drawing"); the replay's command layer can still hand
## over the finished points (ConstructTrail) instead.
class_name TrailSim
extends RefCounted

var sim: Simulator
## TrailSimulator+4: the build trail waiting at the hive for the finger (an imf::Trail, so it holds an entity
## id); 0 = none.
var build_trail: int = 0
var creep_trails: Array = []  # Simulator+0xa0
var _trail_by_id: Dictionary = {}  # the same trails by id (none is ever taken out of creep_trails)


var selected_trail := 0  # TrailSimulator+8: while a trail is selected (its menu up), no new build trail
var build_retracting := false  # Trail+0x30
var build_retract_time := 0.0  # Trail+0x34
var build_drawn := 0.0
## The build trail (imf::BuildTrail) while build_trail != 0:
var bt_pos := Vector2.ZERO  # Trail+0x14: its hive
var bt_points: Array = []  # +0x94: the drawn points, the hive first
var bt_spline := Spline2D.new()  # Trail+0x3c: through the points and the finger
var bt_state := 1  # +0xb4: 0 drawing, 1 waiting for the finger (at first, and once released)
var bt_offset := Vector2.ZERO  # +0x88: finger - end point when the drawing resumed
var bt_short := true  # +0xa0: no point farther than bt_min from the hive yet
var bt_long_once := false  # +0xa1
var bt_clamped := false  # +0xa2
var bt_clamp := Vector2.ZERO  # +0xa4
var bt_min := 0.0  # +0x90: the hive's radius (StartTrail's third argument)
var bt_reach := 1.0  # Trail+0x2c: 1 / camera zoom, set by PostUpdate
## How far from the trail's end (the white handle) a press still takes it, times the original's 48 screen units. PC play
## makes it larger: a mouse pointer is less sure than a fingertip and a miss would otherwise start nothing.
var reach_scale := 1.0
## Widescreen play only (main.gd sets it; zero everywhere else, so the original's rule is unchanged): the window's
## margin around the original screen in screen units. The edge scroll then starts at the same distance from the
## window's edge as on the phone's 3:2 screen.
var edge_margin := Vector2.ZERO
var bt_menu := 0  # Trail+0x84: the trail menu's interface id
var hold_pending := false  # TrailSimulator+0xc: a hold selects; still down after it keeps selecting
var hold_point := Vector2.ZERO  # TrailSimulator+0x10
var selected_button := 0  # the selected trail's +0x84: its delete button (an interface id)


func _init(simulator: Simulator) -> void:
	sim = simulator


func get_trail(id: int) -> Dictionary:
	var t: Variant = _trail_by_id.get(id)
	return {} if t == null else t


## TrailSimulator::ConstructTrail(kind): the build trail's points become a CreepTrail of that kind, registered
## at its hive. The build trail itself is used up (PostUpdate makes the next one).
func construct_trail(kind: String, hive_id: int, pts: Array) -> Dictionary:
	var main := Spline2D.new()
	main.generate(pts)
	var t := {"id": sim.new_id(), "kind": kind, "hive": hive_id, "main": main, "retracting": false}
	var side := Spline2D.new()
	side.generate(CreepTrailPath.side_points(main))
	t.side = side
	# +0xd0: where the side path turns at the far end (the side path's table entry closest to the trail's end)
	var end := main.get_point(main.total_length())
	t.turn = _closest_len(side, end, -3.4028234663852886e38, 3.4028234663852886e38, 0.0)
	# +0xd4: the direction new ants leave the hive in
	var tn := side.get_tangent(0.0)
	t.heading = F32.get_angle(tn.x, tn.y)
	creep_trails.append(t)
	_trail_by_id[t.id] = t
	clear_build_trail()
	var h: Dictionary = sim.hive
	if not h.trails.has(kind):
		h.trails[kind] = []
	(h.trails[kind] as Array).append(t.id)
	sim.events.append(["RegisterTrail", kind, t.id])
	return t


## TrailSimulator::TrailMenuResult(name): "cancel" cancels the build trail, a buildable kind constructs it.
func trail_menu_result(name: String) -> void:
	sim.events.append(["TrailMenuResult", name])
	if name == "cancel":
		sim.signal_tutorial("trail_menu_cancelled")
		cancel_build_trail()
	elif sim.game.creeps.has(name):
		sim.signal_tutorial("trail_menu_done")
		construct_trail_from_build(name)


## TrailSimulator::ConstructTrail(kind) from the build trail: its points and its end point.
func construct_trail_from_build(kind: String) -> void:
	if build_trail == 0:
		push_warning("ConstructTrail without a build trail")
		return
	var pts := bt_points.duplicate()
	pts.append(end_point())
	construct_trail(kind, sim.hive.id, pts)


## Spline2D::GetClosestPoint(p, lo, hi): the table entry nearest p among those with lo <= length <= hi; its
## length (or fallback when none qualifies).
static func _closest_len(s: Spline2D, p: Vector2, lo: float, hi: float, fallback: float) -> float:
	var best := 3.4028234663852886e38
	var at := -1
	for i in s.table.size():
		var e: Array = s.table[i]
		if e[1] < lo or e[1] > hi:
			continue
		var dx := F32.sub(e[2], p.x)
		var dy := F32.sub(e[3], p.y)
		var d := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
		if best > d:
			best = d
			at = i
	return s.table[at][1] if at >= 0 else fallback


## CreepSimulator::GetClosestPointOnPath(trail, pos, a, b): a and b pick the part of the side path to search,
## 0..0.5 the way out (up to the turn) and 0.5..1 the way back; the result stays 16 short of the end.
static func closest_point_on_path(t: Dictionary, pos: Vector2, a: float, b: float) -> float:
	var side: Spline2D = t.side
	var tot := side.total_length()
	var cap := F32.sub(tot, 16.0) if not side.table.is_empty() else -16.0
	var d0: float = t.turn
	var lo: float
	var hi: float
	if a < 0.5:
		lo = F32.mul(F32.add(d0, d0), a)
	else:
		var aa := F32.add(a, -0.5)
		lo = F32.mla(d0, F32.add(aa, aa), F32.sub(tot, d0))
	if b < 0.5:
		hi = F32.mul(F32.add(d0, d0), b)
	else:
		var bb := F32.add(b, -0.5)
		hi = F32.mla(d0, F32.add(bb, bb), F32.sub(tot, d0))
	var l := _closest_len(side, pos, lo, hi, 0.0)
	return l if cap > l else cap


## TrailSimulator::GetTotalTrailLength(kind, hive): the mean there-and-back length of the hive's trails of
## that kind.
func total_trail_length(kind: String) -> float:
	var sum := 0.0
	var n := 0
	for id in sim.hive.trails.get(kind, []):
		var t := get_trail(id)
		if t.is_empty():
			continue
		n += 1
		var l: float = (t.main as Spline2D).total_length()
		sum = F32.add(sum, F32.add(l, l))
	if n != 0:
		sum = F32.div(sum, float(n))
	return sum


## TrailSimulator::PostUpdate (end of Simulator::Update): with no build trail and new trails allowed, each hive
## gets a fresh one (StartTrail, a new entity).
func post_update() -> void:
	if build_trail == 0:
		if selected_trail != 0:
			return
		if not should_disable_main_trail() and not sim.hive.is_empty() and sim.hive.alive:
			_start_trail(sim.hive.pos, float(sim.hive.radius))
		if build_trail == 0:
			return
	bt_reach = inv_cam_zoom()


## TrailSimulator::GetInvCamZoom.
func inv_cam_zoom() -> float:
	return F32.div(1.0, sim.camera.zoom) if sim.camera != null else 1.0


## TrailSimulator::ShouldDisableMainTrail: the tutorial's FreezeSimulatorInput or DisableNewTrail.
func should_disable_main_trail() -> bool:
	return sim.tutorial.has_flag("FreezeSimulatorInput") or sim.tutorial.has_flag("DisableNewTrail")


## TrailSimulator::StartTrail -> BuildTrail(pos, id, min length): waiting at the hive, its first point.
func _start_trail(pos: Vector2, min_len: float) -> void:
	build_trail = sim.new_id()
	sim.events.append(["StartTrail"])
	bt_pos = pos
	bt_points = [pos]
	sim.events.append(["AddPoint", [pos.x, pos.y]])  # the BuildTrail constructor's
	bt_spline = Spline2D.new()
	bt_state = 1
	bt_offset = Vector2.ZERO
	bt_short = true
	bt_long_once = false
	bt_clamped = false
	bt_clamp = Vector2.ZERO
	bt_min = min_len
	bt_reach = 1.0
	bt_menu = 0
	build_retracting = false
	build_retract_time = 0.0


## TrailSimulator::ClearBuildTrail: into the zombie list.
func clear_build_trail() -> void:
	if build_trail == 0:
		return
	remove_trail_interface()
	build_trail = 0
	build_retracting = false


## TrailSimulator::RemoveTrailInterface for the build trail: its trail menu goes.
func remove_trail_interface() -> void:
	if bt_menu != 0:
		sim.destroy_interface(bt_menu)
		bt_menu = 0


## Trail::GetEndPoint: the spline's end (less the retracted part), else the trail's position.
func end_point() -> Vector2:
	var tab: Array = bt_spline.table
	if tab.size() > 0:
		var last: float = tab[tab.size() - 1][1]
		if 0.0 < last:
			return bt_spline.get_point(last)
	return bt_pos


## TrailSimulator::CancelBuildTrail: a build trail drawn at least 0.01 long retracts first (Trail+0x30); an
## undrawn one goes at once (ClearBuildTrail: into the zombie list). drawn = its last point's length, or
## a negative number for no points.
func cancel_build_trail(drawn = null) -> void:
	if build_trail == 0:
		return
	if drawn == null:
		drawn = bt_spline.total_length() if bt_spline.table.size() > 0 else -1.0
	if drawn >= 0.009999999776482582:
		remove_trail_interface()
		build_retracting = true
		build_retract_time = 0.0
		build_drawn = drawn
		return
	clear_build_trail()


## TrailSimulator::Update, the build trail's part: a retracting one is cleared when RetractTrail is done,
## after (0.2 + 0.7 x clamp((length - 100) / 2400, 0, 1)) seconds.
func update(dt: float) -> void:
	_retract_creep_trails(dt)
	_update_build_trail(dt)
	_display_selected_trail_interface()


## TrailSimulator::DisplaySelectedTrailInterface: the selected trail's delete button, 36 / zoom above the point
## the finger held (made when the trail has none, moved there otherwise).
func _display_selected_trail_interface() -> void:
	if selected_trail == 0:
		return
	var pos := Vector2(hold_point.x, F32.mla(hold_point.y, inv_cam_zoom(), -36.0))
	if selected_button == 0:
		selected_button = sim.create_delete_button(selected_trail, pos)
	else:
		var itf := sim.get_interface(selected_button)
		if not itf.is_empty():
			itf.pos = pos


## TrailSimulator::Update's creep-trail part (RetractTrail 0x39f4e4): a cancelled trail retracts over
## (0.2 + 0.7 x clamp((length - 100) / 2400, 0, 1)) seconds (Trail+0x34 the time, +0x38 the part still shown:
## length x (1 - s)^2 for s = time / duration); once retracted and no creep walks it, it goes into the zombie
## list (only the drawing reads `gone`: nothing in the simulation looks at a retracting trail).
func _retract_creep_trails(dt: float) -> void:
	for t in creep_trails:
		if not t.retracting or t.get("gone", false):
			continue
		var length: float = t.main.total_length()
		var f := clampf(F32.mul(F32.add(length, -100.0), 0.00041666667675599456), 0.0, 1.0)
		var dur := F32.mla(0.20000000298023224, f, 0.699999988079071)
		t.retract_time = F32.add(dt, t.get("retract_time", 0.0))
		var k := clampf(F32.div(t.retract_time, dur), 0.0, 1.0)
		t.shown = F32.mul(length, F32.mul(F32.sub(1.0, k), F32.sub(1.0, k)))
		if dur <= t.retract_time:
			var walked := false
			for c in sim.creeps:
				if c.get("alive", true) and int(c.get("trail", 0)) == int(t.id):
					walked = true
					break
			if not walked:
				t.gone = true


func _update_build_trail(dt: float) -> void:
	if build_trail == 0:
		return
	if build_retracting:
		var f := F32.mul(F32.add(build_drawn, -100.0), 0.00041666667675599456)
		f = clampf(f, 0.0, 1.0)
		var dur := F32.mla(0.20000000298023224, f, 0.699999988079071)
		build_retract_time = F32.add(dt, build_retract_time)
		if dur <= build_retract_time:
			clear_build_trail()
			return
	if should_disable_main_trail():
		clear_build_trail()
	elif bt_short and bt_long_once and bt_state == 1:
		cancel_build_trail()


## TrailSimulator::CancelCreepTrail: the hive stops sending ants down the trail (Hive::UnregisterTrail) and
## the trail retracts; the ants on it turn home (CreepSimulator::FollowPath -> SkipPath).
func cancel_creep_trail(id: int) -> void:
	var t := get_trail(id)
	if t.is_empty() or t.retracting:
		return
	var h := sim.hive
	if not h.is_empty() and h.id == t.hive:
		var ids: Array = h.trails.get(t.kind, [])
		ids.erase(id)
	sim.signal_tutorial("trail_cancelled")
	t.retracting = true
	clear_selected_trail()


## TrailSimulator::ClearSelectedTrail (the selection marker is the drawing side's): only a selected trail
## signals "trail_deselected".
func clear_selected_trail() -> void:
	if selected_trail == 0:
		return
	if selected_button != 0:
		sim.destroy_interface(selected_button)  # RemoveTrailInterface(the selected trail)
		selected_button = 0
	selected_trail = 0
	sim.signal_tutorial("trail_deselected")


## TrailSimulator::SelectTrail: the previous selection is cleared first.
func select_trail(id: int) -> void:
	clear_selected_trail()
	selected_trail = id
	sim.signal_tutorial("trail_selected")


## TrailSimulator::Input(gi) (0x3a0794; cgi = CustomGameInput, points in the world): drawing the build
## trail, resuming it at its end, and selecting a CreepTrail by holding a finger on it. True = consumed.
func input(cgi: Dictionary) -> bool:
	var done := false
	if selected_trail != 0 and cgi.tap:
		clear_selected_trail()
		release_trail()
		return true
	if build_trail == 0 or hold_pending or build_retracting:
		release_trail()
	else:
		var down: bool = cgi.down
		var tap: bool = not down and cgi.tap
		var pt: Vector2 = cgi.down_pos if down else (cgi.tap_pos if tap else Vector2.ZERO)
		if bt_state == 0:
			if down:
				active_trail_input(Vector2(F32.sub(pt.x, bt_offset.x), F32.sub(pt.y, bt_offset.y)))
				_edge_scroll()
				return true
		elif bt_state == 1 and (down or tap):
			var reach := F32.mul(bt_reach, 48.0 * reach_scale)
			var e := end_point()
			var off := Vector2(F32.sub(pt.x, e.x), F32.sub(pt.y, e.y))
			if F32.sqrt32(F32.mla(F32.mul(off.x, off.x), off.y, off.y)) < reach:
				if down:
					bt_offset = off
					resume_draw()
					remove_trail_interface()
					return true
				done = true
		if not down:
			release_trail()
	if done:
		return true
	return _hold_select(cgi)


## The hold part of TrailSimulator::Input: a hold (or the finger still down after one) selects the nearest
## CreepTrail whose spline passes within 24 of the point.
func _hold_select(cgi: Dictionary) -> bool:
	var p: Vector2
	if cgi.hold:
		p = cgi.hold_pos
	elif cgi.down and hold_pending:
		p = cgi.down_pos
	else:
		hold_pending = false
		return false
	hold_pending = true
	hold_point = p
	var best := 3.4028234663852886e38
	var found: Dictionary = {}
	var at := Vector2.ZERO
	for t in creep_trails:
		if t.retracting:
			continue
		var c = _closest_point(t.main, p)
		if c == null:
			continue
		var dx := F32.sub(p.x, c.x)
		var dy := F32.sub(p.y, c.y)
		var d2 := F32.mla(F32.mul(dx, dx), dy, dy)
		if 576.0 <= d2:
			continue
		if d2 < best:
			best = d2
			found = t
			at = c
	if not found.is_empty():
		sim.events.append(["SelectTrail", [at.x, at.y], found.id])
		select_trail(found.id)
		cancel_build_trail()
		return true
	clear_selected_trail()
	return true


## Spline2D::GetClosestPoint(p, out): the table point nearest p (the first of equals), or null.
static func _closest_point(s: Spline2D, p: Vector2):
	var best := 3.4028234663852886e38
	var at = null
	for e in s.table:
		var dx := F32.sub(e[2], p.x)
		var dy := F32.sub(e[3], p.y)
		var d := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
		if d < best:
			best = d
			at = Vector2(e[2], e[3])
	return at


## The edge scroll after a drawing step: past 0.23 of the screen width from the centre (in y, or in x over
## the aspect ratio) the camera moves towards the trail's end, faster the farther out, at most 5 a frame.
func _edge_scroll() -> void:
	var cam: GameCamera = sim.camera
	if cam == null:
		return
	var e := cam.to_screen(end_point())
	var cx := F32.sub(e.x, 240.0)
	var cy := F32.sub(e.y, 160.0)
	if edge_margin != Vector2.ZERO:
		cx = signf(cx) * maxf(absf(cx) - edge_margin.x, 0.0)
		cy = signf(cy) * maxf(absf(cy) - edge_margin.y, 0.0)
	var my := absf(cy)
	var m := absf(F32.div(cx, 1.5))
	if m < my:
		m = my
	const EDGE := 110.4000015258789  # 480 x 0.23 in float32
	if m <= EDGE or sim.tutorial.has_flag("FreezeScroll"):
		return
	var k := F32.sub(m, EDGE)
	k = F32.mul(F32.mul(k, k), 0.0015999999595806003)
	if k > 5.0:
		k = 5.0
	cam.apply_translation_delta(Vector2(F32.mul(k, F32.div(cx, m)), F32.mul(k, F32.div(cy, m))))


## BuildTrail::ResumeDraw.
func resume_draw() -> void:
	if bt_state == 1:
		bt_state = 0
		sim.events.append(["ResumeDraw"])


## TrailSimulator::ReleaseTrail: the finger left a trail being drawn. Long enough, the trail menu opens at its
## end ("trail_menu_shown"); too short, it is cancelled.
func release_trail() -> void:
	if build_trail == 0 or bt_state != 0:
		return
	bt_state = 1
	sim.events.append(["ReleaseDraw"])
	if bt_short:
		cancel_build_trail()
		return
	sim.signal_tutorial("trail_menu_shown")
	var e := end_point()
	sim.events.append(["CreateTrailMenu", [e.x, e.y]])
	bt_menu = sim.create_trail_menu(e)


## TrailSimulator::ActiveTrailInput(p) (0x3a0154): the finger at p while drawing.
func active_trail_input(p: Vector2) -> void:
	sim.events.append(["ActiveTrailInput", [p.x, p.y]])
	var last: Vector2 = bt_points[bt_points.size() - 1]
	var pp := p
	# (a) a finger across an obstacle's edge is pushed back (0x3a01cc..0x3a0320): the first polygon (level+0xc, the
	# path finder's) with an edge crossed by last -> p (Polygon::GetIntersectingEdge: the crossing nearest the last
	# point) gives q, p projected onto that edge's line. When the last point lies inside the polygon
	# (Polygon::Intersects) the finger stays at the last point; else it goes to where last -> q first crosses an edge
	# (GetEdgeIntersectionPoint), or to q when it crosses none. Then the clamp below works with that point.
	for poly in sim.level.geo.pf_init.get("polygons", []):
		var edge = _intersecting_edge(poly, last, pp)
		if edge == null:
			continue
		var a: Vector2 = edge[0]
		var b: Vector2 = edge[1]
		var vx := F32.sub(pp.x, a.x)
		var vy := F32.sub(pp.y, a.y)
		var ex := F32.sub(b.x, a.x)
		var ey := F32.sub(b.y, a.y)
		var el := F32.sqrt32(F32.mla(F32.mul(ex, ex), ey, ey))  # fpLineSegment2::GetDir
		var ux := F32.div(ex, el) if el > 0.0 else 0.0
		var uy := F32.div(ey, el) if el > 0.0 else 0.0
		var proj := F32.mla(F32.mul(vx, ux), vy, uy)
		var q := Vector2(F32.add(F32.mul(proj, ux), a.x), F32.add(F32.mul(proj, uy), a.y))
		if _point_in_polygon(poly, last):
			pp = last
		else:
			var hit = _first_edge_crossing(poly, last, q)
			pp = hit if hit != null else q
		break
	# (b) ActiveTrailClampPoint
	var out := pp
	var clamped := false
	if bt_clamped:
		out = bt_clamp
		clamped = true
	else:
		var n := bt_points.size()
		if n >= 3:
			var i := 0
			while true:
				var a: Vector2 = bt_points[i]
				var b: Vector2 = bt_points[i + 1]
				var c := _seg_closest(a, b, pp)
				var dx := F32.sub(c.x, pp.x)
				var dy := F32.sub(c.y, pp.y)
				if F32.mla(F32.mul(dx, dx), dy, dy) < 100.0 or _seg_collides(last, pp, a, b):
					clamped = true
					break
				i += 1
				if n - 1 <= i + 1:
					break
			if clamped:
				out = last
				bt_clamped = true
				bt_clamp = last
	if clamped:
		var dx := F32.sub(last.x, bt_clamp.x)
		var dy := F32.sub(last.y, bt_clamp.y)
		if 5.0 < F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy)):
			return
	# (c) turning back removes the last point; 32 or more from it adds points every 32
	var removed := false
	if bt_points.size() >= 2:
		var dx := F32.sub(pp.x, last.x)
		var dy := F32.sub(pp.y, last.y)
		var len := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
		if len > 0.0:
			var a1 := F32.get_angle(F32.div(dx, len), F32.div(dy, len))
			var prev: Vector2 = bt_points[bt_points.size() - 2]
			var ex := F32.sub(last.x, prev.x)
			var ey := F32.sub(last.y, prev.y)
			var el := F32.sqrt32(F32.mla(F32.mul(ex, ex), ey, ey))
			var a2 := F32.get_angle(F32.div(ex, el), F32.div(ey, el)) if el > 0.0 else F32.get_angle(0.0, 0.0)
			# MathTools::AngleWithinSegment(a, centre, 1.335177): |delta| <= width + 1e-5
			var within := absf(F32.smallest_angle_delta(a1, a2)) <= F32.add(1.3351769447326660, 9.999999747378752e-06)
			if not within and not _segment_hits_obstacle(prev, out):
				bt_points.pop_back()
				sim.events.append(["RemovePoint"])
				removed = true
	if not removed:
		last = bt_points[bt_points.size() - 1]
		var dx := F32.sub(out.x, last.x)
		var dy := F32.sub(out.y, last.y)
		if 32.0 <= F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy)) and not bt_clamped:
			if not _add_subdivided_points(out):
				return
	# (d) the spline through the points and the finger; long once a point is past the hive's radius
	var pts := bt_points.duplicate()
	pts.append(out)
	bt_spline.generate(pts)
	bt_short = true
	var p0: Vector2 = bt_points[0]
	for i in range(1, bt_points.size()):
		var q: Vector2 = bt_points[i]
		var qy := F32.sub(p0.y, q.y)
		var qx := F32.sub(p0.x, q.x)
		if bt_min < F32.sqrt32(F32.mla(F32.mul(qx, qx), qy, qy)):
			bt_short = false
			break
	if not bt_short:
		bt_long_once = true


## TrailSimulator::AddSubdividedPoints: points every 32 from the last one towards p (none, and false, when
## that line crosses an obstacle).
func _add_subdivided_points(p: Vector2) -> bool:
	var last: Vector2 = bt_points[bt_points.size() - 1]
	if _segment_hits_obstacle(last, p):
		return false
	sim.events.append(["AddSubdividedPoints", [p.x, p.y]])
	var dy := F32.sub(p.y, last.y)
	var dx := F32.sub(p.x, last.x)
	var len := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
	var count := int(F32.mul(len, 0.03125))
	if len > 0.0:
		dy = F32.div(dy, len)
		dx = F32.div(dx, len)
	else:
		dx = 0.0
		dy = 0.0
	dy = F32.mul(dy, 32.0)
	dx = F32.mul(dx, 32.0)
	for i in range(1, count + 1):
		var q := Vector2(F32.mla(last.x, float(i), dx), F32.mla(last.y, float(i), dy))
		bt_points.append(q)
		sim.events.append(["AddPoint", [q.x, q.y]])
	return true


## fpLineSegment2::GetClosestPoint(p).
static func _seg_closest(a: Vector2, b: Vector2, p: Vector2) -> Vector2:
	var dx := F32.sub(b.x, a.x)
	var dy := F32.sub(b.y, a.y)
	var len := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
	var ux := F32.div(dx, len) if len > 0.0 else 0.0
	var uy := F32.div(dy, len) if len > 0.0 else 0.0
	var t := F32.mla(F32.mul(F32.sub(p.x, a.x), ux), F32.sub(p.y, a.y), uy)
	if t < 0.0:
		return a
	if len < t:
		return b
	return Vector2(F32.mla(a.x, t, ux), F32.mla(a.y, t, uy))


## fpLineSegment2::Collides(other): the segments a-b and c-d cross.
static func _seg_collides(a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> bool:
	var f3 := F32.sub(b.x, a.x)
	var f2 := F32.sub(c.x, a.x)
	var f4 := F32.sub(d.x, c.x)
	var f1 := F32.sub(a.y, c.y)
	var f7 := F32.sub(d.y, c.y)
	var den := F32.mla(F32.mul(f3, f7), F32.sub(a.y, b.y), f4)
	var u := F32.div(F32.mla(F32.mul(f1, f4), f2, f7), den)
	if not (0.0 <= u and u <= 1.0):
		return false
	var g7 := F32.sub(b.y, a.y)
	var v := F32.div(F32.mla(F32.mul(f3, f1), g7, f2), den)
	return 0.0 <= v and v <= 1.0


## fpLineSegment2::Collides(other, out) (0x3a4100) with the crossing point: a + u (b - a), u along this segment
## (a-b); null when they do not cross.
static func _seg_cross_point(a: Vector2, b: Vector2, c: Vector2, d: Vector2):
	var f3 := F32.sub(b.x, a.x)
	var f2 := F32.sub(c.x, a.x)
	var f4 := F32.sub(d.x, c.x)
	var f1 := F32.sub(a.y, c.y)
	var f7 := F32.sub(d.y, c.y)
	var den := F32.mla(F32.mul(f3, f7), F32.sub(a.y, b.y), f4)
	var u := F32.div(F32.mla(F32.mul(f1, f4), f2, f7), den)
	if not (0.0 <= u and u <= 1.0):
		return null
	var g7 := F32.sub(b.y, a.y)
	var v := F32.div(F32.mla(F32.mul(f3, f1), g7, f2), den)
	if not (0.0 <= v and v <= 1.0):
		return null
	return Vector2(F32.mla(a.x, u, f3), F32.mla(a.y, u, g7))


## The polygon's edges (k - 1, k) for k = 1 .. n - 1 (the exported polygons repeat their first point last) crossed
## by c -> d, with the crossing nearest c (strictly nearer wins: the first of equals): [edge a, edge b, point] or
## null. Polygon::GetIntersectingEdge (0x2f7b6c) returns the edge, GetEdgeIntersectionPoint (0x2f8df4) the point.
## (The polygons' placement is the identity: position 0, scale 1, no rotation.)
static func _nearest_edge_crossing(poly: Array, c: Vector2, d: Vector2):
	var best := 3.4028234663852886e38
	var found = null
	for k in range(1, poly.size()):
		var a := Vector2(poly[k - 1][0], poly[k - 1][1])
		var b := Vector2(poly[k][0], poly[k][1])
		var x = _seg_cross_point(a, b, c, d)
		if x == null:
			continue
		var dx := F32.sub(x.x, c.x)
		var dy := F32.sub(x.y, c.y)
		var dist := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
		if dist < best:
			best = dist
			found = [a, b, x]
	return found


static func _intersecting_edge(poly: Array, c: Vector2, d: Vector2):
	var e = _nearest_edge_crossing(poly, c, d)
	return null if e == null else [e[0], e[1]]


static func _first_edge_crossing(poly: Array, c: Vector2, d: Vector2):
	var e = _nearest_edge_crossing(poly, c, d)
	return null if e == null else e[2]


## Polygon::Intersects(point) (0x2f78c8): the crossing-number test, edges from point i to the one before it
## (the last for i = 0); an edge counts when the point's y is in (min, max] of its ends and its x is left of the
## point.
static func _point_in_polygon(poly: Array, p: Vector2) -> bool:
	var n := poly.size()
	var inside := false
	var j := n - 1
	for i in n:
		var xi: float = poly[i][0]
		var yi: float = poly[i][1]
		var xj: float = poly[j][0]
		var yj: float = poly[j][1]
		if (yi < p.y and p.y <= yj) or (yj < p.y and p.y <= yi):
			var t := F32.div(F32.sub(p.y, yi), F32.sub(yj, yi))
			if F32.mla(xi, F32.sub(xj, xi), t) < p.x:
				inside = not inside
		j = i
	return inside


## LineCollidesWithObstacles: the segment crosses an edge of one of the path finder's polygons.
func _segment_hits_obstacle(a: Vector2, b: Vector2) -> bool:
	for poly in sim.level.geo.pf_init.get("polygons", []):
		var n: int = poly.size()
		for i in n:
			var c := Vector2(poly[i][0], poly[i][1])
			var d := Vector2(poly[(i + 1) % n][0], poly[(i + 1) % n][1])
			if _seg_collides(a, b, c, d):
				return true
	return false
