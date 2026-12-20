## Smooth motion: what makes the 60-updates-a-second game move evenly on a 144 Hz monitor.
##
## The simulation steps 60 times a second, and each step gives one draw list. A monitor that refreshes faster than
## that shows the same list two or three times in a row, unevenly (144 / 60 = 2.4): camera scrolls and moving units
## judder. So the Painter keeps the last two lists and, on every rendered frame, paints them blended by how far the
## next update is (Engine.get_physics_interpolation_fraction()): the picture runs one update behind and every frame
## stands a little further on the way from the previous list to the current one. Only the painting changes; the
## simulation, the input and the lists themselves (what the oracle checks compare and record) stay as they are.
## The same idea as 9 Heroes' Smooth (a node glides from its old place to its new one, a long jump is snapped),
## here on draw lists instead of nodes.
##
## What is blended: the camera (zoom and translation: the world's views, the parallax layers and the air groups'
## perspective are made again for the blended camera from Visualizer.camera_views), and every quad, health bar and
## trail dot that has a partner in the previous list. A partner is found by a stable identity (Visualizer.build's
## "keys": the entity id and the quad's place in its sprite; for the menus' and the toolbar's quads a key made from
## the batch, the texture and the source rectangle). Never blended, drawn where they are: a quad with no partner (a
## new object), one whose sprite frame changed (another texture or source rectangle: it follows its owner's other
## quads instead when it has them), one that jumped farther than FAR, or turned more than LINEAR; and everything
## when the list's source changed (a level began or restarted, a menu came) or `snap` says so.
class_name Smoother
extends RefCounted

const FAR := 24.0  # a quad that moves farther than this (world or screen units) in one update jumped: not blended
const LINEAR := 0.4  # nor one whose 2 x 2 part changed more than this (a turn of about 23 degrees, a big rescale)
const CAM_FAR := 80.0  # the camera: a longer move in one update (a cut to a new place) is not blended
const CAM_ZOOM := 1.3  # nor a zoom of more than this ratio
const KEY_GENERIC := 7 << 56

## Per op of `cur`: 0 nothing, 1 the world view, 2 view2, 3 the air groups' perspective, 4 the parallax view
var ck := PackedByteArray()
## Per op of `cur`: null, or what blends it. A quad: [previous Transform2D, current Transform2D, previous z, current z];
## a prect: the previous rect.
var bl: Array = []
var cam_blend := false
var cam_from: Array = []  # [zoom, translation]
var cam_to: Array = []
var cur: Dictionary = {}

var _prev: Dictionary = {}
var _index := {}  # key -> op index in cur
var _prev_index := {}


## Forget the previous list: the next one is drawn as it is.
func reset() -> void:
	_prev = {}
	_prev_index = {}
	_index = {}
	cur = {}
	cam_blend = false
	bl = []
	ck = PackedByteArray()


## A new list from the simulation (one per update). snap: it does not continue the previous one.
func push(list: Dictionary, snap: bool) -> void:
	_prev = cur
	_prev_index = _index
	cur = list
	_index = {}
	var ops: Array = list.ops
	var n := ops.size()
	ck = PackedByteArray()
	ck.resize(n)
	bl = []
	bl.resize(n)
	cam_blend = false
	var keys: Dictionary = list.get("keys", {})
	var cam: Variant = list.get("cam")
	var cv := {}
	if cam != null:
		cv = Visualizer.camera_views(cam[0], cam[1])
	var have_prev := not snap and not _prev.is_empty() and _prev.has("ops")
	var pops: Array = _prev.get("ops", [])
	var pkeys: Dictionary = _prev.get("keys", {})
	if have_prev and cam != null and _prev.has("cam"):
		var pc: Array = _prev.cam
		var z0: float = pc[0]
		var z1: float = cam[0]
		if absf(z1 - z0) > 0.0 or pc[1] != cam[1]:
			var r := z1 / z0 if z0 > 0.0 else 1.0
			if (pc[1] - cam[1]).length() <= CAM_FAR and r <= CAM_ZOOM and r >= 1.0 / CAM_ZOOM:
				cam_blend = true
				cam_from = pc
				cam_to = cam
	var who := ""
	var gcount := {}
	var last_view: Array = []
	var last_kind := 0
	var changed: Array = []  # [op index, prev op index, key]: same owner, another sprite frame
	var owner_delta := {}  # owner key -> how far a quad of it moved
	for i in n:
		var o: Array = ops[i]
		var kind: String = o[0]
		if kind == "begin":
			who = String(o[4]) if o.size() > 4 else ""
			continue
		if kind == "quad":
			var v: Array = o[8]
			if not cv.is_empty():
				if is_same(v, last_view):
					ck[i] = last_kind
				else:
					last_view = v
					last_kind = 0
					if v == cv.view2:
						last_kind = 2
					elif absf(float(v[11]) + 1.0) < 1e-6 and v == cv.persp:
						last_kind = 3
					ck[i] = last_kind
			var key := -1
			if keys.has(i):
				key = int(keys[i])
			elif ck[i] == 0 and not who.begins_with("World::Draw") and not who.begins_with("Visualizer::") \
					and not String(o[2]).begins_with("Fonts/"):
				var h := (who + "|" + String(o[2]) + "|" + str(o[4])).hash()
				var c: int = gcount.get(h, 0)
				gcount[h] = c + 1
				key = KEY_GENERIC | ((h & 0xFFFFFFFF) << 16) | mini(c, 65535)
			if key < 0:
				continue
			_index[key] = i
			if not have_prev:
				continue
			var pi: int = _prev_index.get(key, -1)
			if pi < 0:
				continue
			var po: Array = pops[pi]
			if po[0] != "quad":
				continue
			if po[2] != o[2] or po[4] != o[4] or po[5] != o[5]:
				if keys.has(i):
					changed.append([i, pi, key])
				continue
			var cx := Painter.xf(o[7])
			var px := Painter.xf(po[7])
			var z0: float = po[7][14]
			var z1: float = o[7][14]
			var d: Variant = _blendable(px, cx)
			if d == null:
				continue
			if keys.has(i):
				owner_delta[key >> 9] = d
			if d != Vector2.ZERO or z0 != z1:
				bl[i] = [px, cx, z0, z1]
		elif kind == "prect":
			if not keys.has(i):
				continue
			var key := int(keys[i])
			_index[key] = i
			if not have_prev:
				continue
			var pi: int = _prev_index.get(key, -1)
			if pi < 0 or pops[pi][0] != "prect":
				continue
			var a: Array = pops[pi][1]
			var b: Array = o[1]
			if absf(a[0] - b[0]) > FAR or absf(a[1] - b[1]) > FAR:
				continue
			if a != b:
				bl[i] = a
		elif kind == "pbegin":
			if not cv.is_empty() and o[2] == cv.view:
				ck[i] = 1
		elif kind == "fill":
			if not cv.is_empty() and o[7] == cv.view:
				ck[i] = 1
		elif kind == "static":
			if not cv.is_empty():
				if o[3] == cv.view:
					ck[i] = 1
				elif o[3] == cv.par:
					ck[i] = 4
	# a part whose sprite frame changed moves with the rest of its owner
	for c in changed:
		var i: int = c[0]
		var d: Variant = owner_delta.get(int(c[2]) >> 9)
		if d == null or d == Vector2.ZERO:
			continue
		var cx := Painter.xf(ops[i][7])
		var z: float = ops[i][7][14]
		bl[i] = [Transform2D(cx.x, cx.y, cx.origin - d), cx, z, z]


## The move from px to cx as a Vector2 when it can be blended, else null.
static func _blendable(px: Transform2D, cx: Transform2D) -> Variant:
	var d := cx.origin - px.origin
	if d.length() > FAR:
		return null
	if (cx.x - px.x).length() > LINEAR or (cx.y - px.y).length() > LINEAR:
		return null
	return d


## The camera's matrices for this frame, `f` of the way from the previous update's camera to the current one; empty when
## the camera is drawn as the list has it. Keys: 1 view, 2 view2, 3 persp, 4 par (the ck values).
func camera_at(f: float) -> Dictionary:
	if not cam_blend:
		return {}
	var z := lerpf(cam_from[0], cam_to[0], f)
	var t: Vector2 = (cam_from[1] as Vector2).lerp(cam_to[1], f)
	var cv := Visualizer.camera_views(z, t)
	return {1: cv.view, 2: cv.view2, 3: cv.persp, 4: cv.par, "z": z, "t": t}


static func blend_xf(b: Array, f: float) -> Transform2D:
	var a: Transform2D = b[0]
	var c: Transform2D = b[1]
	return Transform2D(a.x.lerp(c.x, f), a.y.lerp(c.y, f), a.origin.lerp(c.origin, f))
