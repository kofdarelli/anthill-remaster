## The hit areas of the in-game buttons the input reaches, built from the sprite scene (Sprites/ingame.bin) the way
## the original's menus place them (replaces the oracle export data/ui.json; same structure, see UiButtons).
##
## Each area is a sprite's shape named "bounds" (SpriteTools::GetPolygonMarkerFromInstance): the shape's points
## through its key transform, placed at the sprite's world position. Positions chain through the instances from the
## menu's root sprite (AbstractMenu: the root at the screen centre). Sources:
##   trail menu   symbol "trailmenu": its four instances button_<kind> (in the order TrailMenu::Input asks them:
##                soldier, cancel, spitter, worker); offset = the instance's position, points = its symbol's bounds
##   delete       symbol "button_delete": bounds (TrailSimulator::DisplaySelectedTrailInterface places it)
##   toolbar      menu "ui", layout frame "iphone" -> ui_iphone (idle) -> ui_iphone_idle -> ui_iphone_content ->
##                button_<kind> (screen points)
##   tutorial     menu "menu_popup" (TutorialMenu), layout "iphone": the root at (ScreenSize / 2 - translation /
##                scale) (TutorialMenu::TutorialMenu 0x319e30); button_close moved to x = NormalizedScreenSizeX - 32
##                (same constructor); the label background area = label_popup_bg's bounds as a rectangle
##                (TutorialMenu::GetLabelBackgroundArea)
## Screen globals (the phone's 960x640 into the 480x320 logical screen), as the oracle's Globals return them:
## GetScreenSizeX/Y 480/320, GetNormalizedScreenSizeX 481, GetScreenTranslationX -6.103515625e-05, GetScreenScaleX
## 2.000000238418579 (Y: 0 and 2).
class_name UiLayout
extends RefCounted

const SCREEN := Vector2(480, 320)
const NORMALIZED_SCREEN_X := 481
const SCREEN_TRANSLATION_X := -6.103515625e-05
const SCREEN_SCALE_X := 2.000000238418579

static var _layout := {}


static func get_layout() -> Dictionary:
	if _layout.is_empty():
		_layout = build(SceneFile.open("Sprites/ingame.bin"))
	return _layout


static func _pts(a: Array) -> Array:
	var out := []
	for p in a:
		out.append([p.x, p.y])
	return out


## The world position of the instance `target` under definition `def` shown at `frame` (children at frame 0: the
## idle layouts), from `origin`; null if not found. Positions add up (no rotation or scale on these paths).
static func find(s: SceneFile, def: String, frame: int, target: String, origin: Vector2) -> Variant:
	for inst in s.defs[def].instances:
		if frame < inst.start or frame > inst.end:
			continue
		var k := SceneFile.key_at(inst.keys, frame)
		var p := Vector2(F32.add(origin.x, F32.add(inst.x, k.get("x", 0.0))), F32.add(origin.y, F32.add(inst.y, k.get("y", 0.0))))
		if inst.name == target:
			return [p, inst.def]
		if s.defs.has(inst.def):
			var r: Variant = find(s, inst.def, 0, target, p)
			if r != null:
				return r
	return null


static func _placed(s: SceneFile, def: String, at: Vector2) -> Array:
	var out := []
	for p in s.shape_points(def, "bounds"):
		out.append([F32.add(at.x, p.x), F32.add(at.y, p.y)])
	return out


static func build(s: SceneFile) -> Dictionary:
	var out := {"trail_menu": [], "items": {}}
	for inst in s.defs["trailmenu"].instances:
		var k := SceneFile.key_at(inst.keys, 0)
		out.trail_menu.append({"name": String(inst.name).trim_prefix("button_"),
			"offset": [F32.add(inst.x, k.x), F32.add(inst.y, k.y)], "points": _pts(s.shape_points(inst.def, "bounds"))})
	out.delete_button = {"points": _pts(s.shape_points("button_delete", "bounds")), "scale": 1.0}
	var ui_root := SCREEN / 2
	var iphone := s.label_frame("ui", "iphone")
	for kind in ["worker", "soldier", "spitter", "bomber"]:
		var r: Variant = find(s, "ui", iphone, "button_" + kind, ui_root)
		if r != null:
			out.items["button_" + kind] = _placed(s, r[1], r[0])
	# TutorialMenu
	var tut_root := Vector2(F32.add(SCREEN.x / 2, F32.div(-SCREEN_TRANSLATION_X, SCREEN_SCALE_X)), SCREEN.y / 2)
	var pop := s.label_frame("menu_popup", "iphone")
	var close: Variant = find(s, "menu_popup", pop, "button_close", tut_root)
	if close != null:
		out.items["button_close"] = _placed(s, close[1], Vector2(NORMALIZED_SCREEN_X - 32, close[0].y))
	var bg: Variant = find(s, "menu_popup", pop, "label_popup_bg", tut_root)
	if bg != null:
		var pts: Array = s.shape_points(bg[1], "bounds")
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for p in pts:
			lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
			hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
		out.label_area = Rect2(F32.add(bg[0].x, lo.x), F32.add(bg[0].y, lo.y), F32.sub(hi.x, lo.x), F32.sub(hi.y, lo.y))
	return out
