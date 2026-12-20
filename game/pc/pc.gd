## The PC layer (Stage 3): the desktop's own settings and controls, kept apart from the port. Nothing here changes
## the simulation or the draw lists the oracle checks compare: with `Pc.on` false (every `-s` test script, unless
## ANTHILL_PC=1) the game runs, draws and takes touches exactly as before.
##
## Settings (user://settings.json, like SaveData's user://progress.json; the original kept the volumes in its
## SettingsHandler, apart from the progress too): the original Options menu's music and sound volumes, the Picture
## page's window mode, size, VSync, frame-rate cap, monitor, HD art and widescreen, and the controls: edge scrolling,
## key hints, whether the controls guide was shown, and the key bindings.
##
## Bindings: every action has up to two keys (a physical key and its modifiers) or mouse buttons (any but the left one,
## which is the finger: Right, Middle, Wheel up / down / left / right, side Back and Forward, with modifiers); the
## mouse's hard-coded uses are shown next to them. Actions belong to a group (game: in a level, menu: in menus, both):
## two actions of overlapping groups cannot share a key or button, so binding one that another such action holds
## swaps them. A bound button wins over the hard-coded uses of that button (right-drag, wheel zoom, side Back, ...).
class_name Pc
extends RefCounted

const PATH := "user://settings.json"
const VERSION := 1

static var on := _default()
## Phone play: the Android app, or ANTHILL_PHONE=1 on the PC to try it in a phone-shaped window. The original's touch
## controls only (fingers, pinch zoom): Pc is off (no keys, key hints, controls guide or PC Options pages), but the
## Options volumes are kept in the settings file and the upgrades menu's message boxes are shown, as on the phone.
static var phone := _is_phone()
static var persist := true  # false in tests: nothing written
static var s := {}  # the settings (defaults merged with the file)
## action -> [binding or null, binding or null]; a binding: {"k": physical keycode, "alt", "ctrl", "shift"}, or for a
## mouse button {"k": 0, "m": the button index, "alt", "ctrl", "shift"} (files from before the mouse had no "m")
static var keys := {}
static var _loaded := false
static var fake_held := {}  # tests: actions held as if their key were down (the test has no real keyboard)
static var fake_screen := []  # tests: [the monitor's size, its usable size] (a headless DisplayServer has no monitor)
static var fake_buttons := {}  # tests: mouse buttons held (a headless Input does not follow the mouse's buttons)
## The mouse pointer in screen units (main.gd, PC play): the round buttons' hover look (RoundButton); far away when
## the pointer is not over the window.
static var pointer := Vector2(-1e9, -1e9)
static var listeners: Array[Callable] = []  # told after a setting changed (the window, the painter)


static func _is_phone() -> bool:
	return OS.has_feature("mobile") or OS.get_environment("ANTHILL_PHONE") == "1"


static func _default() -> bool:
	var e := OS.get_environment("ANTHILL_PC")
	if e != "":
		return e != "0"
	if _is_phone():
		return false
	var a := OS.get_cmdline_args()
	return not (a.has("-s") or a.has("--script"))


## [action, label, group, default keys, mouse alternative], in the order the Keys page lists them.
const ACTIONS := [
	["cam_up", "Move view up", "game", [KEY_W, KEY_UP], "Right-drag"],
	["cam_down", "Move view down", "game", [KEY_S, KEY_DOWN], "Right-drag"],
	["cam_left", "Move view left", "game", [KEY_A, KEY_LEFT], "Shift+wheel"],
	["cam_right", "Move view right", "game", [KEY_D, KEY_RIGHT], "Shift+wheel"],
	["zoom_in", "Zoom in", "game", [KEY_EQUAL, KEY_KP_ADD], "Wheel up"],
	["zoom_out", "Zoom out", "game", [KEY_MINUS, KEY_KP_SUBTRACT], "Wheel down"],
	["unit1", "Worker (buy, pick)", "game", [KEY_1, KEY_KP_1], "Click icon"],
	["unit2", "Soldier (buy, pick)", "game", [KEY_2, KEY_KP_2], "Click icon"],
	["unit3", "Spitter (buy, pick)", "game", [KEY_3, KEY_KP_3], "Click icon"],
	["unit4", "Bomber (buy, pick)", "game", [KEY_4, KEY_KP_4], "Click icon"],
	["delete_trail", "Delete trail", "game", [KEY_DELETE, null], "Click the X"],
	["draw_trail", "Draw trail (hold)", "game", [KEY_SPACE, null], "Hold + left drag"],
	["pause", "Pause", "game", [KEY_P, null], "Pause button"],
	# Space is Next / OK in the menus only: in a level the draw-trail key takes it (main.gd: a level's own action wins)
	["confirm", "Next, OK", "both", [KEY_ENTER, KEY_SPACE], "Left click"],
	["back", "Back, cancel, pause", "both", [KEY_ESCAPE, KEY_BACKSPACE], "Right, side Back"],
	["menu_up", "Menu: up", "menu", [KEY_UP, null], "Mouse"],
	["menu_down", "Menu: down", "menu", [KEY_DOWN, null], "Mouse"],
	["menu_left", "Menu: left", "menu", [KEY_LEFT, null], "Mouse"],
	["menu_right", "Menu: right", "menu", [KEY_RIGHT, null], "Mouse"],
	["page_up", "Page up", "menu", [KEY_PAGEUP, null], "Wheel up"],
	["page_down", "Page down", "menu", [KEY_PAGEDOWN, null], "Wheel down"],
	["hd", "HD art on/off", "both", [KEY_F2, null], "-"],
	["wide", "Widescreen on/off", "both", [KEY_F3, null], "-"],
	["fullscreen", "Fullscreen on/off", "both", [KEY_F11, "alt+enter"], "-"],
]

const DEFAULTS := {
	"music": 0.5, "sound": 0.8,  # the original's defaults (oracle: the options menu's knobs on a new install)
	# 0 windowed, 1 borderless (Godot's fullscreen: a borderless window over the screen, at the monitor's own resolution),
	# 2 fullscreen (exclusive). A first run is Borderless on the monitor it opens on.
	"window_mode": 1,
	"window_size": [0, 0],  # windowed: [0, 0] = the largest size that fits the screen (until a size is chosen)
	"fs_size": [0, 0],  # exclusive fullscreen's resolution: [0, 0] = the monitor's own
	"vsync": true,
	"fps_cap": 0,  # 0 = unlimited (with VSync on: the monitor's rate; see apply_window)
	"smooth": true,  # smooth motion: frames between two updates are blended (Painter), for monitors above 60 Hz
	"monitor": -1,  # -1 = where the system puts the window
	"hd": true,
	"wide": true,
	"edge_scroll": false,
	"key_hints": true,
	"guide_seen": false,
}
const FPS_CAPS := [30, 60, 120, 144, 240, 0]
const SIZES := [[960, 640], [1280, 720], [1280, 800], [1440, 960], [1600, 900], [1920, 1080], [1920, 1200],
	[2560, 1080], [2560, 1440], [3440, 1440], [3840, 2160]]


## The mouse buttons that can be bound (never the left one: it is the finger) and how they are named.
const MOUSE_NAMES := {MOUSE_BUTTON_RIGHT: "Mouse Right", MOUSE_BUTTON_MIDDLE: "Mouse Middle", MOUSE_BUTTON_WHEEL_UP: "Wheel Up",
	MOUSE_BUTTON_WHEEL_DOWN: "Wheel Down", MOUSE_BUTTON_WHEEL_LEFT: "Wheel Left", MOUSE_BUTTON_WHEEL_RIGHT: "Wheel Right",
	MOUSE_BUTTON_XBUTTON1: "Mouse Back", MOUSE_BUTTON_XBUTTON2: "Mouse Forward"}
const WHEELS := [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]


static func load_settings(path := PATH) -> void:
	s = DEFAULTS.duplicate(true)
	keys = default_keys()
	_loaded = true
	if not FileAccess.file_exists(path):
		return
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not d is Dictionary:
		return
	for k in DEFAULTS:
		if not d.has(k):
			continue
		var v: Variant = d[k]
		var dv: Variant = DEFAULTS[k]
		if dv is bool and v is bool:
			s[k] = v
		elif (dv is int or dv is float) and (v is int or v is float):
			s[k] = int(v) if dv is int else float(v)
		elif dv is Array and v is Array and v.size() == 2:
			s[k] = [int(v[0]), int(v[1])]
	var kb: Variant = d.get("keys", {})
	if kb is Dictionary:
		for a in kb:
			if keys.has(a) and kb[a] is Array and kb[a].size() == 2:
				keys[a] = [_bind_from(kb[a][0]), _bind_from(kb[a][1])]


static func ensure() -> void:
	if not _loaded:
		load_settings()


## The settings file's text.
static func to_json() -> String:
	var d := s.duplicate(true)
	var kb := {}
	for a in keys:
		kb[a] = keys[a]
	d["keys"] = kb
	d["version"] = VERSION
	return JSON.stringify(d, "  ")


static func save() -> void:
	if not persist:
		return
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f == null:
		push_error("cannot write " + PATH)
		return
	f.store_string(to_json())
	f.close()


static func get_s(k: String) -> Variant:
	ensure()
	return s.get(k, DEFAULTS.get(k))


static func set_s(k: String, v: Variant) -> void:
	ensure()
	s[k] = v
	save()
	for c in listeners:
		if c.is_valid():
			c.call(k)


# ---- bindings ------------------------------------------------------------------------------------------------

static func _bind(k: Variant) -> Variant:
	if k == null:
		return null
	if k is String:  # "alt+enter"
		var parts := String(k).split("+")
		return {"k": OS.find_keycode_from_string(parts[parts.size() - 1]), "alt": "alt" in parts, "ctrl": "ctrl" in parts, "shift": "shift" in parts}
	return {"k": int(k), "alt": false, "ctrl": false, "shift": false}


static func _bind_from(v: Variant) -> Variant:
	if v is Dictionary and v.has("m"):  # a mouse button (the left one is never a binding)
		if not (v.m is int or v.m is float) or not MOUSE_NAMES.has(int(v.m)):
			return null
		return {"k": 0, "m": int(v.m), "alt": bool(v.get("alt", false)), "ctrl": bool(v.get("ctrl", false)), "shift": bool(v.get("shift", false))}
	if v is Dictionary and v.has("k"):
		return {"k": int(v.k), "alt": bool(v.get("alt", false)), "ctrl": bool(v.get("ctrl", false)), "shift": bool(v.get("shift", false))}
	return null


static func default_keys() -> Dictionary:
	var out := {}
	for a in ACTIONS:
		out[a[0]] = [_bind(a[3][0]), _bind(a[3][1])]
	return out


static func action_info(id: String) -> Array:
	for a in ACTIONS:
		if a[0] == id:
			return a
	return []


static func _same(a: Variant, b: Variant) -> bool:
	return a != null and b != null and a.k == b.k and int(a.get("m", 0)) == int(b.get("m", 0)) \
		and a.alt == b.alt and a.ctrl == b.ctrl and a.shift == b.shift


static func _overlap(g1: String, g2: String) -> bool:
	return g1 == g2 or g1 == "both" or g2 == "both"


## The binding a key event makes (its physical key, the keypad and modifiers kept), or null for a bare modifier.
static func bind_of(e: InputEventKey) -> Variant:
	var k := int(e.physical_keycode) if e.physical_keycode != KEY_NONE else int(e.keycode)
	if k in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META, KEY_NONE]:
		return null
	return {"k": k, "alt": e.alt_pressed, "ctrl": e.ctrl_or_meta_pressed if OS.get_name() == "macOS" else e.ctrl_pressed, "shift": e.shift_pressed}


## The binding a mouse button's press makes, or null for the left button (the finger) and buttons that cannot be bound.
static func bind_of_mouse(e: InputEventMouseButton) -> Variant:
	if not MOUSE_NAMES.has(int(e.button_index)):
		return null
	return {"k": 0, "m": int(e.button_index), "alt": e.alt_pressed, "ctrl": e.ctrl_or_meta_pressed if OS.get_name() == "macOS" else e.ctrl_pressed, "shift": e.shift_pressed}


## The binding a key press or a mouse button's press makes.
static func bind_of_event(e: InputEvent) -> Variant:
	if e is InputEventKey:
		return bind_of(e as InputEventKey)
	if e is InputEventMouseButton:
		return bind_of_mouse(e as InputEventMouseButton)
	return null


static func is_mouse(b: Variant) -> bool:
	return b != null and int(b.get("m", 0)) != 0


## The actions a key or a mouse button's press stands for, in the given groups ("game" or "menu"; "both" always
## counts). A binding with a modifier needs it; one without takes the key only when Alt and Ctrl are up (Shift is
## allowed, for Shift+wheel's keyboard friends).
static func actions_of(e: InputEvent, group: String) -> Array:
	ensure()
	var b: Variant = bind_of_event(e)
	if b == null:
		return []
	var out := []
	for a in ACTIONS:
		if not (a[2] == group or a[2] == "both"):
			continue
		for kb in keys[a[0]]:
			if kb == null or kb.k != b.k or int(kb.get("m", 0)) != int(b.get("m", 0)):
				continue
			if kb.alt != b.alt or kb.ctrl != b.ctrl:
				continue
			if kb.shift and not b.shift:
				continue
			out.append(a[0])
			break
	return out


## Whether any binding (in a group that overlaps `group`) uses this mouse button, whatever its modifiers.
static func mouse_used(button: int, group := "both") -> bool:
	ensure()
	for a in ACTIONS:
		if not _overlap(a[2], group):
			continue
		for kb in keys[a[0]]:
			if kb != null and int(kb.get("m", 0)) == button:
				return true
	return false


## The hard-coded mouse uses each action shows on the Keys page: [text, buttons]. A use is only shown while no binding
## has taken its button (a bound button wins over it).
const MOUSE_USES := {
	"cam_up": [["Right-drag", [MOUSE_BUTTON_RIGHT]]], "cam_down": [["Right-drag", [MOUSE_BUTTON_RIGHT]]],
	"cam_left": [["Shift+wheel", [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]]],
	"cam_right": [["Shift+wheel", [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]]],
	"zoom_in": [["Wheel up", [MOUSE_BUTTON_WHEEL_UP]]], "zoom_out": [["Wheel down", [MOUSE_BUTTON_WHEEL_DOWN]]],
	"back": [["Right", [MOUSE_BUTTON_RIGHT]], ["side Back", [MOUSE_BUTTON_XBUTTON1]]],
	"page_up": [["Wheel up", [MOUSE_BUTTON_WHEEL_UP]]], "page_down": [["Wheel down", [MOUSE_BUTTON_WHEEL_DOWN]]],
}


## The Keys page's Mouse column for an action: its hard-coded mouse uses that are still free, or its fixed text.
static func mouse_alt(id: String) -> String:
	var info := action_info(id)
	if not MOUSE_USES.has(id):
		return info[4]
	var out := []
	for u in MOUSE_USES[id]:
		if not u[1].any(func(b: int) -> bool: return mouse_used(b, info[2])):
			out.append(u[0])
	return ", ".join(out) if not out.is_empty() else "-"


## Whether a mouse button still has its hard-coded use in a group ("game": right-drag, the wheel's zoom; "menu").
static func mouse_free(button: int, group: String) -> bool:
	return not mouse_used(button, group)


## Whether an action's key or button is held now (for the camera keys and repeated buying). A wheel notch has no
## "held": it acts once per notch (main.gd).
static func held(id: String) -> bool:
	ensure()
	if fake_held.has(id):
		return true
	for kb in keys.get(id, []):
		if kb == null:
			continue
		var m := int(kb.get("m", 0))
		if m != 0:
			if m in WHEELS or not (fake_buttons.has(m) or Input.is_mouse_button_pressed(m)):
				continue
		elif not (Input.is_physical_key_pressed(kb.k) or Input.is_key_pressed(kb.k)):
			continue
		if kb.alt != Input.is_key_pressed(KEY_ALT) or kb.ctrl != Input.is_key_pressed(KEY_CTRL):
			continue
		if kb.shift and not Input.is_key_pressed(KEY_SHIFT):
			continue
		return true
	return false


## Binds `b` to slot `slot` of action `id`; another action of an overlapping group holding the same key gets this
## slot's old key in its place (a swap), or loses it.
static func rebind(id: String, slot: int, b: Variant) -> void:
	ensure()
	var info := action_info(id)
	var old: Variant = keys[id][slot]
	if b != null:
		for a in ACTIONS:
			if a[0] == id or not _overlap(a[2], info[2]):
				continue
			for i in 2:
				if _same(keys[a[0]][i], b):
					keys[a[0]][i] = old
		# the same key in the action's other slot: that slot gets the old one
		if _same(keys[id][1 - slot], b):
			keys[id][1 - slot] = old
	keys[id][slot] = b
	save()


static func reset_keys() -> void:
	keys = default_keys()
	save()


## A binding's name as the keyboard shows it ("W", "Up", "Alt+Enter", "Num 1"): what is printed on the key (the zoom-in
## key is "=", the one left of Backspace on a US keyboard; "+" is only its shifted sign).
static func key_name(b: Variant) -> String:
	if b == null:
		return ""
	if is_mouse(b):
		return _mods_name(b) + str(MOUSE_NAMES.get(int(b.m), "Mouse"))
	var k := int(b.k)
	# the key as this keyboard's layout labels it (headless: the physical key's own name)
	var shown := DisplayServer.keyboard_get_keycode_from_physical(k) if k < KEY_SPECIAL and DisplayServer.get_name() != "headless" else k
	var n := OS.get_keycode_string(shown if shown != KEY_NONE else k)
	var nice := {"Kp 1": "Num 1", "Kp 2": "Num 2", "Kp 3": "Num 3", "Kp 4": "Num 4", "Kp Add": "Num +",
		"Kp Subtract": "Num -", "Equal": "=", "Minus": "-", "Escape": "Esc", "Pageup": "PgUp", "Pagedown": "PgDn",
		"Backspace": "Backspace", "Kp Enter": "Num Enter", "Delete": "Del", "Space": "Space"}
	n = nice.get(n, n)
	return _mods_name(b) + n


static func _mods_name(b: Variant) -> String:
	var pre := ""
	if b.ctrl:
		pre += "Ctrl+"
	if b.alt:
		pre += "Alt+"
	if b.shift:
		pre += "Shift+"
	return pre


## The first key of an action, or "" (for the key hints and the tutorial's texts).
static func key_of(id: String) -> String:
	ensure()
	for kb in keys.get(id, []):
		if kb != null:
			return key_name(kb)
	return ""


## All keys of an action: "W / Up".
static func keys_of(id: String) -> String:
	ensure()
	var out := []
	for kb in keys.get(id, []):
		if kb != null:
			out.append(key_name(kb))
	return " / ".join(out)


# ---- the window ----------------------------------------------------------------------------------------------

## Window mode, size, monitor, VSync and frame-rate cap from the settings.
static func apply_window(w: Window) -> void:
	ensure()
	if w == null:
		return
	var mode := int(s.window_mode)
	var screens := DisplayServer.get_screen_count()
	if int(s.monitor) >= 0 and int(s.monitor) < screens and w.current_screen != int(s.monitor):
		if w.mode != Window.MODE_WINDOWED:
			w.mode = Window.MODE_WINDOWED
		w.current_screen = int(s.monitor)
	match mode:
		1:
			w.borderless = false
			w.mode = Window.MODE_FULLSCREEN
		2:
			w.borderless = false
			w.mode = Window.MODE_EXCLUSIVE_FULLSCREEN
			var fs := fullscreen_size(w)
			if Vector2i(fs[0], fs[1]) != w.size:
				w.size = Vector2i(fs[0], fs[1])
		_:
			if w.mode != Window.MODE_WINDOWED:
				w.mode = Window.MODE_WINDOWED
			w.borderless = false
			var ws := window_size(w)
			var sz := Vector2i(ws[0], ws[1])
			var usable := DisplayServer.screen_get_usable_rect(screen_of(w))
			sz = Vector2i(mini(sz.x, usable.size.x), mini(sz.y, usable.size.y))
			if w.size != sz:
				w.size = sz
				w.position = usable.position + (usable.size - sz) / 2
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if s.vsync else DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = fps_limit(bool(s.vsync), int(s.fps_cap), DisplayServer.screen_get_refresh_rate(screen_of(w)))


## Engine.max_fps for the settings: the chosen cap; with no cap and VSync on, a ceiling above the monitor's rate (as
## 9 Heroes does: VSync is what paces the frames, the ceiling only keeps a card from racing where VSync does not work,
## so it never holds the game below the monitor's rate); with no cap and no VSync, none.
static func fps_limit(vsync: bool, cap: int, refresh: float) -> int:
	if cap > 0:
		return cap
	if not vsync:
		return 0
	return maxi(240, int(maxf(refresh, 0.0) * 1.25))


## The monitor the window is on (the one chosen on the Picture page, else where the system put the window).
static func screen_of(w: Window) -> int:
	var m := int(s.get("monitor", -1))
	if m >= 0 and m < DisplayServer.get_screen_count():
		return m
	return w.current_screen if w != null else DisplayServer.get_primary_screen()


## The monitor's own resolution in real pixels (DisplayServer reports them whatever Windows' display scaling says: a
## 2560 x 1440 monitor scaled to 125% still gives 2560 x 1440 here).
static func native_size(w: Window) -> Array:
	if not fake_screen.is_empty():
		return fake_screen[0]
	var sz := DisplayServer.screen_get_size(screen_of(w))
	return [sz.x, sz.y]


## The part of the monitor a window can use (without the taskbar), in pixels.
static func usable_size(w: Window) -> Vector2i:
	if not fake_screen.is_empty():
		return Vector2i(fake_screen[1][0], fake_screen[1][1])
	return DisplayServer.screen_get_usable_rect(screen_of(w)).size


## The window sizes the Picture page offers when windowed: the standard sizes that fit the screen's usable area, the
## monitor's own size (always: a window of it is made as large as the area allows), and the current one if it is not
## among them.
static func sizes_for(w: Window) -> Array:
	var usable := usable_size(w)
	var out := []
	for sz in SIZES:
		if sz[0] <= usable.x and sz[1] <= usable.y:
			out.append(sz)
	if out.is_empty():
		out.append([960, 640])
	for extra in [native_size(w), window_size(w)]:
		if not extra in out:
			out.append(extra)
	out.sort_custom(func(a, b): return a[0] * a[1] < b[0] * b[1])
	return out


## The windowed size: the chosen one, or (none chosen yet) the largest standard size that fits the usable area.
static func window_size(w: Window) -> Array:
	ensure()
	var cur: Array = s.window_size
	if int(cur[0]) > 0 and int(cur[1]) > 0:
		return [int(cur[0]), int(cur[1])]
	var usable := usable_size(w)
	var best := [960, 640]
	for sz in SIZES:
		if sz[0] <= usable.x and sz[1] <= usable.y and sz[0] * sz[1] > best[0] * best[1]:
			best = sz
	if native_size(w)[0] <= usable.x and native_size(w)[1] <= usable.y:
		best = native_size(w)
	return best


## Exclusive fullscreen's resolutions: the monitor's own, and the standard sizes that are not larger (Godot cannot list
## a monitor's display modes on every system).
static func fullscreen_sizes(w: Window) -> Array:
	var nat := native_size(w)
	var out := [nat]
	for sz in SIZES:
		if sz[0] <= nat[0] and sz[1] <= nat[1] and sz != nat:
			out.append(sz)
	out.sort_custom(func(a, b): return a[0] * a[1] < b[0] * b[1])
	return out


## Exclusive fullscreen's resolution now: the chosen one if this monitor can have it, else its own.
static func fullscreen_size(w: Window) -> Array:
	ensure()
	var cur: Array = s.fs_size
	var cur2 := [int(cur[0]), int(cur[1])]
	return cur2 if cur2 in fullscreen_sizes(w) else native_size(w)


## Music and sound volumes on their audio buses (made when missing; no sound is ported yet, the values are kept).
static func apply_audio() -> void:
	ensure()
	for pair in [["Music", float(s.music)], ["Sound", float(s.sound)]]:
		var i := AudioServer.get_bus_index(pair[0])
		if i < 0:
			AudioServer.add_bus()
			i = AudioServer.bus_count - 1
			AudioServer.set_bus_name(i, pair[0])
		AudioServer.set_bus_volume_db(i, linear_to_db(maxf(pair[1], 0.0001)))
		AudioServer.set_bus_mute(i, pair[1] <= 0.0)


# ---- the texts for PC play -----------------------------------------------------------------------------------

## The tutorial and hint texts that talk about fingers, for PC play, with the current keys. The originals stay in
## data/text/en.json (the comparison tests use them, and the simulation's tutorial still types the original's
## length: the PC text is shown in step with it, see Visualizer.text_for).
static func text(key: String, original: String) -> String:
	if not on:
		return original
	var pan := "%s %s %s %s" % [key_of("cam_up"), key_of("cam_left"), key_of("cam_down"), key_of("cam_right")]
	var zoom := "%s / %s" % [key_of("zoom_in"), key_of("zoom_out")]
	match key:
		"tutorial_level0_step1":
			return "First, let's cover some basics. Here is our precious hill!\n\nClick the arrow to the right (or press %s) to continue." % key_of("confirm")
		"tutorial_level0_step2.1":
			if not mouse_free(MOUSE_BUTTON_RIGHT, "game"):
				return "Take a look around!\n\nScroll with %s." % pan
			return "Take a look around!\n\nScroll by dragging with the right mouse button, or with %s." % pan
		"tutorial_level0_step2.2":
			if not (mouse_free(MOUSE_BUTTON_WHEEL_UP, "game") and mouse_free(MOUSE_BUTTON_WHEEL_DOWN, "game")):
				return "It's a big world out there, so try zooming to get a better view!\n\nZoom with %s." % zoom
			return "It's a big world out there, so try zooming to get a better view!\n\nZoom with the mouse wheel, or with %s." % zoom
		"tutorial_level0_step4":
			return "Let's get some food.\n\nClick and hold the white handle at the top of the hill, then drag it to the highlighted dead insect."
		"tutorial_level0_step5":
			return "Click the blue Worker icon in the pop-up menu, or press %s." % key_of("unit1")
		"tutorial_level0_step6":
			return "Note that the trail turned blue - only workers will patrol this trail.\n\nSpawn five workers with the toolbar icon below, or press %s!" % key_of("unit1")
		"tutorial_level0_step8.1":
			return "Your workers are done, so you can remove that trail.\n\nClick the trail to select it."
		"tutorial_level0_step8.2":
			return "Now click the 'X' button, or press %s." % key_of("delete_trail")
		"tutorial_level0_step8.3":
			return "Click the trail to select it."
		"tutorial_level0_step11":
			return "Draw another trail around your workers, but this time click the yellow Soldier icon in the pop-up menu (or press %s)." % key_of("unit2")
		"tutorial_level0_step11.2":
			return "Right! Now spawn five soldiers for protection.\n\nClick the Soldier icon in the toolbar below, or press %s." % key_of("unit2")
		"tutorial_level1_step5":
			return "Now, to deploy a bomber, simply click an area to attack!"
		"tutorial_level1_step7":
			return "Click rapidly to send out swarms of bombers.\nThis helps when you attack moving targets."
		"menu_main_button_exit":
			return "Exit"
		"menu_loading_tier0_hint2", "menu_loading_tier1_hint0", "menu_loading_tier2_hint6":
			return "Having trouble selecting a particular trail?\nClick right on it. Or hold the mouse button\nafter selecting a trail, then move to a nearby trail."
	return original
