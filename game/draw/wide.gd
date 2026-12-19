## Widescreen (Stage 3 comfort option): a window of any shape is filled instead of getting black bars. A drawing
## change only: the draw lists (Visualizer, GameFlow) are made exactly as for the original's 480 x 320 screen, and the
## Painter places them in a larger logical viewport (the window's stretch aspect "expand"):
##   - everything is centred: the 960 x 640 picture sits at `offset` (whole logical pixels), and what lies around it
##     is drawn by the same ops: the world's views (camera, parallax perspective about the screen's centre, the air
##     group) simply reach further, every static entry and game object is drawn anyway (none is culled), and fills or
##     black rects that cover the whole screen (the backdrop's TextureFill, the fades, the menus' dark rects, the
##     tutorial's and banners' bands) are widened to the window;
##   - the level's HUD menus (toolbar, tutorial panel, ui_top's pause) are pinned to the window's edges: each quad and
##     glyph of those menus moves by the margin towards the side or corner it stands on (`hud_shift`);
##   - touches go back the same way (`to_screen`): a point on the world maps to the world point drawn under it, and a
##     finger that comes down on a pinned HUD button is moved by that button's shift for the whole touch
##     (`remap_touch`), so it reaches the button where the original has it.
## The simulation, its camera and every draw list stay as they are; with widescreen off, or a 3:2 window, every
## transform here is the identity. On for play, off under `-s` scripts; ANTHILL_WIDE=0 / 1 decides over both; F3
## switches while playing.
class_name Wide
extends RefCounted

const BASE := Vector2(960.0, 640.0)  # the original's screen in logical pixels (480 x 320 screen units x 2)
const SCREEN := Vector2(480.0, 320.0)

static var on := _default()


static func _default() -> bool:
	var e := OS.get_environment("ANTHILL_WIDE")
	if e != "":
		return e != "0"
	var a := OS.get_cmdline_args()
	return not (a.has("-s") or a.has("--script"))


## The window's stretch: "expand" (the logical viewport grows with the window's shape) when on, "keep" (black bars,
## the original's 960 x 640 picture) when off.
static func apply(w: Window) -> void:
	w.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND if on else Window.CONTENT_SCALE_ASPECT_KEEP


static func set_on(v: bool, w: Window) -> void:
	on = v
	_touch_shift = {}
	apply(w)


## The logical viewport of a window of `win` pixels under "expand" (as Godot makes it).
static func logical_size(win: Vector2) -> Vector2:
	var s := minf(win.x / BASE.x, win.y / BASE.y)
	return win / s


## Where the 960 x 640 picture's corner stands in a logical viewport of size `vp`: whole pixels, so a screen point
## goes there and back exactly.
static func offset(vp: Vector2) -> Vector2:
	if not on:
		return Vector2.ZERO
	return Vector2(floorf(maxf(vp.x - BASE.x, 0.0) / 2.0), floorf(maxf(vp.y - BASE.y, 0.0) / 2.0))


## The margin around the original screen, in screen units (half the logical pixels): how far a pinned HUD item moves.
static func margin(vp: Vector2) -> Vector2:
	return offset(vp) / 2.0


## The visible area in screen units (the original screen is (0, 0, 480, 320) inside it).
static func screen_area(vp: Vector2) -> Rect2:
	var m := margin(vp)
	if not on:
		return Rect2(Vector2.ZERO, SCREEN)
	return Rect2(-m, vp / 2.0)


## The level's HUD menus (the batch names the Visualizer begins them with) and how their items are pinned.
const HUD := {
	"AbstractMenu::Draw (TutorialMenu)": "tutorial",
	"AbstractMenu::Draw (Toolbar)": "toolbar",
	"AbstractMenu::Draw (ui_top)": "top",
}


## The side a HUD item is pinned to, from its centre in screen units: (-1 left / 0 / 1 right, -1 top / 0 / 1 bottom).
## Toolbar (bottom): the wave bar on the left (x 0-128), the food count in the middle (197-245), the buy buttons with
## their counts and prices on the right (267-467). Tutorial panel (top): the close-up and magnifier on the left
## (0-75), the next button on the right (449); its message (a label) stays in the middle. ui_top: the pause button.
static func hud_side(hud: String, c: Vector2, label: bool) -> Vector2:
	match hud:
		"toolbar":
			return Vector2(-1.0 if c.x < 160.0 else (1.0 if c.x > 260.0 else 0.0), 1.0)
		"tutorial":
			if label:
				return Vector2(0.0, -1.0)
			return Vector2(-1.0 if c.x < 160.0 else (1.0 if c.x > 400.0 else 0.0), -1.0)
		"top":
			return Vector2(1.0, -1.0)
		"corners":
			# a menu's buttons pinned to the window's corners (the campaign control menu's Back and Upgrades): each to
			# the corner of the quarter of the original screen it stands in
			return Vector2(-1.0 if c.x < 240.0 else 1.0, -1.0 if c.y < 160.0 else 1.0)
	return Vector2.ZERO


static func hud_shift(hud: String, c: Vector2, label: bool, vp: Vector2) -> Vector2:
	return hud_side(hud, c, label) * margin(vp)


## A point of the logical viewport (the mouse) -> the original's screen units. Widescreen off: as before.
static func to_screen(p: Vector2, vp: Vector2) -> Vector2:
	if not on:
		return p * SCREEN / vp
	return to_screen_xy(p.x, p.y, vp)


## The same for a point given in doubles (the tests' window points: exact both ways).
static func to_screen_xy(x: float, y: float, vp: Vector2) -> Vector2:
	var o := offset(vp)
	return Vector2((x - o.x) / 2.0, (y - o.y) / 2.0)


## Screen units -> the logical viewport (the inverse of to_screen), as doubles [x, y] (a Vector2 would round them to
## float32, and a recorded touch would not come back exactly).
static func to_window_xy(sx: float, sy: float, vp: Vector2) -> Array:
	if not on:
		return [sx * vp.x / SCREEN.x, sy * vp.y / SCREEN.y]
	var o := offset(vp)
	return [o.x + 2.0 * sx, o.y + 2.0 * sy]


static func to_window(s: Vector2, vp: Vector2) -> Vector2:
	var w := to_window_xy(s.x, s.y, vp)
	return Vector2(w[0], w[1])


## The pinned HUD buttons a finger can press in a level: [hit polygon name (data/ui.json via UiLayout), HUD menu,
## centre for its side].
const BUTTONS := [
	["button_pause", "top", Vector2(471, 8)],
	["button_worker", "toolbar", Vector2(292, 296)],
	["button_soldier", "toolbar", Vector2(342, 296)],
	["button_spitter", "toolbar", Vector2(392, 296)],
	["button_bomber", "toolbar", Vector2(442, 296)],
	["button_close", "tutorial", Vector2(449, 55)],
]

static var _touch_shift := {}  # the shift of the touch going on now (set when it begins), {} for none
static var _pause_poly: Array = []


## ui_top's button_pause as LevelMenus finds it (its item box when idle; LevelMenus.pause_input), as a polygon.
static func _pause() -> Array:
	if _pause_poly.is_empty():
		var top := GameMenu.make(SceneFile.open("Sprites/ingame.bin"), "ui_top")
		top.start_animation(GameMenu.IDLE)
		var r := top.item_box("button_pause")
		_pause_poly = [[r.position.x, r.position.y], [r.end.x, r.position.y], [r.end.x, r.end.y], [r.position.x, r.end.y]]
	return _pause_poly


## The level's touches with the HUD pinned: a single finger that comes down on a HUD button where it is drawn (its
## hit polygon moved by its shift) is moved back by that shift until it is lifted; one that comes down on the
## tutorial's message band (while the panel takes touches) is moved into the band's original width. Everything else
## is the world point under the finger, unchanged. `menu_open`: a World menu (pause, game over, won) takes the input.
static func remap_touch(kind: String, pts: Array, world: GameWorld, menu_open: bool, vp: Vector2) -> Array:
	if not on or margin(vp) == Vector2.ZERO:
		return pts
	var xy := []
	for p in pts:
		xy.append([p.x, p.y])
	return _remap(kind, xy, world, menu_open, vp, pts)


## The same from window points given as [x, y] doubles (the tests: exact, where a Vector2 would round to float32).
static func window_touch(kind: String, win: Array, world: GameWorld, menu_open: bool, vp: Vector2) -> Array:
	var o := offset(vp)
	var xy := []
	var pts := []
	for w in win:
		xy.append([(float(w[0]) - o.x) / 2.0, (float(w[1]) - o.y) / 2.0])
		pts.append(Vector2(xy[-1][0], xy[-1][1]))
	if not on or margin(vp) == Vector2.ZERO:
		return pts
	return _remap(kind, xy, world, menu_open, vp, pts)


## pts: the touch's points in screen units, as doubles [x, y]; plain: the same as Vector2s (returned when not moved).
static func _remap(kind: String, xy: Array, world: GameWorld, menu_open: bool, vp: Vector2, plain: Array) -> Array:
	if kind == "Began":
		_touch_shift = {}
		if xy.size() == 1 and not menu_open:
			var d: Variant = _button_shift(Vector2(xy[0][0], xy[0][1]), world, vp)
			if d != null:
				_touch_shift = {"d": d}
	if _touch_shift.is_empty():
		return plain
	var d: Vector2 = _touch_shift.d
	var out := []
	for p in xy:
		out.append(Vector2(float(p[0]) - d.x, float(p[1]) - d.y))
	if kind == "Ended":
		_touch_shift = {}
	return out


## The shift of the pinned HUD button (or message band) under a finger: `p` where it is drawn, or (drawn = false)
## where the original has it; null for none.
static func _button_shift(p: Vector2, world: GameWorld, vp: Vector2, drawn := true) -> Variant:
	var items: Dictionary = UiButtons.data().get("items", {}).duplicate()
	items["button_pause"] = _pause()  # (not a ButtonMenuItem of UiLayout: LevelMenus tests its box on the lift)
	var tut: Tutorial = world.sim.tutorial
	for b in BUTTONS:
		var name: String = b[0]
		if name.begins_with("button_") and b[1] == "toolbar" and tut.has_flag("HideToolbar"):
			continue
		if name == "button_close" and not (tut.menu_idle() and world.close_button.get("visible", false)):
			continue
		var d := hud_shift(b[1], b[2], false, vp)
		if d != Vector2.ZERO and items.has(name) and UiButtons.poly_hit(d if drawn else Vector2.ZERO, 1.0, items[name], p):
			return d
	# the tutorial's message band (TutorialMenu::GetLabelBackgroundArea, drawn across the whole window): a finger on
	# its widened part is taken as one on its nearest original edge
	if tut.menu_idle():
		var area := tut.label_area()
		var d := hud_shift("tutorial", Vector2(240, 36), true, vp)
		var y := p.y - d.y if drawn else p.y
		if not drawn:
			return d if d != Vector2.ZERO and area.has_point(p) else null
		if area.position.y <= y and y < area.end.y:
			var x := clampf(p.x, area.position.x, area.end.x - 1.0)
			if Vector2(p.x - x, d.y) != Vector2.ZERO:
				return Vector2(p.x - x, d.y)
	return null


## For the tests: where a player of the wide window puts the finger to make the original's touch `pts` (screen units):
## on a pinned button, where the button is drawn; anywhere else, the same screen point. Returns the window points
## (logical viewport, as [x, y] doubles). `state` keeps the touch's shift from its Began to its Ended.
static func touch_to_window(kind: String, pts: Array, world: GameWorld, vp: Vector2, state: Dictionary) -> Array:
	if kind == "Began":
		state.clear()
		if pts.size() == 1:
			var d: Variant = _button_shift(pts[0], world, vp, false)
			if d != null:
				state.d = d
	var d: Vector2 = state.get("d", Vector2.ZERO)
	var out := []
	for p in pts:
		out.append(to_window_xy(p.x + d.x, p.y + d.y, vp))
	if kind == "Ended":
		state.clear()
	return out


# ---- menus with buttons pinned to the window's corners -------------------------------------------------------

## The pinned menu buttons drawn this frame: [box on the original screen (screen units), side] (MenuScreen.draw with
## `wide_pin`, cleared by GameFlow.step each frame).
static var menu_buttons: Array = []
static var _menu_shift := {}


## A menu touch with pinned buttons: a single finger that comes down on one where it is drawn is moved back by its
## shift until it is lifted, so it reaches the button where the original has it. Anything else is unchanged.
static func remap_menu_touch(kind: String, pts: Array, vp: Vector2) -> Array:
	if kind == "Began":
		_menu_shift = {}
		if on and pts.size() == 1:
			for b in menu_buttons:
				var d: Vector2 = b[1] * margin(vp)
				if d != Vector2.ZERO and (b[0] as Rect2).has_point(pts[0] - d):
					_menu_shift = {"d": d}
					break
	if _menu_shift.is_empty():
		return pts
	var out := []
	for p in pts:
		out.append(p - _menu_shift.d)
	if kind == "Ended":
		_menu_shift = {}
	return out
