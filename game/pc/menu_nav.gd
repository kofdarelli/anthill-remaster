## PC play: the keyboard in the menus. The arrow keys move a highlight between a screen's buttons (the button shown in
## its own "active" look, MenuScreen.focus), Enter presses it as a tap would (a finger down and up on its centre, fed
## through the same input as the mouse), Esc / Backspace press the screen's back button, Page Up / Down (and the wheel)
## turn its pages. Nothing here reaches into a menu's rules: every action ends as a tap on one of its own buttons.
class_name MenuNav
extends RefCounted

## Back buttons, first found first: the upgrades info box's Cancel, the usual Back, the pause menu's Continue, the
## game over menu's Exit.
const BACK := ["button_cancel", "button_mainmenu", "button_continue", "button_close"]
## The button the highlight starts on, when a screen has it.
const FIRST := ["button_play", "button_continue", "button_rate", "button_playagain", "button_level0", "button_level7",
	"button_level14", "button_level21", "button_minimap0"]


## The buttons the keyboard can reach on these menus: [{menu, name, box}] (shown, enabled, on screen).
static func targets(menus: Array) -> Array:
	var out := []
	for m in menus:
		if m == null:
			continue
		if m is MenuScreen:
			var ms: MenuScreen = m
			if not ms.menu.switch.visible:
				continue
			for b in ms.buttons:
				var st: Dictionary = ms.buttons[b]
				if st.get("hidden", false) or st.get("disabled", false) or ms.disabled_items.has(b):
					continue
				if ms.menu.item_state(b) == null:
					continue
				var box := ms.button_box(b)
				if box.size.x <= 0.0 or box.size.y <= 0.0:
					continue
				out.append({"menu": ms, "name": b, "box": box})
		elif m is WonMenu:
			var w: WonMenu = m
			for b in ["button_continue", "button_playagain"]:
				if w.buttons[b].disabled or w.menu.item_state(b) == null:
					continue
				out.append({"menu": w, "name": b, "box": w.menu.item_box(b)})
	return out


static func _focus_of(menus: Array) -> Dictionary:
	for t in targets(menus):
		if t.menu.focus == t.name:
			return t
	return {}


static func _put(t: Dictionary, menus: Array) -> void:
	for m in menus:
		if m != null and m.focus != "":
			m.set_focus("")
	if not t.is_empty():
		t.menu.set_focus(t.name)


static func clear(menus: Array) -> void:
	_put({}, menus)


## An arrow key: the highlight moves to the nearest button that way (none yet: the screen's first button).
static func move(menus: Array, dir: Vector2) -> void:
	var ts := targets(menus)
	if ts.is_empty():
		return
	var cur := _focus_of(menus)
	if cur.is_empty():
		_put(_first(ts), menus)
		return
	var c: Vector2 = cur.box.get_center()
	var best := {}
	var best_d := INF
	for t in ts:
		if t.menu == cur.menu and t.name == cur.name:
			continue
		var d: Vector2 = t.box.get_center() - c
		var along := d.dot(dir)
		if along <= 1.0:
			continue
		var across := absf(d.dot(Vector2(dir.y, -dir.x)))
		var score := along + 2.0 * across
		if score < best_d:
			best_d = score
			best = t
	if not best.is_empty():
		_put(best, menus)


static func _first(ts: Array) -> Dictionary:
	for n in FIRST:
		for t in ts:
			if t.name == n:
				return t
	return ts[0]


## Enter: the highlighted button's centre (to tap), or the screen's first button's when none is highlighted; null
## when there is none.
static func activate_point(menus: Array) -> Variant:
	var ts := targets(menus)
	if ts.is_empty():
		return null
	var cur := _focus_of(menus)
	if cur.is_empty():
		cur = _first(ts)
	return cur.box.get_center()


## Esc / Backspace: the centre of the screen's back button, or null.
static func back_point(menus: Array) -> Variant:
	var ts := targets(menus)
	for t in ts:
		if t.menu is MenuScreen and t.menu.back_item == t.name:
			return t.box.get_center()
	for n in BACK:
		for t in ts:
			if t.name == n:
				return t.box.get_center()
	return null


## Page up / down (and the wheel): a screen's previous / next page button (the best scores' two choice buttons).
static func page_point(menus: Array, d: int) -> Variant:
	for m in menus:
		if m is MenuScreen and String(m.labels.get("label_title", ["", ""])[1]) == "Best scores":
			for t in targets([m]):
				if t.name == ("button_rate" if d > 0 else "button_dontrate"):
					return t.box.get_center()
	return null
