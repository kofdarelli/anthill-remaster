## Paints a draw list (Visualizer.build, or an oracle dump: the same format) in the Godot window: 960 x 640 pixels =
## 480 x 320 screen units x 2. What each op means (tools/render_draws.py does the same with Pillow):
##   fill   [tex, blend, mode, screen rect, scale, colour, view]: the texture tiled in world space (a tile = its
##          pixels / 2 world units) over the screen rect, through the view
##   static [name, blend, view]: the level's prebuilt entries [m, tex, model, rect, colour, origin, flags, depth]
##          through view x model; a view with a z translation is the parallax perspective (layer_view)
##   quad   [batch, tex, colour, rect, origin, flags, model, view2]: view2 already holds the content scale 2
## Colours are premultiplied Color4B (r | g << 8 | b << 16 | a << 24). Source rects are content units (sheet px / 2).
class_name Painter
extends Node2D

## The parallax projection, System::UpdateProjection (0x1fb14c): perspective (H/W, 1, -1, w = -z) on the real
## screen (960 x 640), y flipped: a point at eye (x, y, z) lands H/2 x (x, y) / -z pixels from the screen's centre
## = 160 x (x, y) / -z screen units from (240, 160).
const FOCAL := 160.0
const CENTRE := Vector2(240.0, 160.0)

var list: Dictionary = {}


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
	var texture := Atlas.texture(tex)
	if texture == null or rect[2] <= 0.0 or rect[3] <= 0.0:
		return
	var m := modulate(col)
	if m.a <= 0.0:
		return
	draw_set_transform_matrix(t)
	draw_texture_rect_region(texture, Rect2(-origin[0], -origin[1], rect[2], rect[3]),
		Rect2(rect[0] * 2, rect[1] * 2, rect[2] * 2, rect[3] * 2), m)


func _draw() -> void:
	if list.is_empty():
		return
	var px: float = float(list.get("pixels", [960, 640])[0]) / float(list.get("screen", [480, 320])[0])
	var to_px := Transform2D(Vector2(px, 0), Vector2(0, px), Vector2.ZERO)
	for o in list.ops:
		match o[0]:
			"quad":
				_quad(to_px * Transform2D(Vector2(0.5, 0), Vector2(0, 0.5), Vector2.ZERO) * xf(o[8]) * xf(o[7]),
					o[2], o[4], o[5], int(o[3]))
			"static":
				for e in list.statics.get(str(o[1]), []):
					_quad(to_px * layer_view(o[3], float(e[7])) * xf(e[2]), e[1], e[3], e[5], int(e[4]))
			"fill":
				var texture := Atlas.texture(o[1])
				if texture == null:
					continue
				var v := xf(o[7])
				var r: Array = o[4]
				var world := v.affine_inverse() * Rect2(r[0], r[1], r[2], r[3])
				var tile := Vector2(texture.get_width(), texture.get_height()) / 2.0
				for ty in range(floori(world.position.y / tile.y), ceili(world.end.y / tile.y)):
					for tx in range(floori(world.position.x / tile.x), ceili(world.end.x / tile.x)):
						_quad(to_px * v * Transform2D(0.0, Vector2(tx * tile.x, ty * tile.y)), o[1],
							[0.0, 0.0, tile.x, tile.y], [0.0, 0.0], int(o[6]))
	draw_set_transform_matrix(Transform2D.IDENTITY)
