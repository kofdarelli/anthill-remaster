## PC play: the controls guide, shown once before the first game (the main menu's Play, the first time) and again from
## Options > Keys. Built as the cheats and best scores are (ExtraScreens), from the original's own dialog (menu_rate:
## its panel, title, text block and two choice buttons), with General Hardass's close-up (soldier_closeup_gfx, the
## upgrades menu's soldier) where the rate dialog had the studio's photo. The keys it names are the current bindings.
class_name ControlsGuide
extends RefCounted


static func lines() -> String:
	var pan := "%s %s %s %s" % [Pc.key_of("cam_up"), Pc.key_of("cam_left"), Pc.key_of("cam_down"), Pc.key_of("cam_right")]
	var units := "%s %s %s %s" % [Pc.key_of("unit1"), Pc.key_of("unit2"), Pc.key_of("unit3"), Pc.key_of("unit4")]
	return "\n".join([
		"Drag from the hill: draw a trail",
		"Right-drag or %s: move the view" % pan,
		"Wheel or %s / %s: zoom" % [Pc.key_of("zoom_in"), Pc.key_of("zoom_out")],
		"Click a trail: select it, %s: delete it" % Pc.key_of("delete_trail"),
		"%s: buy (or pick in the pop-up)" % units,
		"%s: pause    %s: next, OK" % [Pc.key_of("back"), Pc.key_of("confirm")],
		"Change keys: Options > Keys",
	])


## back: where Got it and Back lead; keys: Change keys (the options menu on its Keys page).
static func make(flow: GameFlow, back: Callable, keys: Callable) -> MenuScreen:
	var m := ExtraScreens._dialog(flow, "Controls", back)
	m.label("label_rate_text", "map_medium", lines(), 8)
	m.label("label_dontrate", "map_medium", "Change keys", 3)
	m.label("label_rate", "map_medium", "Got it!", 3)
	m.button("button_dontrate", keys)
	m.button("button_rate", back)
	m.set_focus("button_rate")
	var closeup := SpriteClock.make(flow.menus_scene, "soldier_closeup_gfx")
	closeup.update(0.0, true)
	var bb := _bounds(flow.menus_scene, closeup)
	m.post_draw = func(vis: Visualizer) -> void:
		var st: Variant = m.menu.item_state("label_rate_text")
		if st == null or not m.menu.switch.visible or bb.size.x <= 0.0:
			return
		# the general stands right of the list, above the two choices, fading with the text
		var tb := m.menu.item_box("label_rate_text")
		var rect := Rect2(tb.position.x + 205.0, tb.position.y + 40.0, 100.0, 100.0)
		var sc := minf(rect.size.x / bb.size.x, rect.size.y / bb.size.y)
		var q := []
		SpriteDraw.flatten_live(flow.menus_scene, closeup, Transform2D(0.0, Vector2(sc, sc), 0.0,
			rect.get_center() - bb.get_center() * sc), st.color, q, {"@depth": true})
		vis._begin(Visualizer.IDENTITY, "AbstractMenu::Draw")
		vis._quads(q, MenuScreen.SCREEN2)
	m.start_intro()
	return m


## A sprite's bounds (its quads' corners) at its first frame, in its own units.
static func _bounds(scene: SceneFile, clk: SpriteClock) -> Rect2:
	var probe := []
	SpriteDraw.flatten_live(scene, clk, Transform2D.IDENTITY, Color.WHITE, probe, {"@depth": true})
	var bb := Rect2()
	var first := true
	for e in probe:
		var r: Rect2 = e[1]
		var og: Vector2 = e[2]
		var mx: Transform2D = e[3]
		for p in [-og, -og + Vector2(r.size.x, 0), -og + r.size, -og + Vector2(0, r.size.y)]:
			var w: Vector2 = mx * p
			if first:
				bb = Rect2(w, Vector2.ZERO)
				first = false
			else:
				bb = bb.expand(w)
	return bb
