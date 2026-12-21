## Paints a draw list (Visualizer.build, or an oracle dump: the same format) in the Godot window: 960 x 640 pixels =
## 480 x 320 screen units x 2. What each op means (tools/render_draws.py does the same with Pillow):
##   fill   [tex, blend, mode, screen rect, scale, colour, view]: the texture tiled in world space (a tile = its
##          pixels / 2 world units) over the screen rect, through the view
##   static [name, blend, view]: the level's prebuilt entries [m, tex, model, rect, colour, origin, flags, depth]
##          through view x model; a view with a z translation is the parallax perspective (layer_view)
##   quad   [batch, tex, colour, rect, origin, flags, model, view2]: view2 already holds the content scale 2, or is
##          the air group's perspective matrix (view2[11] = -1)
##   pbegin [blend, view] / prect [rect, colour]: PrimitiveBatch rects (health bars, the tutorial and banner masks)
##   shaded [blend, 4 points, 4 colours, matrix]: ShadedQuad (the toolbar's red damage flash)
## Colours are premultiplied Color4B (r | g << 8 | b << 16 | a << 24). Source rects are content units (sheet px / 2).
## Widescreen (Wide.on, a window of another shape): the same ops in a larger viewport, the picture centred, the HUD
## pinned to the window's edges and the screen-wide fills and rects widened (Wide); the draw list does not change.
class_name Painter
extends Node2D

## The parallax projection, System::UpdateProjection (0x1fb14c): perspective (H/W, 1, -1, w = -z) on the real
## screen (960 x 640), y flipped: a point at eye (x, y, z) lands H/2 x (x, y) / -z pixels from the screen's centre
## = 160 x (x, y) / -z screen units from (240, 160).
const FOCAL := 160.0
const CENTRE := Vector2(240.0, 160.0)

var list: Dictionary = {}
## Smooth motion (Smoother): on, the window paints a blend of the last two lists on every frame instead of the last one
## on each update. push() gives the lists; off, push() is `list = l` and a redraw, as before.
var smooth := false:
	set(v):
		if v == smooth:
			return
		smooth = v
		set_process(v)
		_sm.reset()
		queue_redraw()
var frac := 0.0  # how far the next update is, when the last frame was painted
## What the last paint drew (tools: tests/smooth_bench.gd): the camera, how many paints there were
var painted_cam := Vector2.ZERO
var painted_zoom := 1.0
var paints := 0
var draw_us := 0  # what the last paint took (tools/pc/perf_probe.gd)
var probe_key := -1  # a quad's key (Visualizer keys_on): where its model stood in the last paint is probe_pos
var probe_pos := Vector2.ZERO
var _sm := Smoother.new()
var _label_batch := false  # widescreen: the op belongs to a LabelMenuItem's batch (a HUD menu's text)
var _tutorial_mask := false  # widescreen: the PrimitiveBatch begun now is the tutorial panel's


## HD art (Atlas.hd) is drawn with mipmaps, smooth when the window is smaller than its pixels; the originals as
## before. F2 switches between the two while playing.
func _ready() -> void:
	set_process(smooth)
	_filter()
	if Wide.on:
		Wide.apply(get_window())


func _filter() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS if Atlas.hd else CanvasItem.TEXTURE_FILTER_PARENT_NODE


## F2 / F3 here unless the game's PC keys have them (main.gd sets false: they are bindings there).
var keys := true


## A new draw list (one per update). snap: it does not continue the one before (a new level, another menu).
func push(l: Dictionary, snap := false) -> void:
	list = l
	if smooth:
		_sm.push(l, snap)
	queue_redraw()


func _process(_dt: float) -> void:
	frac = Engine.get_physics_interpolation_fraction()
	queue_redraw()


## The textures' filter again (HD switched).
func refilter() -> void:
	_filter()
	queue_redraw()


func _unhandled_key_input(e: InputEvent) -> void:
	if not keys:
		return
	var k := e as InputEventKey
	if k != null and k.pressed and not k.echo and k.keycode == KEY_F2:
		Atlas.set_hd(not Atlas.hd)
		_filter()
		queue_redraw()
	elif k != null and k.pressed and not k.echo and k.keycode == KEY_F3:
		Wide.set_on(not Wide.on, get_window())
		queue_redraw()


static func xf(m: Array) -> Transform2D:
	return Transform2D(Vector2(m[0], m[1]), Vector2(m[4], m[5]), Vector2(m[12], m[13]))


static func layer_view(v: Array, depth: float) -> Transform2D:
	if absf(v[14]) < 1e-9:
		return xf(v)
	var k := FOCAL / (-float(v[14]) - depth)
	return Transform2D(Vector2(k, 0), Vector2(0, k), CENTRE + k * Vector2(v[12], v[13]))


static func modulate(c: int) -> Color:
	var a := float((c >> 24) & 255) / 255.0
	if a <= 0.0:
		return Color(0, 0, 0, 0)
	return Color(minf(1.0, float(c & 255) / 255.0 / a), minf(1.0, float((c >> 8) & 255) / 255.0 / a),
		minf(1.0, float((c >> 16) & 255) / 255.0 / a), a)


func _quad(t: Transform2D, tex: String, rect: Array, origin: Array, col: int) -> void:
	if rect[2] <= 0.0 or rect[3] <= 0.0:
		return
	var mv: Variant = _mods.get(col)
	if mv == null:
		mv = modulate(col)
		if _mods.size() > 4096:
			_mods.clear()
		_mods[col] = mv
	var m: Color = mv
	if m.a <= 0.0:
		return
	var texture := Atlas.texture(tex)
	if texture == null:
		return
	draw_set_transform_matrix(t)
	draw_texture_rect_region(texture, Rect2(-origin[0], -origin[1], rect[2], rect[3]),
		Rect2(rect[0] * 2, rect[1] * 2, rect[2] * 2, rect[3] * 2), m)


## Per op of the list painted: for a quad that draws something [model Transform2D, texture path, dest Rect2,
## source Rect2, modulate colour], else null; made once per list (a list is painted two or three times at 120-144 Hz).
var _prep_list: Dictionary = {}
var _prep: Array = []


func _prep_quads() -> Array:
	if is_same(_prep_list, list):
		return _prep
	var ops: Array = list.ops
	var out := []
	out.resize(ops.size())
	for i in ops.size():
		var o: Array = ops[i]
		if o[0] != "quad":
			continue
		var rect: Array = o[4]
		if rect[2] <= 0.0 or rect[3] <= 0.0:
			continue
		var col := int(o[3])
		var mv: Variant = _mods.get(col)
		if mv == null:
			mv = modulate(col)
			if _mods.size() > 4096:
				_mods.clear()
			_mods[col] = mv
		if (mv as Color).a <= 0.0:
			continue
		var origin: Array = o[5]
		out[i] = [xf(o[7]), o[2], Rect2(-origin[0], -origin[1], rect[2], rect[3]),
			Rect2(rect[0] * 2, rect[1] * 2, rect[2] * 2, rect[3] * 2), mv]
	_prep_list = list
	_prep = out
	return out


## _quad with its parts made ready (_prep_quads).
func _quad_prep(t: Transform2D, pr: Array) -> void:
	var texture := Atlas.texture(pr[1])
	if texture == null:
		return
	draw_set_transform_matrix(t)
	draw_texture_rect_region(texture, pr[2], pr[3], pr[4])


static var cull := true  # off: every static entry is drawn (tools/pc/perf_paint.gd compares the two)
static var _mods := {}  # colour int -> modulate(colour), the colours drawn (a few dozen)


## A level's static entries made ready for painting once (they never change while the level runs): per entry
## [depth, model Transform2D, texture path, dest Rect2, source Rect2, modulate colour, the box it covers in the layer];
## entries that draw nothing left out.
var _st_src: Array = []
var _st_prep: Array = []
var _st_src2: Array = []
var _st_prep2: Array = []


func _static_prep(ents: Array) -> Array:
	if is_same(ents, _st_src):
		return _st_prep
	if is_same(ents, _st_src2):
		return _st_prep2
	var out := []
	for e in ents:
		var rect: Array = e[3]
		var origin: Array = e[5]
		var m := modulate(int(e[4]))
		if rect[2] <= 0.0 or rect[3] <= 0.0 or m.a <= 0.0:
			continue
		var dst := Rect2(-origin[0], -origin[1], rect[2], rect[3])
		var model := xf(e[2])
		out.append([float(e[7]), model, e[1], dst, Rect2(rect[0] * 2, rect[1] * 2, rect[2] * 2, rect[3] * 2), m,
			model * dst])
	_st_src2 = _st_src
	_st_prep2 = _st_prep
	_st_src = ents
	_st_prep = out
	return out


func _draw() -> void:
	if list.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	_paint()
	draw_us = Time.get_ticks_usec() - t0


func _paint() -> void:
	var px: float = float(list.get("pixels", [960, 640])[0]) / float(list.get("screen", [480, 320])[0])
	var to_px := Transform2D(Vector2(px, 0), Vector2(0, px), Vector2.ZERO)
	var pview := Transform2D.IDENTITY
	var vp := get_viewport_rect().size
	var wide := Wide.on and Wide.offset(vp) != Vector2.ZERO
	var base := Transform2D(Vector2(px, 0), Vector2(0, px), Wide.offset(vp))
	var area := Wide.screen_area(vp)
	var hud := ""  # the HUD menu the current batch draws (its labels' batches go with it)
	# smooth motion: the camera of this frame, and per op what blends it (Smoother)
	var sm: Smoother = _sm if smooth and is_same(_sm.cur, list) else null
	var f := frac
	var camv := {}
	if sm != null:
		camv = sm.camera_at(f)
		painted_cam = camv.t if not camv.is_empty() else Vector2.ZERO
		painted_zoom = camv.z if not camv.is_empty() else 1.0
		if camv.is_empty() and list.has("cam"):
			painted_zoom = list.cam[0]
			painted_cam = list.cam[1]
	elif list.has("cam"):
		painted_zoom = list.cam[0]
		painted_cam = list.cam[1]
	paints += 1
	var ops: Array = list.ops
	var prep := _prep_quads()
	var last_v: Array = []
	var last_pre := Transform2D.IDENTITY
	for oi in ops.size():
		var o: Array = ops[oi]
		var bi: Variant = null
		var kind := 0
		if sm != null:
			bi = sm.bl[oi]
			kind = sm.ck[oi]
		if wide:
			if o[0] == "begin":
				var who := String(o[4]) if o.size() > 4 else ""
				_label_batch = who == "LabelMenuItem::Draw"
				var pin: String = list.get("pins", {}).get(o[1], "")  # a menu pinned to the window's corners
				if pin != "":
					hud = pin
				elif not _label_batch or hud == "corners":
					hud = Wide.HUD.get(who, "")
			elif o[0] == "pbegin":
				_tutorial_mask = absf(float(o[2][0]) - 2.0) < 1e-3 and absf(float(o[2][5]) - 1.0) < 1e-6
			to_px = _wide_xf(o, base, hud, vp)
		match o[0]:
			"quad":
				var pr: Variant = prep[oi]
				var v: Array = o[8]
				var model: Transform2D = (pr[0] if pr != null else xf(o[7])) if bi == null else Smoother.blend_xf(bi, f)
				if probe_key >= 0 and int(list.get("keys", {}).get(oi, -2)) == probe_key:
					probe_pos = model.origin
				if kind != 0 and not camv.is_empty():
					v = camv[kind]
				if absf(float(v[11]) + 1.0) < 1e-6:
					# the air group: AddEntry's matrix is the parallax perspective P; a quad at model z lands at
					# pixel (P (x, y, z, 1)).xy / (D - z) of the 960 x 640 screen, D = P[15]
					var zm: float = o[7][14] if bi == null else lerpf(bi[2], bi[3], f)
					var w: float = float(v[15]) - zm
					var k := 320.0 / w
					var pix := Transform2D(Vector2(k, 0), Vector2(0, k), Vector2((float(v[12]) - 480.0 * zm) / w, (float(v[13]) - 320.0 * zm) / w))
					if pr != null:
						_quad_prep(to_px * Transform2D(Vector2(0.5, 0), Vector2(0, 0.5), Vector2.ZERO) * pix * model, pr)
				else:
					# (to_px x half x the view: made once per view array while to_px stands, as before per quad)
					if wide or not is_same(v, last_v):
						last_v = v
						last_pre = to_px * Transform2D(Vector2(0.5, 0), Vector2(0, 0.5), Vector2.ZERO) * xf(v)
						if wide:
							last_v = []
					if pr != null:
						_quad_prep(last_pre * model, pr)
			"pbegin":
				pview = xf(camv[kind] if kind != 0 and not camv.is_empty() else o[2])
			"prect":
				# PrimitiveBatch::DrawRect through the batch's view, a premultiplied colour
				var m := modulate(int(o[2]))
				if m.a > 0.0:
					var r: Array = o[1]
					var rect := Rect2(r[0], r[1], r[2], r[3])
					if bi != null:
						var a: Array = bi
						rect = Rect2(lerpf(a[0], r[0], f), lerpf(a[1], r[1], f), lerpf(a[2], r[2], f), r[3])
					if wide:
						rect = _widen(rect, pview, area)
					draw_set_transform_matrix(to_px * pview)
					draw_rect(rect, m)
			"shaded":
				# ShadedQuad::Draw: triangles (v0, v2, v1), (v1, v2, v3), a colour per point (r, g, b, a bytes), plain
				# alpha blending (the damage flash)
				var q: Array = o[2]
				var v := []
				var c := []
				for i in 4:
					v.append(Vector2(q[2 * i], q[2 * i + 1]))
					var n := int(o[3][i])
					c.append(Color8(n & 255, (n >> 8) & 255, (n >> 16) & 255, (n >> 24) & 255))
				draw_set_transform_matrix(to_px * xf(o[4]))
				draw_polygon(PackedVector2Array([v[0], v[2], v[1]]), PackedColorArray([c[0], c[2], c[1]]))
				draw_polygon(PackedVector2Array([v[1], v[2], v[3]]), PackedColorArray([c[1], c[2], c[3]]))
			"static":
				var sv: Array = camv[kind] if kind != 0 and not camv.is_empty() else o[3]
				# (to_px x the layer's view, once per depth; then each entry's own model, as before)
				# an entry wholly outside the window is not handed to the renderer (a level's ground is several
				# screens wide: most of its hundreds of pieces are off screen)
				var lvs := {}
				var seen := (get_global_transform_with_canvas().affine_inverse() * get_viewport_rect()).grow(16.0)
				for e in _static_prep(list.statics.get(str(o[1]), [])):
					var d: float = e[0]
					var lv: Variant = lvs.get(d)
					if lv == null:
						lv = to_px * layer_view(sv, d)
						lvs[d] = lv
					if cull and not ((lv as Transform2D) * (e[6] as Rect2)).intersects(seen):
						continue
					var texture := Atlas.texture(e[2])
					if texture == null:
						continue
					draw_set_transform_matrix((lv as Transform2D) * (e[1] as Transform2D))
					draw_texture_rect_region(texture, e[3], e[4], e[5])
			"fill":
				var texture := Atlas.texture(o[1])
				if texture == null:
					continue
				var v := xf(camv[kind] if kind != 0 and not camv.is_empty() else o[7])
				var r: Array = o[4]
				var sr := Rect2(r[0], r[1], r[2], r[3])
				if wide:
					sr = _widen(sr, Transform2D.IDENTITY, area)
				var world := v.affine_inverse() * sr
				var tile := Vector2(texture.get_width(), texture.get_height()) / 2.0
				for ty in range(floori(world.position.y / tile.y), ceili(world.end.y / tile.y)):
					for tx in range(floori(world.position.x / tile.x), ceili(world.end.x / tile.x)):
						_quad(to_px * v * Transform2D(0.0, Vector2(tx * tile.x, ty * tile.y)), o[1],
							[0.0, 0.0, tile.x, tile.y], [0.0, 0.0], int(o[6]))
	draw_set_transform_matrix(Transform2D.IDENTITY)


## Widescreen: the transform from screen units to the viewport for one op. Centred (`base`) for the world, the fills,
## the statics and the centred menus; a HUD menu's quad or glyph moves by its side's margin (Wide.hud_shift, from the
## quad's centre on the original screen); the damage flash's ShadedQuads (a frame around the screen) are stretched
## to the window.
func _wide_xf(o: Array, base: Transform2D, hud: String, vp: Vector2) -> Transform2D:
	if o[0] == "shaded":
		return Transform2D(Vector2(vp.x / Wide.SCREEN.x, 0), Vector2(0, vp.y / Wide.SCREEN.y), Vector2.ZERO)
	if o[0] == "prect" and _tutorial_mask:
		# the tutorial panel's black band (the only PrimitiveBatch begun with the ScreenScaleX matrix) goes with
		# the panel, to the top
		return base.translated_local(Wide.hud_shift("tutorial", Vector2(240, 36), true, vp))
	if hud == "" or o[0] != "quad":
		return base
	var v: Array = o[8]
	if absf(float(v[11]) + 1.0) < 1e-6:
		return base
	var r: Array = o[4]
	var og: Array = o[5]
	var c := Transform2D(Vector2(0.5, 0), Vector2(0, 0.5), Vector2.ZERO) * xf(v) * xf(o[7]) \
		* Vector2(float(r[2]) / 2.0 - float(og[0]), float(r[3]) / 2.0 - float(og[1]))
	return base.translated_local(Wide.hud_shift(hud, c, _label_batch, vp))


## A screen-wide rect or fill (it spans the original screen across or down) is widened to the visible area along
## that axis; `pv` maps the rect to screen units.
static func _widen(r: Rect2, pv: Transform2D, area: Rect2) -> Rect2:
	var s := pv * r
	var inv := pv.affine_inverse()
	if s.position.x <= 1.0 and s.end.x >= Wide.SCREEN.x - 1.0:
		s.position.x = minf(s.position.x, area.position.x - 1.0)
		s.end.x = maxf(s.end.x, area.end.x + 1.0)
	if s.position.y <= 1.0 and s.end.y >= Wide.SCREEN.y - 1.0:
		s.position.y = minf(s.position.y, area.position.y - 1.0)
		s.end.y = maxf(s.end.y, area.end.y + 1.0)
	return inv * s
