## The original's Options menu (imf::OptionsMenu, Menus/menus.bin menu_options; ctor 0x3531a8, Menus::StartOptionsMenu
## 0x27b024 with method 1), opened by the main menu's Options button, and the PC's settings as more pages of it.
##
## The original (evidence B: build/oracle/draws/boot_options_*.json, tools/oracle/draw_frames.py boot --name
## boot_options --taps 400:button_options,500:button_mainmenu; C: the decompile):
##   - labels in the menu's item order label_mainmenu "Back" (white_menu_medium, SetText alignment 7),
##     label_musicvolume "Music Volume" (map_medium, 0), label_sfxvolume "Sound Volume" (0), label_resetprogress
##     "Reset progress" (3), label_version "Build %1%" with the Version setting, "v1.0.4" (map_small, 6), label_title
##     "Options" (map_title, 7); panel_options with the nine menubg fills (border 36);
##   - two SliderMenuItems: slider_musicvolume (the soldier chip) and slider_soundvolume (the red chip). The knob
##     (sub-sprite "knob") stands at the slider's "range" polygon (two points, 0..178 units) at the value
##     (SetSliderValue 0x3656e0: clamped to 0..1); a finger that comes down on the knob's bounds presses it, a held one
##     moves it to its projection on the range, and the release sends the value (SliderMenuItem::Input 0x365b44,
##     OnReleased -> OnMusicChanged / OnSoundChanged: AudioHandler's master volume). The values come from the
##     MusicVolume and SoundVolume settings (a new install: 0.5 and 0.8, the oracle's knobs);
##   - Back (OnBackPressed 0x352a04): the two volumes saved, then Menus::StartMainMenu;
##   - Reset progress (OnResetPressed 0x352bd8): a native Yes / No box (menu_options_reset_title, _message, _button_yes,
##     _button_no); Yes -> Menus::ResetProgress (SessionSystem::CheatResetProgress). The port draws the box in the
##     game's own dialog art (menu_rate, as the cheats are) over the options menu, which stays.
##
## PC play (Pc.on) adds two pages to this same menu: Picture (window mode, size, VSync, frame-rate cap, monitor, HD art,
## widescreen) and Keys (edge scrolling, key hints, the controls guide, every key binding with its mouse alternative,
## rebindable, and a reset). The pages are tabs in the title row; on them the original's sliders, Reset and version are
## hidden and the rows are drawn with the menu's own lettering and its slider art (the track and the soldier chip,
## smaller) as switches. Without Pc.on the menu is the original's only.
class_name OptionsScreen
extends RefCounted

const ORDER := ["label_mainmenu", "label_musicvolume", "label_sfxvolume", "label_resetprogress", "label_version", "label_title"]
const PAGE_ITEMS := ["$59$", "$61$", "label_musicvolume", "label_sfxvolume", "slider_soundvolume", "slider_musicvolume",
	"button_resetprogress", "label_version"]
const TABS := ["Game", "Picture", "Keys"]
const ROWS := 7  # rows a page shows
const ROW_H := 18.0
const GOLD := Color(1.0, 0.83, 0.25, 1.0)

var flow: GameFlow
var screen: MenuScreen
var scene: SceneFile
const WHEEL_REACH := 16.0  # how near a slider's line the pointer must be for the wheel to move it (screen units)
var music := 0.5  # OptionsMenu+0x84
var sound := 0.8  # +0x80
var sliders := {}  # item -> {"value", "pressed"}
var page := 0
var confirm: MenuScreen = null  # the Reset progress box
var on_back: Callable
## keyboard: the focused row (-1: the tabs), the key slot (0, 1) on a Keys row; the Keys page's first shown row
var row := 0
var slot := 0
var scroll := 0
var capture := []  # [action, slot] while waiting for a key or a mouse button
var _drag := -1  # the Picture / Keys row whose switch a finger holds
var _clocks := {}


static func make(f: GameFlow, back: Callable) -> OptionsScreen:
	var o := OptionsScreen.new()
	o.flow = f
	o.on_back = back
	o.scene = f.menus_scene
	var m := MenuScreen.make(o.scene, "menu_options", ORDER)
	o.screen = m
	m.panel = "panel_options"
	m.panel_grow = 18.0
	m.label("label_mainmenu", "white_menu_medium", f.t("menu_options_back"), 7)
	m.label("label_resetprogress", "map_medium", f.t("menu_options_reset"), 3)
	m.label("label_title", "map_title", f.t("menu_options_title"), 7)
	m.label("label_musicvolume", "map_medium", f.t("menu_options_musicvolume"), 0)
	m.label("label_sfxvolume", "map_medium", f.t("menu_options_soundvolume"), 0)
	m.label("label_version", "map_small", f.t("menu_options_version").replace("%1%", "v1.0.4"), 6)
	m.button("button_mainmenu", o._back)
	m.button("button_resetprogress", o._reset_pressed)
	# the SoundVolume / MusicVolume settings (Pc keeps them; the original's defaults without it)
	if Pc.on or Pc.phone:
		o.music = float(Pc.get_s("music"))
		o.sound = float(Pc.get_s("sound"))
	o.sliders = {"slider_soundvolume": {"value": o.sound, "pressed": false}, "slider_musicvolume": {"value": o.music, "pressed": false}}
	for sl in o.sliders:
		o._set_value(sl, o.sliders[sl].value)
	m.on_input = o.input
	m.on_update = o._update
	m.post_draw = o._draw
	if Pc.on:
		m.on_key = o.key
	m.start_intro()
	return o


# ---- the original's sliders ----------------------------------------------------------------------------------

## SliderMenuItem::SetSliderValue: clamped to 0..1, the knob at that point of the range (its local offset).
func _set_value(sl: String, v: float) -> void:
	v = clampf(v, 0.0, 1.0)
	sliders[sl].value = v
	var r := _range_local(sl)
	for n in screen.menu.items(sl):
		n.set_pos_all("knob", r[0].lerp(r[1], v))


## The slider's "range" polygon marker (its two points) in the slider's own units.
func _range_local(sl: String) -> Array:
	var st: Variant = screen.menu.item_state(sl, false)
	var def := String(st.node.def_name) if st != null else "slider_blackchip"
	var pts := scene.shape_points(def, "range")
	if pts.size() < 2:
		return [Vector2.ZERO, Vector2(178, 0)]
	return [pts[0], pts[1]]


## The range in screen units, where the slider stands now.
func _range_screen(sl: String) -> Array:
	var st: Variant = screen.menu.item_state(sl, false)
	var r := _range_local(sl)
	if st == null:
		return r
	return [st.xf * r[0], st.xf * r[1]]


## The knob's bounds (the item's polygon, AbstractMenuItem::UpdatePolygon over the sub-sprite's "bounds" marker).
func _knob_box(sl: String) -> Rect2:
	var st: Variant = screen.menu.item_state(sl, false)
	if st == null:
		return Rect2()
	var k: Variant = screen.menu._find_state(st.node, st.xf, Color.WHITE, "knob", false)
	if k == null:
		return Rect2()
	var pts := scene.shape_points(String(k.node.def_name), "bounds")
	if pts.is_empty():
		return Rect2()
	var r := Rect2(k.xf * pts[0], Vector2.ZERO)
	for p in pts:
		r = r.expand(k.xf * p)
	return r


## SliderMenuItem::Input: a finger that comes down on the knob presses it (consumed); while pressed the value follows
## the finger's projection on the range; the release sends it (OnActivate: the menu's OnMusicChanged / OnSoundChanged).
func _slider_input(sl: String, gi: Dictionary) -> bool:
	var st: Dictionary = sliders[sl]
	if gi.down:
		if not st.pressed:
			if gi.began and _knob_box(sl).has_point(gi.down_pos):
				st.pressed = true
				return true
		else:
			var r := _range_screen(sl)
			var d: Vector2 = r[1] - r[0]
			var t: float = (gi.down_pos - r[0]).dot(d) / d.length_squared() if d.length_squared() > 0.0 else 0.0
			_set_value(sl, t)
	if gi.up and st.pressed:
		st.pressed = false
		_slider_done(sl)
	return false


func _slider_done(sl: String) -> void:
	if sl == "slider_musicvolume":
		music = sliders[sl].value
	else:
		sound = sliders[sl].value
	if Pc.on or Pc.phone:
		Pc.s.music = music
		Pc.s.sound = sound
		Pc.apply_audio()


# ---- input ---------------------------------------------------------------------------------------------------

## OptionsMenu's input: the Reset box alone while it is open; else the tabs and the PC page's rows, the sliders, the
## buttons (AbstractMenu::Input in the item order).
func input(gi: Dictionary) -> bool:
	if confirm != null:
		return confirm.input(gi)
	if Pc.on and _tabs_input(gi):
		return true
	if page == 0:
		var used := false
		for sl in ["slider_soundvolume", "slider_musicvolume"]:
			used = _slider_input(sl, gi) or used
		return screen.own_input(gi) or used
	_rows_input(gi)
	return screen.own_input(gi)


func _tabs_input(gi: Dictionary) -> bool:
	if not gi.tap or not screen.menu.switch.visible or screen.menu.anim == GameMenu.OUTRO:
		return false
	for i in TABS.size():
		if _tab_box(i).has_point(gi.tap_pos):
			capture = []
			_keyboard = false
			show_page(i)
			row = -1
			return true
	return false


## The page shown: 0 the original's, 1 Picture, 2 Keys.
func show_page(p: int) -> void:
	page = p
	for it in PAGE_ITEMS:
		screen.menu.set_visible(it, p == 0)
		if screen.buttons.has(it):
			screen.buttons[it].hidden = p != 0
	scroll = 0
	_drag = -1


func _back() -> void:
	if confirm != null:
		return
	# OnBackPressed: the volumes saved, then the main menu
	if Pc.on or Pc.phone:
		Pc.s.music = music
		Pc.s.sound = sound
		Pc.save()
	if on_back.is_valid():
		on_back.call()


# ---- Reset progress: the native Yes / No box, in the game's dialog art ---------------------------------------

func _reset_pressed() -> void:
	# the message centred under the Reset progress button's own picture (button_resetprogress_gfx); No and Yes as
	# round buttons in the panel's bottom corners: No with the menus' Exit icon (the yellow cross), Yes with the
	# in-game Yes button's tick (MessageBox)
	confirm = MessageBox.make(flow, flow.t("menu_options_reset_title"), flow.t("menu_options_reset_message"),
		["m", "button_resetprogress_gfx"], [
			["button_dontrate", RoundButton.make("menu", "menubutton_exit_gfx", flow.t("menu_options_reset_button_no")), _confirm_done.bind(false)],
			["button_rate", RoundButton.make("glyph", "button_check_gfx", flow.t("menu_options_reset_button_yes"), true), _confirm_done.bind(true)],
		], "button_dontrate")
	_confirm_focus = "button_dontrate"


## ResetMessageCallback(1) -> Menus::ResetProgress; the box closes, the options menu stays.
func _confirm_done(yes: bool) -> void:
	if yes:
		flow.save.reset_progress()
	confirm = null


func _update(dt: float) -> void:
	if confirm != null:
		confirm.update(dt)


# ---- drawing -------------------------------------------------------------------------------------------------

func _draw(vis: Visualizer) -> void:
	if Pc.on and screen.menu.switch.visible:
		_draw_pc(vis)
	if confirm != null:
		vis.ops.append(["pbegin", 1, Visualizer.IDENTITY])
		vis.ops.append(["prect", [-11.0, -11.0, 491.0, 332.0], Visualizer.c32(Color(0, 0, 0, 0.5))])
		confirm.draw(vis)


## The panel's corner where it stands now (it slides with the intro and outro); the rows are placed from it.
func _origin() -> Vector2:
	return screen.menu.item_box("panel_options").position


func _tab_box(i: int) -> Rect2:
	var o := _origin()
	var xs := [117.0, 160.0, 214.0]
	var ws := [40.0, 52.0, 40.0]
	return Rect2(o.x + xs[i], o.y + 3.0, ws[i], 20.0)


func _row_box(i: int) -> Rect2:
	var o := _origin()
	return Rect2(o.x + 12.0, o.y + 33.0 + ROW_H * i, 228.0, ROW_H)


func _col() -> Color:
	return screen.menu.item_color("label_title")


func _draw_pc(vis: Visualizer) -> void:
	var col := _col()
	if col.a <= 0.0:
		return
	var mid := BmFont.get_font("map_medium")
	for i in TABS.size():
		var c := col if i == page else Color(col.r, col.g, col.b, col.a * 0.45)
		if row == -1 and i == page and _keyboard:
			c = GOLD * Color(1, 1, 1, col.a)
		vis._label_at(_tab_box(i), mid, TABS[i], 0, c, MenuScreen.SCREEN2)
	if page == 0:
		if _keyboard and row >= 0:
			_draw_page0_focus(vis, col)
		return
	var rows := _rows()
	var q := []
	for i in ROWS:
		var k := scroll + i
		if k >= rows.size():
			break
		_draw_row(vis, rows[k], _row_box(i), col, k == row, q)
	if not q.is_empty():
		vis._begin(Visualizer.IDENTITY, "AbstractMenu::Draw")
		vis._quads(q, MenuScreen.SCREEN2)
	var o := _origin()
	var small := BmFont.get_font("map_small")
	var dim := Color(col.r, col.g, col.b, col.a * 0.7)
	if page == 2 or rows.size() > ROWS:
		fit_label(vis, Rect2(o.x + 12.0, o.y + 164.0, 50.0, 16.0), small, "%d-%d of %d" % [scroll + 1, mini(scroll + ROWS, rows.size()), rows.size()], 7, dim)
		var hint := "Click a row or its switch, the wheel scrolls"
		if page == 2:
			hint = "Press a key or mouse button (Esc: cancel)" if not capture.is_empty() else "Click a key to change it, right-click clears it"
		fit_label(vis, Rect2(o.x + 66.0, o.y + 164.0, 174.0, 16.0), small, hint, 3, dim)
	else:
		fit_label(vis, Rect2(o.x + 12.0, o.y + 164.0, 228.0, 16.0), small, "Click a row or its switch, or use the arrow keys and Enter", 0, dim)


## Page 0 with the keyboard: the focused item's label in gold.
func _draw_page0_focus(vis: Visualizer, col: Color) -> void:
	var item: String = ["label_musicvolume", "label_sfxvolume", "label_resetprogress"][clampi(row, 0, 2)]
	var l: Array = screen.labels[item]
	vis._label_at(screen.menu.item_box(item), BmFont.get_font(l[0]), l[1], l[2], GOLD * Color(1, 1, 1, col.a), MenuScreen.SCREEN2)


# ---- the PC pages' rows --------------------------------------------------------------------------------------
## A row: {"kind": "choice", "label", "values": [names], "index", "set": Callable(i), "enabled"}
##        {"kind": "button", "label", "value", "do": Callable}
##        {"kind": "key", "action", "label", "mouse"}
##        {"kind": "header", "label"}

var _keyboard := false  # the arrows were used: the focus is shown
var _btn_down := ""  # the button row a finger is down on (its pressed look)
var _row_buttons := {}  # a button row's label -> its RoundButton


## A button row's round button: Show (the controls guide) with the won menu's Continue glyph, Defaults with its Play
## Again glyph.
func _row_button(r: Dictionary) -> RoundButton:
	if not _row_buttons.has(r.label):
		var g := "button_playagain_gfx" if r.value == "Defaults" else "button_continue_gfx"
		var rb := RoundButton.make("glyph", g, String(r.value), false, 0.55)
		rb.font = "map_medium"
		_row_buttons[r.label] = rb
	return _row_buttons[r.label]


func _rows() -> Array:
	return _picture_rows() if page == 1 else _key_rows()


func _onoff(label: String, key: String) -> Dictionary:
	var f := func(i: int) -> void: Pc.set_s(key, i == 1)
	return {"kind": "choice", "label": label, "values": ["Off", "On"], "index": 1 if Pc.get_s(key) else 0, "set": f, "enabled": true}


func _picture_rows() -> Array:
	var w := _window()
	var out := []
	out.append({"kind": "choice", "label": "Window mode", "values": ["Windowed", "Borderless", "Exclusive fullscreen"],
		"index": int(Pc.get_s("window_mode")), "set": func(i: int) -> void: Pc.set_s("window_mode", i), "enabled": true})
	# the size row follows the mode: the windowed sizes; Borderless: the monitor's own resolution, which it cannot change;
	# Exclusive fullscreen: its resolutions
	var mode := int(Pc.get_s("window_mode"))
	if mode == 1:
		var nat := Pc.native_size(w)
		out.append({"kind": "choice", "label": "Resolution", "values": ["%d x %d (screen)" % [nat[0], nat[1]]], "index": 0,
			"set": func(_i: int) -> void: pass, "enabled": false})
	else:
		var sizes := Pc.sizes_for(w) if mode == 0 else Pc.fullscreen_sizes(w)
		var cur := Pc.window_size(w) if mode == 0 else Pc.fullscreen_size(w)
		var si := maxi(0, sizes.find(cur))
		var key := "window_size" if mode == 0 else "fs_size"
		out.append({"kind": "choice", "label": "Window size" if mode == 0 else "Resolution",
			"values": sizes.map(func(z): return "%d x %d" % [z[0], z[1]]),
			"index": si, "set": func(i: int) -> void: Pc.set_s(key, sizes[i]), "enabled": true})
	out.append(_onoff("VSync", "vsync"))
	var caps := Pc.FPS_CAPS
	out.append({"kind": "choice", "label": "Frame rate cap", "values": caps.map(func(c): return "Unlimited" if c == 0 else str(c)),
		"index": maxi(0, caps.find(int(Pc.get_s("fps_cap")))), "set": func(i: int) -> void: Pc.set_s("fps_cap", caps[i]), "enabled": true})
	out.append(_onoff("Smooth motion", "smooth"))
	var n := DisplayServer.get_screen_count()
	if n > 1:
		var names := []
		for i in n:
			names.append("Screen %d" % (i + 1))
		out.append({"kind": "choice", "label": "Monitor", "values": names, "index": w.current_screen if w != null else 0,
			"set": func(i: int) -> void: Pc.set_s("monitor", i), "enabled": true})
	out.append(_onoff("HD art", "hd"))
	out.append(_onoff("Widescreen", "wide"))
	return out


func _key_rows() -> Array:
	var out := []
	out.append(_onoff("Edge scrolling", "edge_scroll"))
	out.append(_onoff("Key hints", "key_hints"))
	var guide := func() -> void: flow.show_controls_guide()
	var defaults := func() -> void: Pc.reset_keys()
	out.append({"kind": "button", "label": "Controls guide", "value": "Show", "do": guide})
	out.append({"kind": "button", "label": "All keys", "value": "Defaults", "do": defaults})
	out.append({"kind": "header", "label": "Action"})
	for a in Pc.ACTIONS:
		out.append({"kind": "key", "action": a[0], "label": a[1], "mouse": Pc.mouse_alt(a[0])})
	return out


func _draw_row(vis: Visualizer, r: Dictionary, box: Rect2, col: Color, focused: bool, q: Array) -> void:
	var mid := BmFont.get_font("map_medium")
	var small := BmFont.get_font("map_small")
	var on: bool = r.get("enabled", true)
	var c := col if on else Color(col.r, col.g, col.b, col.a * 0.4)
	var fc := GOLD * Color(1, 1, 1, col.a) if focused and _keyboard else c
	match r.kind:
		"header":
			var d := Color(col.r, col.g, col.b, col.a * 0.6)
			vis._label_at(Rect2(box.position.x, box.position.y, 92.0, box.size.y), small, "Action", 7, d, MenuScreen.SCREEN2)
			vis._label_at(Rect2(box.position.x + 92.0, box.position.y, 44.0, box.size.y), small, "Key", 0, d, MenuScreen.SCREEN2)
			vis._label_at(Rect2(box.position.x + 136.0, box.position.y, 44.0, box.size.y), small, "Key 2", 0, d, MenuScreen.SCREEN2)
			vis._label_at(Rect2(box.position.x + 180.0, box.position.y, 48.0, box.size.y), small, "Mouse", 0, d, MenuScreen.SCREEN2)
		"key":
			vis._label_at(Rect2(box.position.x, box.position.y, 92.0, box.size.y), small, r.label, 7, fc, MenuScreen.SCREEN2)
			for i in 2:
				var t := Pc.key_name(Pc.keys[r.action][i])
				var kc := c
				if capture == [r.action, i]:
					t = "..." if (Time.get_ticks_msec() / 400) % 2 == 0 else "?"
					kc = GOLD * Color(1, 1, 1, col.a)
				elif focused and _keyboard and slot == i:
					kc = GOLD * Color(1, 1, 1, col.a)
					t = "[ %s ]" % (t if t != "" else "-")
				elif t == "":
					t = "-"
					kc = Color(col.r, col.g, col.b, col.a * 0.4)
				fit_label(vis, Rect2(box.position.x + 92.0 + 44.0 * i, box.position.y, 44.0, box.size.y), small, t, 0, kc)
			fit_label(vis, Rect2(box.position.x + 180.0, box.position.y, 48.0, box.size.y), small, r.mouse, 0,
				Color(col.r, col.g, col.b, col.a * 0.7))
		"button":
			vis._label_at(Rect2(box.position.x, box.position.y, 120.0, box.size.y), mid, r.label, 7, c, MenuScreen.SCREEN2)
			# the action as a small round button at the row's right end (RoundButton): its glyph in the in-game glass,
			# its name beside it; pressed while a finger is down on the row, ringed for the keyboard and the pointer
			var rb := _row_button(r)
			var w := RoundButton.D * rb.size + RoundButton.GAP * rb.size + rb.label_width()
			rb.centre = Vector2(box.end.x - w + RoundButton.D * rb.size * 0.5, box.get_center().y)
			var stt := "idle"
			if _btn_down == r.label:
				stt = "pressed"
			elif focused and _keyboard:
				stt = "active"
			elif rb.hovered() or (Pc.on and box.has_point(Pc.pointer)):
				stt = "hover"
			rb.draw_bubble(q, c, stt)
			rb.draw_label(vis, c, stt)
		"choice":
			vis._label_at(Rect2(box.position.x, box.position.y, 100.0, box.size.y), mid, r.label, 7, fc, MenuScreen.SCREEN2)
			var vals: Array = r.values
			fit_label(vis, Rect2(box.position.x + 100.0, box.position.y, 58.0, box.size.y), small, String(vals[r.index]), 3, fc)
			# the switch: the options menu's slider track and soldier chip, smaller; the chip at the value's notch
			var tr := _track_rect(box)
			var t := float(r.index) / float(maxi(vals.size() - 1, 1))
			_art(q, "slider_options_gfx", tr, c)
			var kx := tr.position.x + 4.0 + (tr.size.x - 8.0) * t
			_art(q, "slider_blackchip_button", Rect2(kx - 9.0, tr.get_center().y - 7.5, 18.0, 15.0), c)


func _track_rect(box: Rect2) -> Rect2:
	return Rect2(box.position.x + 168.0, box.position.y + box.size.y * 0.5 - 2.5, 60.0, 5.0)


## A label on one line, shrunk to fit its box when it is wider (long key names, the hints): laid out in a box wide
## enough not to wrap, then scaled about its centre, which is put where the alignment (0 centre, 3 right, 7 left) wants.
static func fit_label(vis: Visualizer, box: Rect2, font: BmFont, t: String, align: int, c: Color) -> void:
	var w := font.text_width(t)
	var sc := minf(1.0, (box.size.x - 2.0) / w) if w > 0.0 else 1.0
	var half := w * sc * 0.5
	var cx := box.get_center().x
	if align == 3:
		cx = box.end.x - half
	elif align == 7:
		cx = box.position.x + half
	var bw := maxf(box.size.x, w + 8.0)
	vis._label_at(Rect2(cx - bw * 0.5, box.position.y, bw, box.size.y), font, t, 0, c, MenuScreen.SCREEN2, -1, sc)


## A sprite of the menu's scene fitted (aspect kept, centred) into a rect, as quads.
func _art(q: Array, def: String, rect: Rect2, c: Color) -> void:
	if not _clocks.has(def):
		var clk := SpriteClock.make(scene, def)
		clk.update(0.0, true)
		var probe := []
		SpriteDraw.flatten_live(scene, clk, Transform2D.IDENTITY, Color.WHITE, probe, {"@depth": true})
		var bb := Rect2()
		var first := true
		for e in probe:
			var r: Rect2 = e[1]
			var og: Vector2 = e[2]
			var m: Transform2D = e[3]
			for p in [-og, -og + Vector2(r.size.x, 0), -og + r.size, -og + Vector2(0, r.size.y)]:
				var w: Vector2 = m * p
				if first:
					bb = Rect2(w, Vector2.ZERO)
					first = false
				else:
					bb = bb.expand(w)
		_clocks[def] = [clk, bb]
	var clk: SpriteClock = _clocks[def][0]
	var bb: Rect2 = _clocks[def][1]
	if bb.size.x <= 0.0 or bb.size.y <= 0.0:
		return
	var s := minf(rect.size.x / bb.size.x, rect.size.y / bb.size.y)
	var off := rect.get_center() - bb.get_center() * s
	SpriteDraw.flatten_live(scene, clk, Transform2D(0.0, Vector2(s, s), 0.0, off), c, q, {"@depth": true})


func _window() -> Window:
	var ml := Engine.get_main_loop()
	return (ml as SceneTree).root if ml is SceneTree else null


## The rows' mouse input: a tap on a row's label steps its value, on its switch sets the notch under the finger (and a
## finger held on the switch drags it); on a key slot starts waiting for a key; on a button row runs it.
func _rows_input(gi: Dictionary) -> void:
	if not screen.menu.switch.visible or screen.menu.anim == GameMenu.OUTRO:
		return
	var rows := _rows()
	if gi.down and gi.began:
		_drag = -1
		_btn_down = ""
		for i in ROWS:
			var k := scroll + i
			if k < rows.size() and rows[k].kind == "button" and _row_box(i).has_point(gi.down_pos):
				_btn_down = rows[k].label
		for i in ROWS:
			var k := scroll + i
			if k < rows.size() and rows[k].kind == "choice" and _track_rect(_row_box(i)).grow(6.0).has_point(gi.down_pos):
				_drag = k
	if gi.down and _drag >= 0:
		var i := _drag - scroll
		if i >= 0 and i < ROWS:
			var r: Dictionary = rows[_drag]
			var tr := _track_rect(_row_box(i))
			var t := clampf((gi.down_pos.x - tr.position.x - 4.0) / (tr.size.x - 8.0), 0.0, 1.0)
			var n: int = r.values.size()
			var idx := roundi(t * (n - 1))
			if idx != r.index and r.enabled:
				r.set.call(idx)
		return
	if gi.up:
		_drag = -1
		_btn_down = ""
	if not gi.tap:
		return
	capture = []  # a left click waiting for a key or button cancels the wait (on a key slot below it waits again)
	for i in ROWS:
		var k := scroll + i
		if k >= rows.size() or not _row_box(i).has_point(gi.tap_pos):
			continue
		var r: Dictionary = rows[k]
		_keyboard = false
		row = k
		match r.kind:
			"choice":
				if r.enabled and not _track_rect(_row_box(i)).grow(6.0).has_point(gi.tap_pos):
					r.set.call((r.index + 1) % r.values.size())
			"button":
				r.do.call()
			"key":
				var x: float = gi.tap_pos.x - _row_box(i).position.x
				if x >= 92.0 and x < 180.0:
					slot = 0 if x < 136.0 else 1
					capture = [r.action, slot]
		return


## The key slot under a screen point on the Keys page, as [action, slot], or [] (also while a box or another page covers it).
func slot_at(p: Vector2) -> Array:
	if page != 2 or confirm != null:
		return []
	var rows := _rows()
	for i in ROWS:
		var k := scroll + i
		if k < rows.size() and rows[k].kind == "key" and _row_box(i).has_point(p):
			var x: float = p.x - _row_box(i).position.x
			if x >= 92.0 and x < 180.0:
				return [rows[k].action, 0 if x < 136.0 else 1]
	return []


## A right click at a screen point (PC) when no slot waits for a button: on a key slot it clears it; else it is Back.
## True when used here. (While a slot waits, a right click is bound: main.gd gives it to mouse_event.)
func right_click(p: Vector2) -> bool:
	if confirm != null:
		_confirm_done(false)
		return true
	var at := slot_at(p)
	if not at.is_empty():
		Pc.rebind(at[0], at[1], null)
		return true
	return false


## The wheel over the menu (PC): the Keys page scrolls.
func wheel(d: int) -> void:
	if page == 1 or page == 2:
		scroll = clampi(scroll + d, 0, maxi(0, _rows().size() - ROWS))
	elif page == 0 and confirm == null:
		# a volume slider under the pointer moves a twentieth per notch (up louder), as dragging its knob does
		for sl in sliders:
			var r := _range_screen(sl)
			if Geometry2D.get_closest_point_to_segment(Pc.pointer, r[0], r[1]).distance_to(Pc.pointer) <= WHEEL_REACH:
				_set_value(sl, float(sliders[sl].value) - 0.05 * d)
				_slider_done(sl)
				return


## A key while a slot waits for one: Esc cancels, any other key is bound (a conflict swaps). True when used.
func key_event(e: InputEventKey) -> bool:
	if capture.is_empty():
		return false
	var b: Variant = Pc.bind_of(e)
	if b == null:
		return true
	if b.k == KEY_ESCAPE and not b.alt and not b.ctrl:
		capture = []
		return true
	Pc.rebind(capture[0], capture[1], b)
	capture = []
	return true


## A mouse button's press while a slot waits: any button but the left one is bound (a conflict swaps), with the
## modifiers held. True when used.
func mouse_event(e: InputEventMouseButton) -> bool:
	if capture.is_empty():
		return false
	var b: Variant = Pc.bind_of_mouse(e)
	if b == null:
		return false
	Pc.rebind(capture[0], capture[1], b)
	capture = []
	return true


## The keyboard's menu actions on this menu (MenuScreen.on_key): up / down move between the tabs and the rows, left /
## right change the value, switch tabs or pick a key slot, Enter changes or activates, page up / down scroll.
func key(a: String) -> bool:
	if confirm != null:
		match a:
			"back":
				_confirm_done(false)
			"confirm":
				pass  # Yes / No are picked with left / right, then Enter (below)
		return _confirm_key(a)
	_keyboard = true
	var rows := _rows() if page != 0 else [{"kind": "slider"}, {"kind": "slider"}, {"kind": "button"}]
	match a:
		"menu_up":
			row = maxi(row - 1, -1)
			if row >= 0 and row < rows.size() and rows[row].kind == "header":
				row -= 1
		"menu_down":
			row = mini(row + 1, rows.size() - 1)
			if rows[row].kind == "header":
				row = mini(row + 1, rows.size() - 1)
		"menu_left", "menu_right":
			var d := -1 if a == "menu_left" else 1
			if row == -1:
				show_page(posmod(page + d, TABS.size()))
				row = -1
			elif page == 0:
				if row < 2:
					var sl := "slider_musicvolume" if row == 0 else "slider_soundvolume"
					_set_value(sl, sliders[sl].value + 0.1 * d)
					_slider_done(sl)
			else:
				var r: Dictionary = rows[row]
				if r.kind == "choice" and r.enabled:
					r.set.call(clampi(r.index + d, 0, r.values.size() - 1))
				elif r.kind == "key":
					slot = clampi(slot + d, 0, 1)
		"confirm":
			if row == -1:
				show_page((page + 1) % TABS.size())
				row = -1
			elif page == 0:
				if row == 2:
					_reset_pressed()
			else:
				var r: Dictionary = rows[row]
				match r.kind:
					"choice":
						if r.enabled:
							r.set.call((r.index + 1) % r.values.size())
					"button":
						r.do.call()
					"key":
						capture = [r.action, slot]
		"page_up":
			if page == 0:
				return true
			wheel(-ROWS + 1)
			row = maxi(row - ROWS + 1, 0)
		"page_down":
			if page == 0:
				return true
			wheel(ROWS - 1)
			row = mini(row + ROWS - 1, rows.size() - 1)
		"back":
			_back()
		_:
			return false
	# keep the focused row in view
	if page >= 1 and row >= 0:
		if row < scroll:
			scroll = row
		elif row >= scroll + ROWS:
			scroll = row - ROWS + 1
	return true


var _confirm_focus := "button_dontrate"


func _confirm_key(a: String) -> bool:
	if confirm == null:
		return true
	match a:
		"menu_left", "menu_up":
			_confirm_focus = "button_dontrate"
		"menu_right", "menu_down":
			_confirm_focus = "button_rate"
		"confirm":
			_confirm_done(_confirm_focus == "button_rate")
			return true
	confirm.set_focus(_confirm_focus)
	return true
