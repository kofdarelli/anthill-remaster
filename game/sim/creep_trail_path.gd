## The path ants walk along a finished trail (imf::CreepTrail::CreepTrail, evidence C, ported from its machine
## code at 0x3c1e70 and checked against the original's trails).
##
## The drawn trail is a spline through the finger's points. Ants do not walk on it but beside it: out along
## one side (8 units to the left of the direction of travel), around the far end, and back along the other
## side. The side points are taken at the drawn points' spacing (i times the first segment's length, kept
## 8 short of the end), and the turn at the far end is the second-to-last point pushed 9.6 units outward
## along the bisector of the last two segments. The ants' spline goes through those points.
class_name CreepTrailPath


const SIDE := 8.0
const END_PUSH := 9.600000381469727  # 0x3c2314


static func _norm(x: float, y: float) -> Vector2:
	var l := F32.sqrt32(F32.mla(F32.mul(x, x), y, y))
	if not (l > 0.0):
		return Vector2.ZERO
	return Vector2(F32.div(x, l), F32.div(y, l))


## The side path's points for a trail spline (the spline of the build trail the CreepTrail is made from).
static func side_points(s: Spline2D) -> Array:
	var out: Array = []
	var p: Array = s.points
	var n := p.size()
	if n <= 1:
		return out
	var total := s.total_length()
	var p0: Vector2 = p[0]
	var p1: Vector2 = p[1]
	var dx := F32.sub(p1.x, p0.x)
	var dy := F32.sub(p1.y, p0.y)
	var seg := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
	var lim := F32.sub(total, SIDE)
	for i in range(0, n - 1):
		var at := F32.mul(float(i), seg)
		if at > lim:
			at = lim
		var pt := s.get_point(at)
		var tn := s.get_tangent(at)
		out.append(Vector2(F32.mls(pt.x, tn.y, SIDE), F32.mla(pt.y, tn.x, SIDE)))
	if n > 2:
		var a: Vector2 = p[n - 2]
		var b: Vector2 = p[n - 1]
		var c: Vector2 = p[n - 3]
		var d1 := _norm(F32.sub(b.x, a.x), F32.sub(b.y, a.y))
		var d2 := _norm(F32.sub(a.x, c.x), F32.sub(a.y, c.y))
		var bis := _norm(F32.add(d2.x, d1.x), F32.add(d2.y, d1.y))
		out.append(Vector2(F32.mla(a.x, bis.x, END_PUSH), F32.mla(a.y, bis.y, END_PUSH)))
	for i in range(n - 2, -1, -1):
		var at := F32.mul(float(i), seg)
		if at > lim:
			at = lim
		var pt := s.get_point(at)
		var tn := s.get_tangent(at)
		out.append(Vector2(F32.mla(pt.x, tn.y, SIDE), F32.mls(pt.y, tn.x, SIDE)))
	return out
