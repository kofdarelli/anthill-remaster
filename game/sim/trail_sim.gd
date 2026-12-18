## imf::TrailSimulator, the simulation side: the trail being drawn (the "build trail"), finished ant trails
## (CreepTrail, Simulator+0xa0) and their registration at the hive (evidence C from the machine code; the
## splines are checked against the original's in tests/spline_check.gd).
##
## The drawing input (StartTrail from a touch, ActiveTrailInput, the trail menu) is not ported yet: the
## replay's command layer hands over the finished points (ConstructTrail) instead.
class_name TrailSim
extends RefCounted

var sim: Simulator
## TrailSimulator+4: the build trail waiting at the hive for the finger (an imf::Trail, so it holds an entity
## id); 0 = none.
var build_trail: int = 0
var creep_trails: Array = []  # Simulator+0xa0


var selected_trail := 0  # TrailSimulator+8: while a trail is selected (its menu up), no new build trail
var build_retracting := false
var build_retract_time := 0.0  # Trail+0x34
var build_drawn := 0.0


func _init(simulator: Simulator) -> void:
	sim = simulator


func get_trail(id: int) -> Dictionary:
	for t in creep_trails:
		if t.id == id:
			return t
	return {}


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
	build_trail = 0
	var h: Dictionary = sim.hive
	if not h.trails.has(kind):
		h.trails[kind] = []
	(h.trails[kind] as Array).append(t.id)
	sim.events.append(["RegisterTrail", kind, t.id])
	return t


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
	if build_trail != 0 or selected_trail != 0:
		return
	if sim.tutorial.has_flag("FreezeSimulatorInput") or sim.tutorial.has_flag("DisableNewTrail"):
		return
	if sim.hive.is_empty() or not sim.hive.alive:
		return
	build_trail = sim.new_id()
	sim.events.append(["StartTrail"])


## TrailSimulator::CancelBuildTrail: a build trail drawn at least 0.01 long retracts first (Trail+0x30); an
## undrawn one goes at once (ClearBuildTrail: into the zombie list). drawn = its last point's length, or
## a negative number for no points.
func cancel_build_trail(drawn := -1.0) -> void:
	if build_trail != 0 and drawn >= 0.009999999776482582:
		build_retracting = true
		build_retract_time = 0.0
		build_drawn = drawn
		return
	build_trail = 0
	build_retracting = false


## TrailSimulator::Update, the build trail's part: a retracting one is cleared when RetractTrail is done,
## after (0.2 + 0.7 x clamp((length - 100) / 2400, 0, 1)) seconds.
func update(dt: float) -> void:
	if build_trail == 0 or not build_retracting:
		return
	var f := F32.mul(F32.add(build_drawn, -100.0), 0.00041666667675599456)
	f = clampf(f, 0.0, 1.0)
	var dur := F32.mla(0.20000000298023224, f, 0.699999988079071)
	build_retract_time = F32.add(dt, build_retract_time)
	if dur <= build_retract_time:
		build_trail = 0
		build_retracting = false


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
	selected_trail = 0
	sim.signal_tutorial("trail_deselected")


## TrailSimulator::SelectTrail: the previous selection is cleared first.
func select_trail(id: int) -> void:
	clear_selected_trail()
	selected_trail = id
	sim.signal_tutorial("trail_selected")
