## imf::Spline2D: a Catmull-Rom spline through a list of points, walked by arc length through a table
## (evidence C: Spline2D::Generate, InternalBuildArclenTable, GetPoint, GetTangent, ported from the machine
## code in float32, operation by operation; checked against the original's tables for the trails of the
## level 0 replay).
##
## Generate puts a phantom point before the first and after the last (2*p0 - p1, 2*pn - pn-1), evaluates
## each segment's end, and refines the table by halving a segment's parameter range while the chord
## through the midpoint is longer than the straight chord by more than the tolerance (0.01). The final
## table holds (t, length, x, y) with t scaled to [0, 1]; GetPoint and GetTangent interpolate it linearly.
class_name Spline2D
extends RefCounted

## The basis matrix (Spline2D+0x20), row-major: row 0 multiplies t^3, row 3 multiplies 1.
const M := [-0.5, 1.5, -1.5, 0.5,
	1.0, -2.5, 2.0, -0.5,
	-0.5, 0.0, 0.5, 0.0,
	0.0, 1.0, 0.0, 0.0]
const STEP := 1  # Spline2D+0x24
const TOLERANCE := 0.009999999776482582  # Spline2D::Generate(continuity) passes 0x3c23d70a

var points: Array = []  # +0x04 the input points (Vector2)
var control: Array = []  # +0x10
var table: Array = []  # +0x28 [t, length, x, y]


func generate(pts: Array) -> void:
	points = pts.duplicate()
	control.clear()
	table.clear()
	var n := points.size()
	if n < 2:
		return
	var p0: Vector2 = points[0]
	var p1: Vector2 = points[1]
	control.append(Vector2(F32.sub(F32.add(p0.x, p0.x), p1.x), F32.sub(F32.add(p0.y, p0.y), p1.y)))
	control.append_array(points)
	var pl: Vector2 = points[n - 1]
	var pk: Vector2 = points[n - 2]
	control.append(Vector2(F32.sub(F32.add(pl.x, pl.x), pk.x), F32.sub(F32.add(pl.y, pl.y), pk.y)))
	var nc := control.size()
	var segs := nc - 2 - STEP
	var tmp: Array = []
	# t = 0: row 3 of the basis, summed in the machine code's order (C2, C1, C0, C3)
	var c0: Vector2 = control[0]
	var c1: Vector2 = control[1]
	var c2: Vector2 = control[2 % nc]
	var c3: Vector2 = control[3 % nc]
	var x := F32.mul(M[14], c2.x)
	x = F32.mla(x, M[13], c1.x)
	x = F32.mla(x, M[12], c0.x)
	x = F32.mla(x, M[15], c3.x)
	var y := F32.mul(M[14], c2.y)
	y = F32.mla(y, M[13], c1.y)
	y = F32.mla(y, M[12], c0.y)
	y = F32.mla(y, M[15], c3.y)
	tmp.append([0.0, 0.0, x, y])
	# the column sums: P(1) of a segment = sum over k of (M[k] + M[4+k] + M[8+k] + M[12+k]) * C[i+k]
	var s0 := F32.add(F32.add(F32.add(M[4], M[0]), M[8]), M[12])
	var s1 := F32.add(F32.add(F32.add(M[5], M[1]), M[9]), M[13])
	var s2 := F32.add(F32.add(F32.add(M[6], M[2]), M[10]), M[14])
	var s3 := F32.add(F32.add(F32.add(M[7], M[3]), M[11]), M[15])
	var prev := 0
	var i := 0
	while i < segs:
		var t := F32.div(float(i + STEP), float(STEP))
		var a: Vector2 = control[i % nc]
		var b: Vector2 = control[(i + 1) % nc]
		var c: Vector2 = control[(i + 2) % nc]
		var d: Vector2 = control[(i + 3) % nc]
		x = F32.mul(s2, c.x)
		x = F32.mla(x, s1, b.x)
		x = F32.mla(x, s0, a.x)
		x = F32.mla(x, s3, d.x)
		y = F32.mul(s2, c.y)
		y = F32.mla(y, s1, b.y)
		y = F32.mla(y, s0, a.y)
		y = F32.mla(y, s3, d.y)
		var pe: Array = tmp[prev]
		var dx := F32.sub(x, pe[2])
		var dy := F32.sub(y, pe[3])
		var dd := F32.mla(F32.mul(dx, dx), dy, dy)
		var length := F32.add(F32.sqrt32(dd), tmp[tmp.size() - 1][1])
		tmp.append([t, length, x, y])
		prev = _refine(tmp, prev, i)
		i += STEP
	var last_t: float = tmp[tmp.size() - 1][0]
	for k in tmp.size():
		var e: Array = tmp[k]
		table.append([F32.div(e[0], last_t if k < tmp.size() - 1 else e[0]), e[1], e[2], e[3]])


## InternalBuildArclenTable(tolerance, table, lo, segment): returns the index of the segment's last entry.
func _refine(tab: Array, lo: int, seg: int) -> int:
	var hi := lo + 1
	var nc := control.size()
	var elo: Array = tab[lo]
	var ehi: Array = tab[hi]
	var tm := F32.mul(F32.add(ehi[0], elo[0]), 0.5)
	var u := F32.sub(tm, F32.div(float(seg), float(STEP)))
	var u2 := F32.mul(u, u)
	var u3 := F32.mul(u2, u)
	var k0 := F32.mla(F32.mla(F32.mla(M[12], u, M[8]), u2, M[4]), u3, M[0])
	var k1 := F32.mla(F32.mla(F32.mla(M[13], u, M[9]), u2, M[5]), u3, M[1])
	var k2 := F32.mla(F32.mla(F32.mla(M[14], u, M[10]), u2, M[6]), u3, M[2])
	var k3 := F32.mla(F32.mla(F32.mla(M[15], u, M[11]), u2, M[7]), u3, M[3])
	var a: Vector2 = control[seg]
	var b: Vector2 = control[(seg + 1) % nc]
	var c: Vector2 = control[(seg + 2) % nc]
	var d: Vector2 = control[(seg + 3) % nc]
	var px := F32.mla(F32.mla(F32.mla(F32.mul(k0, a.x), k1, b.x), k2, c.x), k3, d.x)
	var py := F32.mla(F32.mla(F32.mla(F32.mul(k0, a.y), k1, b.y), k2, c.y), k3, d.y)
	var hx: float = ehi[2]
	var hy: float = ehi[3]
	var lx: float = elo[2]
	var ly: float = elo[3]
	var e1x := F32.sub(hx, px)
	var e1y := F32.sub(hy, py)
	var d_hp := F32.sqrt32(F32.mla(F32.mul(e1x, e1x), e1y, e1y))
	var e3x := F32.sub(hx, lx)
	var e3y := F32.sub(hy, ly)
	var d_hl := F32.sqrt32(F32.mla(F32.mul(e3x, e3x), e3y, e3y))
	var e2x := F32.sub(px, lx)
	var e2y := F32.sub(py, ly)
	var d_lp := F32.sqrt32(F32.mla(F32.mul(e2x, e2x), e2y, e2y))
	var err := F32.sub(F32.add(d_hp, d_lp), d_hl)
	if not (err > TOLERANCE):
		return hi
	for k in range(hi, tab.size()):
		tab[k][1] = F32.add(err, tab[k][1])
	tab.insert(hi, [tm, F32.add(d_lp, tab[lo][1]), px, py])
	var r := _refine(tab, lo, seg)
	return _refine(tab, r, seg)


func total_length() -> float:
	return table[table.size() - 1][1] if not table.is_empty() else 0.0


## Spline2D::GetPoint(length)
func get_point(l: float) -> Vector2:
	var e0: Array = table[0]
	if not (e0[1] < l):
		return Vector2(e0[2], e0[3])
	var n := table.size()
	var last: Array = table[n - 1]
	if l >= last[1]:
		return Vector2(last[2], last[3])
	var lo := _search(l)
	var a: Array = table[lo]
	var b: Array = table[lo + 1]
	var d := F32.sub(b[1], a[1])
	if not (d > 0.0):
		return points[0]
	var u := F32.sub(l, a[1])
	var v := F32.sub(b[1], l)
	var x := F32.div(F32.mla(F32.mul(v, a[2]), u, b[2]), d)
	var y := F32.div(F32.mla(F32.mul(v, a[3]), u, b[3]), d)
	return Vector2(x, y)


## Spline2D::GetTangent(length): the direction of the table segment the length falls in, normalised.
func get_tangent(l: float) -> Vector2:
	var n := table.size()
	var dx: float
	var dy: float
	if table[0][1] == l:
		dx = F32.sub(table[1][2], table[0][2])
		dy = F32.sub(table[1][3], table[0][3])
	elif table[n - 1][1] == l:
		dx = F32.sub(table[n - 1][2], table[n - 2][2])
		dy = F32.sub(table[n - 1][3], table[n - 2][3])
	else:
		var lo := _search(l)
		dx = F32.sub(table[lo + 1][2], table[lo][2])
		dy = F32.sub(table[lo + 1][3], table[lo][3])
	if dx == 0.0 and dy == 0.0:
		return Vector2.ZERO
	var len := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
	return Vector2(F32.div(dx, len), F32.div(dy, len))


## The binary search both use: lo = 0, hi = n (or lo 0 / hi 1 when the last length is 0); the table
## counts as ascending when its first length is <= its last.
func _search(l: float) -> int:
	var n := table.size()
	var lo := 0
	var hi := n
	if table[n - 1][1] == 0.0:
		return 0
	var asc: bool = table[0][1] <= table[n - 1][1]
	while hi - lo > 1:
		var mid := (lo + hi) >> 1
		var ge: bool = l >= table[mid][1]
		if ge == asc:
			lo = mid
		else:
			hi = mid
	return lo
