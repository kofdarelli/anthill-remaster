## The in-game buttons the input reaches: imf::Button (trail menu buttons, the selected trail's delete button;
## world points, a polygon at Button+0x54) and imf::ButtonMenuItem (toolbar, tutorial menu; screen points,
## a polygon at +0x34). Their hit areas come from data/ui.json (tools/oracle/export_ui.py: the original's
## polygons, built from the sprite scene, which the port does not read yet).
class_name UiButtons
extends RefCounted

static var _data := {}


## data/ui.json: {"trail_menu": [{name, offset, points}], "delete_button": {points}, "items": {name: points}}.
static func data() -> Dictionary:
	if _data.is_empty():
		var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
		var f := FileAccess.open(root.path_join("data/ui.json"), FileAccess.READ)
		if f == null:
			push_error("no data/ui.json (run tools/oracle/export_ui.py)")
			return {}
		_data = JSON.parse_string(f.get_as_text())
	return _data


## imf::Polygon::Intersects(p): the even-odd rule over the edges (each point against the one before it, the
## first against the last); the points are placed at pos + scale x point (no rotation in these polygons).
static func poly_hit(pos: Vector2, scale: float, pts: Array, p: Vector2) -> bool:
	var n := pts.size()
	var inside := false
	var j := n - 1
	for i in n:
		var ax := F32.mla(pos.x, scale, float(pts[i][0]))
		var ay := F32.mla(pos.y, scale, float(pts[i][1]))
		var bx := F32.mla(pos.x, scale, float(pts[j][0]))
		var by := F32.mla(pos.y, scale, float(pts[j][1]))
		if (ay < p.y and p.y <= by) or (by < p.y and p.y <= ay):
			var x := F32.mla(ax, F32.sub(bx, ax), F32.div(F32.sub(p.y, ay), F32.sub(by, ay)))
			if x < p.x:
				inside = not inside
		j = i
	return inside


## imf::Button::Input(cgi) (0x3cf62c): a finger that comes down on it presses it (a disabled one only takes
## the touch); lifted on it, a pressed button fires. Returns [consumed, fired].
static func button_input(b: Dictionary, pos: Vector2, scale: float, cgi: Dictionary) -> Array:
	if cgi.down:
		if not b.pressed and not cgi.began:
			return [false, false]
		if poly_hit(pos, scale, b.points, cgi.down_pos):
			if b.get("disabled", false):
				return [true, false]
			b.pressed = true
			return [true, false]
		return [b.pressed, false]
	if cgi.up:
		if not b.pressed:
			return [false, false]
		if b.get("disabled", false):
			return [true, false]
		b.pressed = false
		if poly_hit(pos, scale, b.points, cgi.up_pos):
			return [true, true]
		return [false, false]
	return [b.pressed, false]


## imf::ButtonMenuItem::Input(gi) (0x2a2748, screen points): hidden or disabled items take nothing; a finger
## that comes down on it presses it; it fires when lifted on it, or on a tap on it. Returns [consumed, fired].
static func item_input(b: Dictionary, gi: Dictionary) -> Array:
	if b.get("disabled", false) or not b.get("visible", true):
		return [false, false]
	var res: bool = b.pressed
	if gi.down:
		if b.pressed or gi.began:
			if poly_hit(Vector2.ZERO, 1.0, b.points, gi.down_pos):
				b.pressed = true
				return [true, false]
			res = b.pressed
		else:
			res = false
	if not gi.up:
		return [res, false]
	var p: Vector2 = gi.up_pos
	if not res:
		if not gi.tap:
			return [res, false]
		p = gi.tap_pos
	b.pressed = false
	if poly_hit(Vector2.ZERO, 1.0, b.points, p):
		return [true, true]
	return [false, false]
