## PC play: a dialog choice drawn as one of the game's own round buttons, where the port's dialogs (the controls guide,
## the Reset progress box, the best scores' pages, the Keys page's Show / Defaults) had only a line of text. Nothing new
## is painted: the button is put together from the original's pieces, in the original's own layouts.
##
## Two kinds of bubble:
##   - "menu": one of the menus' glass buttons with its icon painted in (menubutton_*_gfx, as the main menu's Options and
##     Exit), with the menus' round-button layout (button_mainmenu, button_options: menubutton_shadow_gfx under it,
##     button_active_gfx's white ring over it while pressed);
##   - "glyph": the in-game round button (Sprites/ingame.bin button_gfx, the trail pop-up's and the Delete button's empty
##     glass) with one of the in-game yellow glyphs in it (button_check_gfx of button_yes, button_continue_gfx and
##     button_playagain_gfx of the won menu), put together as trailbutton_cancel puts button_gfx and icon_cancel_gfx:
##     the glyph centred in the glass, button_shadow_gfx under it, button_active_gfx over it while pressed.
## The label beside it is the menus' button lettering (white_menu_medium, as Back / Buy stars) or, for small row
## buttons, the page's own (map_medium).
##
## States: idle; under the mouse pointer: the white ring at 0.7 and the bubble 4 % larger; pressed or the keyboard's
## highlight: the ring at full strength (the original's "active" look, MenuScreen.focus) and, pressed, the bubble 8 %
## larger (as the in-game Yes / No buttons grow while held); disabled: dimmed and taking no input.
class_name RoundButton
extends RefCounted

const D := 32.0  # the bubble's diameter at scale 1 (menubutton_*_gfx: 64 px, the menus' 2x art)
const GAP := 7.0  # bubble to label

var kind := "menu"  # "menu" or "glyph"
var icon := ""  # menubutton_*_gfx (menu) or the in-game glyph's def (glyph)
var mirror := false  # the glyph mirrored (a "previous" arrow from the continue glyph)
var text := ""
var font := "white_menu_medium"
var icon_right := false  # the label left of the bubble (Buy stars, Continue), else right of it (Back)
var size := 1.0  # the bubble's scale (1: the menus' buttons)
var centre := Vector2.ZERO  # the bubble's centre, set by the owner each frame (it moves with its panel)

static var _bounds := {}  # "scene|def" -> [SpriteClock, Rect2 bounds at its first frame]


static func make(k: String, icon_def: String, label: String, right := false, sz := 1.0) -> RoundButton:
	var b := RoundButton.new()
	b.kind = k
	b.icon = icon_def
	b.text = label
	b.icon_right = right
	b.size = sz
	return b


static func menus() -> SceneFile:
	return SceneFile.open("Menus/menus.bin")


static func ingame() -> SceneFile:
	return SceneFile.open("Sprites/ingame.bin")


func _font() -> BmFont:
	return BmFont.get_font(font)


func label_width() -> float:
	return _font().text_width(text)


## The area that takes the mouse: the bubble and its label.
func box() -> Rect2:
	var r := D * 0.5 * size
	var h := D * size + 4.0
	var w := 2.0 * r + (GAP * size + label_width() if text != "" else 0.0)
	var x := centre.x - r if not icon_right else centre.x + r - w
	return Rect2(x - 2.0, centre.y - h * 0.5, w + 4.0, h)


## Whether the pointer (PC) is over the button.
func hovered() -> bool:
	return Pc.on and box().has_point(Pc.pointer)


static func _tint(col: Color, state: String) -> Color:
	if state == "disabled":
		return Color(col.r * 0.55, col.g * 0.55, col.b * 0.55, col.a * 0.6)
	return col


## The bubble as quads (into q), in the menu's colour col (its alpha: the menu's fade).
## state: "idle", "hover", "active" (the keyboard's), "pressed", "disabled".
func draw_bubble(q: Array, col: Color, state: String) -> void:
	if col.a <= 0.0:
		return
	var c := _tint(col, state)
	var s := size * (1.08 if state == "pressed" else (1.04 if state == "hover" else 1.0))
	var at := centre
	if kind == "menu":
		# button_mainmenu's pieces about the icon's centre: the shadow (-4, -3) at 0.85 of 111 px, the icon (3, 2)
		_fit(q, "m", "menubutton_shadow_gfx", at + Vector2(0.6, 2.6) * s, 47.2 * s, c)
		_fit(q, "m", icon, at, D * s, c)
	else:
		# trailbutton_cancel's pieces: the shadow (92 px, alpha 0.6) 1.5 lower, the glass (76 px), the glyph centred
		_fit(q, "i", "button_shadow_gfx", at + Vector2(0.0, 1.5) * s, 46.0 * s * D / 38.0, Color(c.r, c.g, c.b, c.a * 0.6))
		_fit(q, "i", "button_gfx", at, D * s, c)
		_fit(q, "i", icon, at, D * 0.7 * s, c, mirror)
	if state in ["hover", "active", "pressed"]:
		# button_active_gfx: (0.5, -0.5) at 0.8 of 92 px about the menus' icon, the same ring about the glass
		_fit(q, "m", "button_active_gfx", at, D * 1.15 * s, c if state != "hover" else Color(c.r, c.g, c.b, c.a * 0.7))


## The label beside the bubble.
func draw_label(vis: Visualizer, col: Color, state: String) -> void:
	if text == "" or col.a <= 0.0:
		return
	var r := D * 0.5 * size
	var w := label_width() + 8.0
	var h := D * size + 12.0
	var lx := centre.x + r + GAP * size if not icon_right else centre.x - r - GAP * size - w
	vis._label_at(Rect2(lx, centre.y - h * 0.5, w, h), _font(), text, 7 if not icon_right else 3, _tint(col, state), MenuScreen.SCREEN2)


## A sprite of the menus' ("m") or the in-game ("i") scene fitted (aspect kept) into a square of side `side` centred
## at p; flip mirrors it.
static func _fit(q: Array, sc_name: String, def: String, p: Vector2, side: float, c: Color, flip := false) -> void:
	var sc := menus() if sc_name == "m" else ingame()
	var k := sc_name + "|" + def
	if not _bounds.has(k):
		var clk := SpriteClock.make(sc, def)
		clk.update(0.0, true)
		var probe := []
		SpriteDraw.flatten_live(sc, clk, Transform2D.IDENTITY, Color.WHITE, probe, {"@depth": true})
		var bb := Rect2()
		var first := true
		for e in probe:
			var r: Rect2 = e[1]
			var og: Vector2 = e[2]
			var m: Transform2D = e[3]
			for pt in [-og, -og + Vector2(r.size.x, 0), -og + r.size, -og + Vector2(0, r.size.y)]:
				var w: Vector2 = m * pt
				if first:
					bb = Rect2(w, Vector2.ZERO)
					first = false
				else:
					bb = bb.expand(w)
		_bounds[k] = [clk, bb]
	var clk2: SpriteClock = _bounds[k][0]
	var b: Rect2 = _bounds[k][1]
	if b.size.x <= 0.0 or b.size.y <= 0.0:
		return
	var s := side / maxf(b.size.x, b.size.y)
	var sx := -s if flip else s
	var xf := Transform2D(0.0, Vector2(sx, s), 0.0, p - Vector2(b.get_center().x * sx, b.get_center().y * s))
	SpriteDraw.flatten_live(sc, clk2, xf, c, q, {"@depth": true})


# ---- a MenuScreen's choice buttons -----------------------------------------------------------------------------

## Puts round buttons on a MenuScreen's ButtonMenuItems: specs {item: RoundButton}; place: Callable() -> {item:
## Vector2 centre} (called every frame, so the buttons follow the panel's intro and outro). The items' own label and
## art are no longer drawn (their labels are dropped, the caller hides their icons); their input takes the round
## button's box (MenuScreen.button_box), and the keyboard's highlight is the button's active look.
static func attach(m: MenuScreen, specs: Dictionary, place: Callable) -> void:
	for it in specs:
		m.labels.erase("label_" + String(it).trim_prefix("button_"))
		var rb: RoundButton = specs[it]
		m.buttons[it]["box_fn"] = func() -> Rect2:
			var at: Dictionary = place.call()
			rb.centre = at.get(it, rb.centre)
			return rb.box()
	var before: Callable = m.post_draw
	m.post_draw = func(vis: Visualizer) -> void:
		if before.is_valid():
			before.call(vis)
		if not m.menu.switch.visible:
			return
		var at: Dictionary = place.call()
		var q := []
		var lab := []
		for it in specs:
			var st: Dictionary = m.buttons[it]
			if st.get("hidden", false) or m.menu.item_state(it) == null:
				continue
			var rb: RoundButton = specs[it]
			rb.centre = at.get(it, rb.centre)
			lab.append([rb, m.menu.item_color(it), state_of(m, it, rb)])
		if lab.is_empty():
			return
		# the bubbles in one batch, then their labels
		var vq := []
		for e in lab:
			e[0].draw_bubble(vq, e[1], e[2])
		vis._begin(Visualizer.IDENTITY, "AbstractMenu::Draw")
		vis._quads(vq, MenuScreen.SCREEN2)
		for e in lab:
			e[0].draw_label(vis, e[1], e[2])


static func state_of(m: MenuScreen, it: String, rb: RoundButton) -> String:
	var st: Dictionary = m.buttons[it]
	if st.get("disabled", false):
		return "disabled"
	if st.get("pressed", false):
		return "pressed"
	if m.focus == it:
		return "active"
	if rb != null and rb.hovered():
		return "hover"
	return "idle"
