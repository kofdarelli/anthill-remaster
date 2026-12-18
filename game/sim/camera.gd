## imf::Camera (decompile 110103-111444, machine code at 0x2d2008-0x2d3d58): the view onto the level, as far
## as the simulation needs it: where a touch lands in the world (World::ToWorldPosition goes through the
## inverse of the camera matrix) and the "scrolled" / "zoomed" tutorial signals. Drawing is not here.
##
## Fields, by offset in the original:
##   +0x00 bounds (the level rect, PathFinder::Init's), +0x10 screen rect (-1, -1, 481, 322)
##   +0x20 translation, +0x28 zoom origin, +0x30 zoom, +0x34 zoom base (pinch start), +0x44 mode (0 focusing,
##   1 moving to the focus, 2 free), +0x48 focus target, +0x50 focus zoom, +0x54 velocity (fling),
##   +0x64 touched this frame (no fling decay; World::Update clears it), +0x65 matrix out of date,
##   +0x68 view rect (world), +0x78 matrix (zoom; translation at +0xa8), +0xf8 its inverse.
## Every float operation is rounded to float32 as the VFP code does (vmla/vmls are not fused).
class_name GameCamera
extends RefCounted

# float32 constants of the machine code (literal pools)
const K01 := 0.10000000149011612
const K02 := 0.20000000298023224
const K07 := 0.699999988079071
const K11 := 1.100000023841858
const K22 := 2.200000047683716
const K0005 := 0.004999999888241291

var bounds := Rect2()
var screen := Rect2(-1.0, -1.0, 481.0, 322.0)
var trans := Vector2.ZERO
var origin := Vector2.ZERO
var zoom := 1.0
var zoom_base := 1.0
var mode := 2
var focus := Vector2.ZERO
var focus_zoom := 0.0
var shake := Vector2.ZERO  # +0x3c: the shake offset (drawn by Simulator._update_camera_shake)
var vel := Vector2.ZERO
var touched := false
var dirty := true
var view := Rect2()
var m_zoom := 1.0  # +0x78
var m_t := Vector2.ZERO  # +0xa8
var inv_a := 1.0  # +0xf8 (= +0x10c)
var inv_c := Vector2.ZERO  # +0x128, +0x12c


func _init(level_rect: Rect2) -> void:
	bounds = level_rect


## Camera::GetDeltaFromOrigin(o, z): the translation Construct gives for a zero position.
static func delta_from_origin(o: Vector2, z: float) -> Vector2:
	return Vector2(F32.mls(o.x, o.x, z), F32.mls(o.y, o.y, z))


static func _round_half(x: float) -> float:
	return floorf(F32.add(x, 0.5)) if x > 0.0 else ceilf(F32.sub(x, 0.5))


## Camera::UpdateTransform: rebuilds the matrix (Camera::Construct), its inverse and the view rect, when out
## of date. The general 4x4 inverse reduces to these operations for a scale-and-translate matrix (the zero
## terms add or subtract exact zeros).
func update_transform() -> void:
	if not dirty:
		return
	dirty = false
	var p := Vector2(F32.add(shake.x, trans.x), F32.add(shake.y, trans.y))
	var tx := F32.mls(F32.sub(origin.x, p.x), origin.x, zoom)
	var ty := F32.mls(F32.sub(origin.y, p.y), origin.y, zoom)
	if vel.x == 0.0 and vel.y == 0.0 and mode == 2:
		tx = _round_half(tx)
		ty = _round_half(ty)
	m_zoom = zoom
	m_t = Vector2(tx, ty)
	var inv_det := F32.div(1.0, F32.mul(zoom, zoom))
	inv_a = F32.mul(inv_det, zoom)
	inv_c = Vector2(F32.mul(inv_det, -F32.mul(tx, zoom)), F32.mul(inv_det, -F32.mul(ty, zoom)))
	var vx := F32.mla(inv_c.x, inv_a, screen.position.x)
	var vy := F32.mla(inv_c.y, inv_a, screen.position.y)
	view = Rect2(vx, vy, F32.mul(inv_a, screen.size.x), F32.mul(inv_a, screen.size.y))


## World::ToWorldPosition: screen point -> world point, with the matrix as of the last update_transform().
func to_world(s: Vector2) -> Vector2:
	return Vector2(F32.mla(inv_c.x, s.x, inv_a), F32.mla(inv_c.y, s.y, inv_a))


## World::ToScreenPosition.
func to_screen(w: Vector2) -> Vector2:
	return Vector2(F32.mla(m_t.x, w.x, m_zoom), F32.mla(m_t.y, w.y, m_zoom))


## Camera::SetTranslation: kept inside the level (unless moving to a focus, mode 1); hitting an edge stops
## the fling in that direction. Margins 0.1 (0.2 at the top) as in the machine code.
func set_translation(t: Vector2) -> void:
	trans = t
	if mode != 1:
		var d := delta_from_origin(origin, zoom)
		var ndx := -d.x
		var ndy := -d.y
		var tx := trans.x
		var ty := trans.y
		if F32.mul(zoom, bounds.position.x) > F32.add(F32.add(screen.position.x, tx), ndx):
			tx = F32.sub(F32.add(F32.sub(F32.mul(zoom, bounds.position.x), screen.position.x), K01), ndx)
			if vel.x < 0.0:
				vel.x = 0.0
		if F32.mul(zoom, bounds.position.y) > F32.add(F32.add(screen.position.y, ty), ndy):
			ty = F32.add(F32.sub(F32.sub(K02, screen.position.y), ndy), F32.mul(zoom, bounds.position.y))
			if vel.y < 0.0:
				vel.y = 0.0
		var right := F32.mul(zoom, F32.add(bounds.size.x, bounds.position.x))
		if right < F32.add(F32.add(F32.add(screen.position.x, tx), screen.size.x), ndx):
			tx = F32.sub(F32.sub(F32.sub(F32.sub(right, ndx), screen.size.x), screen.position.x), K01)
			if vel.x > 0.0:
				vel.x = 0.0
		var bottom := F32.mul(zoom, F32.add(bounds.size.y, bounds.position.y))
		if bottom < F32.add(F32.add(F32.add(screen.position.y, ty), screen.size.y), ndy):
			ty = F32.sub(F32.sub(F32.sub(F32.sub(bottom, ndy), screen.size.y), screen.position.y), K01)
			if vel.y > 0.0:
				vel.y = 0.0
		trans = Vector2(tx, ty)
	dirty = true


## Camera::ApplyTranslationDelta: move, and fling on with 0.7 of the move.
func apply_translation_delta(d: Vector2) -> void:
	set_translation(Vector2(F32.add(d.x, trans.x), F32.add(d.y, trans.y)))
	vel = Vector2(F32.mul(d.x, K07), F32.mul(d.y, K07))


## Camera::SetZoom: 0.5 to 1, then the translation is kept inside again.
func set_zoom(z: float) -> void:
	dirty = true
	if z < 0.5:
		z = 0.5
	zoom = z if z <= 1.0 else 1.0
	set_translation(trans)


func apply_zoom_delta(ratio: float) -> void:
	set_zoom(F32.mul(ratio, zoom_base))


func reset_zoom_base() -> void:
	zoom_base = m_zoom


func clear() -> void:
	touched = false
	vel = Vector2.ZERO


## Camera::ChangeZoomOrigin: the translation is corrected so the view stays put.
func change_zoom_origin(o: Vector2) -> void:
	var d1 := delta_from_origin(origin, zoom)
	trans = Vector2(F32.sub(trans.x, d1.x), F32.sub(trans.y, d1.y))
	var d2 := delta_from_origin(o, zoom)
	trans = Vector2(F32.add(trans.x, d2.x), F32.add(trans.y, d2.y))
	origin = o


## Camera::SetFocusTarget(pos, zoom): glide there (Update); a negative zoom keeps the current one.
func set_focus_target(pos: Vector2, z: float) -> void:
	clear()
	mode = 0
	if z < 0.0:
		z = zoom
	focus = pos
	if z < 0.5:
		z = 0.5
	if z > 1.0:
		z = 1.0
	focus_zoom = z
	var c := Vector2(240.0, 160.0)  # Globals::GetScreenCenter
	change_zoom_origin(Vector2(F32.add(c.x, trans.x), F32.add(c.y, trans.y)))


## Camera::SetCenterAt.
func set_center_at(p: Vector2) -> void:
	update_transform()
	set_translation(Vector2(F32.sub(F32.mls(p.x, view.size.x, 0.5), screen.position.x),
			F32.sub(F32.mls(p.y, view.size.y, 0.5), screen.position.y)))


## Camera::Update(dt): free mode (2) lets a fling run out (x 1 - 8.5 dt a frame, stopped under 0.5); focus
## modes zoom to the focus zoom first, then move to the focus point.
func update(dt: float, new_shake = null) -> void:
	if mode == 2:
		if not touched and (vel.x != 0.0 or vel.y != 0.0):
			var f := F32.mls(1.0, dt, 8.5)
			if not (f >= 0.0):
				f = 0.0
			if f > 1.0:
				f = 1.0
			vel = Vector2(F32.mul(f, vel.x), F32.mul(f, vel.y))
			if absf(vel.x) < 0.5:
				vel.x = 0.0
			if absf(vel.y) < 0.5:
				vel.y = 0.0
			set_translation(Vector2(F32.add(vel.x, trans.x), F32.add(vel.y, trans.y)))
	else:
		var dz := F32.sub(focus_zoom, zoom)
		var adz := absf(dz)
		var s9 := F32.add(adz, adz)
		var s13 := F32.sub(1.0, s9)
		s13 = F32.sub(F32.mul(s9, s13), s13)
		var step := F32.mul(F32.add(F32.mla(K22, s13, K22), K02), dt)
		var fx := F32.mls(F32.sub(focus.x, view.position.x), view.size.x, 0.5)
		var fy := F32.mls(F32.sub(focus.y, view.position.y), view.size.y, 0.5)
		var dist := F32.sqrt32(F32.mla(F32.mul(fx, fx), fy, fy))
		if F32.mul(step, K11) < adz:
			if dz < 0.0:
				step = -step
			elif dz == 0.0:
				step = 0.0
			zoom = F32.add(step, zoom)
			dirty = true
			update_transform()
			set_translation(Vector2(F32.add(0.0, trans.x), F32.add(0.0, trans.y)))
		else:
			mode = 1
			var k := F32.mul(dist, K0005)
			if k < 0.0:
				k = 0.0
			if k > 1.0:
				k = 1.0
			var s11 := F32.sub(1.0, k)
			s11 = F32.sub(F32.mul(k, s11), s11)
			var speed := F32.mul(F32.add(F32.mla(600.0, s11, 600.0), 20.0), dt)
			zoom = focus_zoom
			if F32.mul(speed, 1.5) > dist:
				mode = 2
			else:
				var mx := F32.mul(speed, F32.div(fx, dist))
				var my := F32.mul(speed, F32.div(fy, dist))
				dirty = true
				update_transform()
				set_translation(Vector2(F32.add(mx, trans.x), F32.add(my, trans.y)))
	if new_shake != null:
		shake = new_shake
		dirty = true
	update_transform()


## The oracle log's "cam" fields this port keeps (tools/oracle/replay_play.py --input).
func snapshot() -> Array:
	return [trans.x, trans.y, origin.x, origin.y, zoom, zoom_base, mode, vel.x, vel.y]
