## A sprite scene file (.bin: Sprites/ingame.bin, Levels/levels.bin, Menus/*.bin) read the way
## imf::SpriteSet::Create reads it (source: the decompile of SpriteSet::Create 0x326ddc, ReadTransform 0x3254cc;
## the same reading in Python: tools/scene.py).
##
## File: a flag byte (1 = compact: one string per node), then nodes `string\0 u16-count children...` in depth-first
## order. imf::BinXmlReader's cursor walks them in that order, so a value's meaning is its place:
##   node 0: SpriteSet <xmlattr> xmlns:xsi, xmlns:xsd, Width, Height, FrameRate
##   every other top-level node: a SpriteDefinition
##     <xmlattr>  Id, Name, LinkageName, OffsetX, OffsetY, FrameCount, Duration, Width, Height
##     Instances  per child: <xmlattr> InstanceName, DefinitionName, Depth, X, Y, Rotation, ScaleX, ScaleY,
##                StartFrame, EndFrame, Red, Green, Blue, Alpha, Visible; then one child per key transform
##     Labels     per child: Key (frame), Value (name)
##     Sounds     (empty in these files)
##     Shapes     per child: <xmlattr>{Type}, Data (floats), Name, Transforms (key transforms)
##   key transform (ReadTransform): StartFrame, EndFrame, Position{X, Y}, Scale{X, Y}, Rotation, Red, Green,
##   Blue, Alpha, Visible.
## Positions (instance X/Y, key Position) are divided by the content scale (2) when read; strtod then float.
## A key's position is added to its instance's base position (the menu intro keys move the content from its
## base by 0..150); one key per frame range.
class_name SceneFile
extends RefCounted

const CONTENT_SCALE := 2.0

var width := 0
var height := 0
var fps := 0
var defs := {}  # name -> definition Dictionary (see _definition)
## Menus/*.bin keep each bitmap symbol in its own picture beside the scene (Menus/menus_$sym_537.png, the .webp
## beside it holding the pixels): "Menus/menus_"; empty for the scenes whose symbols are frames of sheets (Atlas).
var loose_prefix := ""
var _loose := {}

var _d: PackedByteArray
var _p := 0


static var _cache := {}


## The scene file at assets_original/apk/assets/<rel> (read once per run).
static func open(rel: String) -> SceneFile:
	if _cache.has(rel):
		return _cache[rel]
	var root := GameRoot.path()
	var bytes := FileAccess.get_file_as_bytes(root.path_join("assets_original/apk/assets").path_join(rel))
	if bytes.is_empty():
		push_error("no scene file " + rel)
		return null
	var s := SceneFile.new()
	s._parse(bytes)
	if rel.begins_with("Menus/"):
		s.loose_prefix = rel.get_basename() + "_"
	_cache[rel] = s
	return s


## [picture path, Rect2 content units] of a bitmap symbol: a frame of a sheet (Atlas), or for Menus/*.bin the whole
## loose picture (oracle: menus_$sym_537.png has the source rect 0, 0, 295, 78 = its pixels / 2).
func bitmap(sym: String) -> Array:
	if loose_prefix == "":
		return Atlas.frame(sym)
	if not _loose.has(sym):
		var path := loose_prefix + sym + ".png"
		var t := Atlas.texture(path)
		_loose[sym] = [path, Rect2(0, 0, t.get_width() / 2, t.get_height() / 2)] if t != null else []  # whole units (385 px -> 192)
	return _loose[sym]


func _str() -> String:
	var e := _p
	while _d[e] != 0:
		e += 1
	var s := _d.slice(_p, e).get_string_from_utf8()
	_p = e + 1
	return s


## One node: [value, child count]; children follow.
func _node() -> Array:
	var v := _str()
	var n := _d[_p] | (_d[_p + 1] << 8)
	_p += 2
	return [v, n]


func _skip_tree(n: int) -> void:
	for i in n:
		var c: Array = _node()
		_skip_tree(c[1])


func _values(n: int) -> PackedStringArray:
	var out := PackedStringArray()
	for i in n:
		var c: Array = _node()
		out.append(c[0])
		_skip_tree(c[1])
	return out


static func _f(s: String) -> float:
	return F32.r(s.to_float())


func _transform() -> Dictionary:
	var t: Array = _node()  # the transform node: 10 children
	var v0: Array = _node()
	var v1: Array = _node()
	var pos: PackedStringArray = _values(_node()[1])
	var sc: PackedStringArray = _values(_node()[1])
	var rest := _values(t[1] - 4)
	return {"start": int(v0[0]), "end": int(v1[0]), "x": F32.div(_f(pos[0]), CONTENT_SCALE),
		"y": F32.div(_f(pos[1]), CONTENT_SCALE), "sx": _f(sc[0]), "sy": _f(sc[1]), "rot": _f(rest[0]),
		"rgba": [_f(rest[1]), _f(rest[2]), _f(rest[3]), _f(rest[4])], "visible": rest[5] == "true"}


func _parse(bytes: PackedByteArray) -> void:
	_d = bytes
	_p = 1
	var root: Array = _node()
	var head := _values(_node()[1])
	width = int(head[2])
	height = int(head[3])
	fps = int(head[4])
	for k in root[1] - 1:
		var d := _definition()
		defs[d.name] = d
	_d = PackedByteArray()


func _definition() -> Dictionary:
	var node: Array = _node()
	var a := _values(_node()[1])
	var d := {"id": int(a[0]), "name": a[1], "linkage": a[2], "ox": _f(a[3]), "oy": _f(a[4]), "frames": int(a[5]),
		"duration": _f(a[6]), "w": _f(a[7]), "h": _f(a[8]), "instances": [], "labels": {}, "shapes": []}
	var n_inst: int = _node()[1]
	for i in n_inst:
		var inst: Array = _node()
		var v := _values(_node()[1])
		var keys := []
		for k in inst[1] - 1:
			keys.append(_transform())
		d.instances.append({"name": v[0], "def": v[1], "depth": _f(v[2]), "x": F32.div(_f(v[3]), CONTENT_SCALE),
			"y": F32.div(_f(v[4]), CONTENT_SCALE), "rot": _f(v[5]), "sx": _f(v[6]), "sy": _f(v[7]),
			"start": int(v[8]), "end": int(v[9]), "rgba": [_f(v[10]), _f(v[11]), _f(v[12]), _f(v[13])],
			"visible": v[14] == "true", "keys": keys})
	var n_lab: int = _node()[1]
	for i in n_lab:
		var lab: Array = _node()
		var kv := _values(lab[1])
		d.labels[int(kv[0])] = kv[1]
	_skip_tree(_node()[1])  # Sounds
	var n_sh: int = _node()[1]
	for i in n_sh:
		var sh: Array = _node()
		var ty: PackedStringArray = _values(_node()[1])
		var data := PackedFloat32Array()
		for s in _values(_node()[1]):
			data.append(F32.div(_f(s), CONTENT_SCALE))
		var nm: String = _node()[0]
		var keys := []
		var tn: Array = _node()
		for k in tn[1]:
			keys.append(_transform())
		d.shapes.append({"type": ty[0], "data": data, "name": nm, "keys": keys})
	for k in node[1] - 5:
		_skip_tree(_node()[1])
	return d


## The frame of a label in a definition (-1 if none).
func label_frame(def_name: String, label: String) -> int:
	var labels: Dictionary = defs[def_name].labels
	for f in labels:
		if labels[f] == label:
			return f
	return -1


## The key transform of an instance (or shape) at a frame: the last key whose range starts at or before it.
static func key_at(keys: Array, frame: int) -> Dictionary:
	var best: Dictionary = keys[0] if keys.size() > 0 else {}
	for k in keys:
		if k.start <= frame:
			best = k
	return best


## The polygon named `shape` of a definition, its points through the shape's key transform (frame 0), relative to
## the sprite's origin: key position + rotation x scale x point (SpriteTools::GetUntransformedPolygon).
func shape_points(def_name: String, shape: String, frame := 0) -> Array:
	# the shapes never change: each is worked out once (callers read the array, never change it)
	var ck := "%s|%s|%d" % [def_name, shape, frame]
	var c: Variant = _shape_cache.get(ck)
	if c == null:
		c = _shape_points(def_name, shape, frame)
		_shape_cache[ck] = c
	return c


var _shape_cache := {}
var _orders := {}
var _active := {}
var _inst_states := {}


## An instance at a frame, as [its key is visible, its local Transform2D (the instance's own position), its colour
## factor]: what a walk of a tree needs of the instance when no code has moved or tinted its clock. Worked out once.
func inst_state(def_name: String, frame: int, idx: int) -> Array:
	var per: Array = _inst_states.get(def_name, [])
	if per.is_empty():
		per.resize(defs[def_name].instances.size())
		for i in per.size():
			per[i] = {}
		_inst_states[def_name] = per
	var st: Variant = per[idx].get(frame)
	if st == null:
		var inst: Dictionary = defs[def_name].instances[idx]
		var k := key_at(inst.keys, frame)
		var pos := Vector2(inst.x, inst.y) + Vector2(k.get("x", 0.0), k.get("y", 0.0))
		var sc := Vector2(inst.sx * k.get("sx", 1.0), inst.sy * k.get("sy", 1.0))
		var rgba: Array = inst.rgba
		var kc: Array = k.get("rgba", [1.0, 1.0, 1.0, 1.0])
		st = [bool(k.get("visible", true)), Transform2D(inst.rot + k.get("rot", 0.0), sc, 0.0, pos),
			Color(rgba[0] * kc[0], rgba[1] * kc[1], rgba[2] * kc[2], rgba[3] * kc[3])]
		per[idx][frame] = st
	return st


## The instances of a definition that are drawn at `frame`: in their frame range, not hidden (with `need_visible`) and
## whose key at that frame is visible; in drawing order, each as [index, its local Transform2D, its colour factor,
## whether its name starts with "label_"]. SpriteDraw's walks go through these. All of it depends on the definition and
## the frame only, so it is worked out once (a sprite with hundreds of instances is mostly instances that are not
## there at the moment, and the rest keep their key transforms from frame to frame); callers read it only.
func active_at(def_name: String, frame: int, need_visible: bool) -> Array:
	var ck := def_name + ("|v|" if need_visible else "|a|") + str(frame)
	var a: Variant = _active.get(ck)
	if a == null:
		a = []
		var insts: Array = defs[def_name].instances
		for idx in draw_order(def_name):
			var inst: Dictionary = insts[idx]
			if frame < inst.start or frame > inst.end or (need_visible and not inst.visible):
				continue
			var k := key_at(inst.keys, frame)
			if not k.get("visible", true):
				continue
			var pos := Vector2(inst.x + k.get("x", 0.0), inst.y + k.get("y", 0.0))
			var rot: float = inst.rot + k.get("rot", 0.0)
			var sc := Vector2(inst.sx * k.get("sx", 1.0), inst.sy * k.get("sy", 1.0))
			var rgba: Array = inst.rgba
			var kc: Array = k.get("rgba", [1.0, 1.0, 1.0, 1.0])
			a.append([idx, Transform2D(rot, sc, 0.0, pos), Color(rgba[0] * kc[0], rgba[1] * kc[1], rgba[2] * kc[2], rgba[3] * kc[3]),
				String(inst.name).begins_with("label_")])
		_active[ck] = a
	return a


## The indices of a definition's instances in the order they are drawn (by depth; SpriteDraw's walks). The order of a
## definition never changes, so it is sorted once (callers read the array only).
func draw_order(def_name: String) -> Array:
	var o: Variant = _orders.get(def_name)
	if o == null:
		var insts: Array = defs[def_name].instances
		o = range(insts.size())
		o.sort_custom(func(a, b): return insts[a].depth < insts[b].depth)
		_orders[def_name] = o
	return o


func _shape_points(def_name: String, shape: String, frame: int) -> Array:
	for sh in defs[def_name].shapes:
		if sh.name != shape:
			continue
		var k := key_at(sh.keys, frame)
		var out := []
		var data: PackedFloat32Array = sh.data
		for i in range(0, data.size() - 1, 2):
			out.append(apply(k, Vector2(data[i], data[i + 1])))
		return out
	return []


## A transform (rot, sx, sy, x, y) applied to a point: (x, y) + R(rot) (sx px, sy py), in float32.
static func apply(t: Dictionary, p: Vector2) -> Vector2:
	var px := F32.mul(t.get("sx", 1.0), p.x)
	var py := F32.mul(t.get("sy", 1.0), p.y)
	var rot: float = t.get("rot", 0.0)
	if rot == 0.0:
		return Vector2(F32.add(t.x, px), F32.add(t.y, py))
	var c := F32.cosf(rot)
	var s := F32.sinf(rot)
	return Vector2(F32.add(t.x, F32.sub(F32.mul(c, px), F32.mul(s, py))), F32.add(t.y, F32.add(F32.mul(s, px), F32.mul(c, py))))
