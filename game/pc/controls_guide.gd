## PC play: the controls guide, shown once before the first game (the main menu's Play, the first time) and again from
## Options > Keys. Built as the cheats and best scores are (ExtraScreens), from the original's own dialog (menu_rate:
## its panel, title, text block and two choice buttons), with General Hardass's close-up (soldier_closeup_gfx, the
## upgrades menu's soldier) where the rate dialog had the studio's photo. The keys it names are the current bindings.
class_name ControlsGuide
extends RefCounted


## The guide's rows: [what, how] with the current keys.
static func rows() -> Array:
	var pan := "%s %s %s %s" % [Pc.key_of("cam_up"), Pc.key_of("cam_left"), Pc.key_of("cam_down"), Pc.key_of("cam_right")]
	var units := "%s %s %s %s" % [Pc.key_of("unit1"), Pc.key_of("unit2"), Pc.key_of("unit3"), Pc.key_of("unit4")]
	var drag := "Right-drag or " if Pc.mouse_free(MOUSE_BUTTON_RIGHT, "game") else ""
	var wheel := "Wheel or " if Pc.mouse_free(MOUSE_BUTTON_WHEEL_UP, "game") and Pc.mouse_free(MOUSE_BUTTON_WHEEL_DOWN, "game") else ""
	return [
		["Draw a trail", "Drag from the hill, or %s + drag" % Pc.key_of("draw_trail")],
		["Move the view", drag + pan],
		["Zoom", "%s%s / %s" % [wheel, Pc.key_of("zoom_in"), Pc.key_of("zoom_out")]],
		["Select a trail", "Click it"],
		["Delete a trail", Pc.key_of("delete_trail")],
		["Buy, pick an ant", "%s (or click)" % units],
		["Pause", "%s or %s" % [Pc.key_of("pause"), Pc.key_of("back")]],
		["Next, OK", Pc.key_of("confirm")],
	]


## The rows as text (one line each).
static func lines() -> String:
	return "\n".join(rows().map(func(r: Array) -> String: return "%s: %s" % r))


const ROW_H := 19.0
const COL2 := 112.0  # the keys' column, from the text's left edge


## back: where Got it leads (and Esc); keys: Change keys (the options menu on its Keys page).
## Layout in the dialog's panel: the rows as a two-column list (what, then how) under the title, General Hardass
## right of them, Change keys and Got it as round buttons in the panel's bottom corners, as the won menu puts
## Play Again and Continue; the dialog's own Back is not shown (Got it is the way back).
static func make(flow: GameFlow, back: Callable, keys: Callable) -> MenuScreen:
	var m := ExtraScreens._dialog(flow, "Controls", back)
	m.label("label_rate_text", "map_medium", "", 8)  # the rows are drawn below
	m.button("button_dontrate", keys)
	m.button("button_rate", back)
	m.hide("button_mainmenu")
	m.back_item = "button_rate"
	RoundButton.attach(m, {
		"button_dontrate": RoundButton.make("menu", "menubutton_options_gfx", "Change keys"),
		"button_rate": RoundButton.make("glyph", "button_check_gfx", "Got it!", true),
	}, func() -> Dictionary:
		var p := m.menu.item_box("panel_rate")
		return {"button_dontrate": p.position + Vector2(26.0, p.size.y - 26.0),
			"button_rate": p.position + Vector2(p.size.x - 26.0, p.size.y - 26.0)})
	m.set_focus("button_rate")
	var closeup := SpriteClock.make(flow.menus_scene, "soldier_closeup_gfx")
	closeup.update(0.0, true)
	var bb := _bounds(flow.menus_scene, closeup)
	var before: Callable = m.post_draw
	m.post_draw = func(vis: Visualizer) -> void:
		var st: Variant = m.menu.item_state("label_rate_text")
		if st != null and m.menu.switch.visible and bb.size.x > 0.0:
			var tb := m.menu.item_box("label_rate_text")
			var col: Color = st.color
			var font := BmFont.get_font("map_medium")
			var dim := Color(col.r, col.g, col.b, col.a * 0.75)
			var rs := rows()
			for i in rs.size():
				var y := tb.position.y + 4.0 + i * ROW_H
				OptionsScreen.fit_label(vis, Rect2(tb.position.x, y, COL2 - 6.0, ROW_H), font, rs[i][0], 7, dim)
				OptionsScreen.fit_label(vis, Rect2(tb.position.x + COL2, y, 172.0, ROW_H), font, rs[i][1], 7, col)
			# the general right of the list, between the title and the buttons, fading with the text
			var rect := Rect2(tb.position.x + 290.0, tb.position.y + 4.0, 118.0, 140.0)
			var sc := minf(rect.size.x / bb.size.x, rect.size.y / bb.size.y)
			var q := []
			SpriteDraw.flatten_live(flow.menus_scene, closeup, Transform2D(0.0, Vector2(sc, sc), 0.0,
				rect.get_center() - bb.get_center() * sc), col, q, {"@depth": true})
			vis._begin(Visualizer.IDENTITY, "AbstractMenu::Draw")
			vis._quads(q, MenuScreen.SCREEN2)
		before.call(vis)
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
