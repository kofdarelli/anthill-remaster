## Flattens a sprite of a scene file into textured quads, as imf::SpriteVisualizer::DrawSprite walks a Sprite tree
## (0x31f7e0): at the parent's current frame, each child whose frame range holds it is drawn, children of negative
## depth before the sprite's own bitmap and the others after it; a bitmap symbol (`$sym_N[...]`, a frame of a
## sheet) is one quad whose top-left corner is the symbol's offset (OffsetX/Y / 2).
## A child's transform is its base (instance X/Y, Rotation, ScaleX/Y) with its key at that frame: the key's
## position is added, its rotation added, its scale multiplied (the menu intro keys move a base by 0..150).
## Nested clips: one with frame labels is a state the code picks (a button's idle / active / disabled): it stays on
## the label `ctl` names for that instance (default: frame 0); one without labels plays on its own clock:
## frame = (age in frames) mod FrameCount. Instances named label_* are the places where code draws text or the
## tutorial arrows: skipped unless `ctl` names them. `ctl` keys: an instance name, or its path from the
## flattened sprite ("button_soldier/label_arrow"), which wins; "@depth" (menus): a bitmap's quad gets its instance's
## depth as model z (the oracle's menu quads: z 1, a closeup's 3).
## A quad is [texture path, Rect2 source (content units), origin Vector2, Transform2D model, Color].
class_name SpriteDraw
extends RefCounted


## An instance's path from the flattened sprite: only `ctl` looks at it (its keys are names or paths), so with no ctl
## it is not made.
static func _path(inst: Dictionary, path: String, ctl: Dictionary) -> String:
	if ctl.is_empty():
		return ""
	return inst.name if path == "" else path + "/" + inst.name


static func is_bitmap(name: String) -> bool:
	return name.begins_with("$sym_")


static func flatten(s: SceneFile, def_name: String, frame: int, xf: Transform2D, color: Color, age: int, out: Array, ctl := {}, path := "") -> void:
	var d: Dictionary = s.defs.get(def_name, {})
	if d.is_empty():
		return
	if is_bitmap(def_name):
		var fr := s.bitmap(def_name)
		if not fr.is_empty():
			out.append([fr[0], fr[1], Vector2(-d.ox / 2, -d.oy / 2), xf, color])
		return
	for e in s.active_at(def_name, frame, true):
		var inst: Dictionary = d.instances[e[0]]
		var ipath := _path(inst, path, ctl)
		var want: Variant = ctl.get(ipath, ctl.get(inst.name, null)) if not ctl.is_empty() else null
		if want is bool and not want:
			continue
		if want == null and e[3]:
			continue
		var local: Transform2D = e[1]
		var c := color * (e[2] as Color)
		var child: Dictionary = s.defs.get(inst.def, {})
		var cf := 0
		if want is String:
			cf = label_range(s, inst.def, want).x
		elif want is int:
			cf = want
		elif not child.is_empty() and child.frames > 1 and child.labels.is_empty():
			cf = age % int(child.frames)
		var n0 := out.size()
		flatten(s, inst.def, cf, xf * local, c, age, out, ctl, ipath)
		if ctl.has("@depth") and is_bitmap(inst.def) and out.size() > n0:
			_mark(out[n0], inst, ipath, ctl)


## As flatten, with every node's frame from its clock (SpriteClock, the original's per-node Sprite clocks):
## node.frame picks the children shown and their key transforms, each child drawn at its own clock's frame.
static func flatten_clock(s: SceneFile, node: SpriteClock, xf: Transform2D, color: Color, out: Array, ctl := {}, path := "") -> void:
	var info := node.info
	if info == null or not is_same(info.s, s):
		info = SpriteClock.info_for(s, node.def_name)
	if info.def.is_empty():
		return
	if info.bitmap:
		if not info.fr.is_empty():
			out.append([info.fr[0], info.fr[1], info.origin, xf, color])
		return
	var acts := info.active(node.frame, true)
	if ctl.is_empty():
		# (no ctl: no paths, no names looked at; the label_ instances are skipped)
		var kids := node.kids
		for e in acts:
			if e[3]:
				continue
			flatten_clock(s, kids[e[0]], xf * (e[1] as Transform2D), color * (e[2] as Color), out, ctl, "")
		return
	var insts := info.insts
	for e in acts:
		var idx: int = e[0]
		var inst: Dictionary = insts[idx]
		var ipath := _path(inst, path, ctl)
		var want: Variant = ctl.get(ipath, ctl.get(inst.name, null))
		if want is bool and not want:
			continue
		if want == null and e[3]:
			continue
		var c := color * (e[2] as Color)
		var n0 := out.size()
		var kid: SpriteClock = node.kids[idx]
		flatten_clock(s, kid, xf * (e[1] as Transform2D), c, out, ctl, ipath)
		if ctl.has("@depth") and is_bitmap(inst.def) and out.size() > n0:
			_mark(out[n0], inst, ipath, ctl)


## As flatten_clock for a menu's live tree (GameMenu): a node is drawn when its own visible flag (Sprite+0x5c, set by
## the menu items' SpriteSetVisible) is up and its parent's frame is in its range; text fields (label_*) are drawn
## like any node (those without bitmaps draw nothing). ctl: a bool for an instance name or path overrides the
## visible flag; "@depth" / "@items" as in flatten.
## snap (GameMenu.draw_cached): when given, [nodes, kids] get what the walk depends on: each sprite node's frame
## ([node, frame, ...]) and each child it looks at ([kid, visible, pos, rot, scale, tint, ...]).
static func flatten_live(s: SceneFile, node: SpriteClock, xf: Transform2D, color: Color, out: Array, ctl := {}, path := "", snap: Variant = null) -> void:
	var def_name := node.def_name
	var info := node.info
	if info == null or not is_same(info.s, s):
		info = SpriteClock.info_for(s, def_name)
	if info.def.is_empty():
		return
	if info.bitmap:
		if not info.fr.is_empty():
			out.append([info.fr[0], info.fr[1], info.origin, xf, color])
		return
	var frame := node.frame
	var insts := info.insts
	if snap != null:
		snap[0].append_array([node, frame])
	for e in info.active(frame, false):
		var idx: int = e[0]
		var inst: Dictionary = insts[idx]
		var kid: SpriteClock = node.kids[idx]
		var ipath := _path(inst, path, ctl)
		var want: Variant = ctl.get(ipath, ctl.get(inst.name, null))
		if want is bool:
			if not want:
				continue
		else:
			if snap != null:
				snap[1].append_array([kid, kid.visible, kid.pos, kid.rot, kid.scale, kid.tint])
			if not kid.visible:
				continue
		var local: Transform2D
		var c: Color
		if kid.pos == null and kid.rot == null and kid.scale == null and kid.tint == null:
			var st: Array = s.inst_state(def_name, frame, idx)  # nothing moved or tinted it: its own transform and colour
			local = st[1]
			c = color * (st[2] as Color)
		else:
			var k := SceneFile.key_at(inst.keys, frame)
			var base: Vector2 = kid.pos if kid.pos != null else Vector2(inst.x, inst.y)
			var pos := base + Vector2(k.get("x", 0.0), k.get("y", 0.0))
			var rot: float = (float(kid.rot) if kid.rot != null else float(inst.rot)) + k.get("rot", 0.0)
			var sc := Vector2(inst.sx * k.get("sx", 1.0), inst.sy * k.get("sy", 1.0))
			if kid.scale != null:
				sc = Vector2(kid.scale.x * k.get("sx", 1.0), kid.scale.y * k.get("sy", 1.0))
			var rgba: Array = inst.rgba
			if kid.tint != null:
				rgba = [kid.tint.r, kid.tint.g, kid.tint.b, kid.tint.a]
			var kc: Array = k.get("rgba", [1.0, 1.0, 1.0, 1.0])
			c = color * Color(rgba[0] * kc[0], rgba[1] * kc[1], rgba[2] * kc[2], rgba[3] * kc[3])
			local = Transform2D(rot, sc, 0.0, pos)
		if snap != null and want is bool:
			snap[1].append_array([kid, kid.visible, kid.pos, kid.rot, kid.scale, kid.tint])
		var n0 := out.size()
		flatten_live(s, kid, xf * local, c, out, ctl, ipath, snap)
		if ctl.has("@depth") and is_bitmap(inst.def) and out.size() > n0:
			_mark(out[n0], inst, ipath, ctl)


## A menu's bitmap quad (ctl "@depth"): model z = its instance's depth (SpriteVisualizer::DrawSprite: the oracle's
## menu quads have z 1, a close-up's 3), and the QuadBatch flag 4 under a menu item (button_*, progress_*: drawn by
## the item, not the menu's sprite) when ctl has "@items" (the toolbar, the trail menus; not ui_top).
static func _mark(q: Array, inst: Dictionary, ipath: String, ctl: Dictionary) -> void:
	q.append(float(inst.depth))
	if not ctl.has("@items"):
		return
	for part in ipath.split("/"):
		if part.begins_with("button_") or part.begins_with("progress_"):
			q.append(4)
			return


## The frame range [start, end] of a label in a definition (end: the frame before the next label, or the last).
static func label_range(s: SceneFile, def_name: String, label: String) -> Vector2i:
	var d: Dictionary = s.defs.get(def_name, {})
	if d.is_empty():
		return Vector2i(0, 0)
	var start := -1
	var keys: Array = d.labels.keys()
	keys.sort()
	for f in keys:
		if d.labels[f] == label:
			start = f
	if start < 0:
		return Vector2i(0, maxi(0, d.frames - 1))
	var end: int = d.frames - 1
	for f in keys:
		if f > start:
			end = f - 1
			break
	return Vector2i(start, end)
