## One of the original's menu screens (imf::AbstractMenu as its subclasses set it up: LoadingMenu, MainMenu,
## CampaignMenu, CampaignControlMenu, MapMenu, PauseMenu, GameOverMenu): the menu's sprite tree and clocks (GameMenu),
## its LabelMenuItems (font, text, SetText alignment), its ButtonMenuItems (idle / active / disabled, hit on the item's
## box, fired when the finger is lifted on it) and its PanelMenuItem (nine TextureFills).
##
## Draw (AbstractMenu::Draw 0x33c6b4 as the oracle logs it, boot frames 300-656): the subclass's own ops first
## (LoadingMenu: label_black's PrimitiveBatch rect), the panel's nine fills (PanelMenuItem::PreDraw), one
## QuadBatch::Begin (identity view) for the menu's quads, then each LabelMenuItem with text in the menu's item order
## (`order`: the oracle's label marks), each with its own Begin and font mark (LabelMenuItem::Draw, Visualizer._label_at).
## A menu whose switch is hidden still begins its batch (the menu world's tutorial menu, oracle frame 330).
class_name MenuScreen
extends RefCounted

const SCREEN2 := [2.0, 0.0, 0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0]
const PANEL := ["menubg_t_left", "menubg_top", "menubg_t_right", "menubg_left", "menubg", "menubg_right",
	"menubg_b_left", "menubg_bottom", "menubg_b_right"]

var name := ""
var scene: SceneFile
var menu: GameMenu
var order: Array = []  # the LabelMenuItems in the menu's item order
var labels := {}  # item -> [font, text, SetText alignment]
var item_draws := {}  # other items drawn in the item walk (PathMenuItem::Draw): item -> Callable(vis)
var buttons := {}  # ButtonMenuItem -> {points, pressed, disabled, visible}
var disabled_items := {}  # items set disabled (AbstractMenuItem::SetEnabled(false)): no Draw, no Input
## labels hidden by SpriteSetVisible only: LabelMenuItem::Draw still lays them out, in colour 0, in the box the
## hidden sprite was left with (its polygon is no longer updated: oracle, menu_upgrades' locked columns keep the
## intro's first frame's place, then the idle clip's); item -> that Rect2
var ghosts := {}
var ghost_anim := -1  # the switch clip (GameMenu.anim) the ghost boxes were taken in
var actions := {}  # ButtonMenuItem -> Callable (fired on release)
var panel := ""  # the PanelMenuItem, if any
var panel_grow := 0.0  # half its border (PanelMenuItem+0x5c / 2)
var pre_draw: Callable  # ops before the menu's (vis)
var post_draw: Callable  # ops after the labels (vis)
var on_update: Callable  # the subclass's Update after the menu's (dt)
var quad_filter: Callable  # changes the menu's quads before they are added (q): an item's clip area
var paused_by_transition := true  # AbstractMenu::Update returns while the System fades (GameTime+8)
## PC play (Pc): the button the keyboard points at, shown in its "active" (pressed) look; "" for none. Set only by
## the arrow keys (MenuNav), so a mouse or touch player never sees it and the oracle's draw lists are unchanged.
var focus := ""
## PC play: the screen's own keyboard handling (OptionsScreen); (action) -> true when it used the key.
var on_key: Callable
## PC play: the menus the keys work on while this screen is current, when more than the screen itself (the campaign
## menu: its control menu with Back and Upgrades, and the open territory's map instead of its minimaps).
var key_menus: Callable
## PC play: the button Esc / Backspace tap when the screen has no Back of its own (the controls guide's Got it, the
## Reset box's No); "" for the usual back buttons (MenuNav.BACK).
var back_item := ""
## A message box shown over this menu (MessageBox: the original's native alerts, drawn in the game's art): drawn over it
## under a half-dark rect, updated with it, and taking the input alone while it is open. null for none (always in the
## oracle comparisons: the native boxes were not part of the game's drawing).
var overlay: MenuScreen = null
## Widescreen (Wide.on): "corners" pins the menu's quads, labels and buttons to the window's corners, as the level's
## HUD is (the campaign control menu's Back and Upgrades); "" keeps the menu centred.
var wide_pin := ""


static func make(s: SceneFile, def: String, label_order: Array) -> MenuScreen:
	var m := MenuScreen.new()
	m.name = def
	m.scene = s
	m.menu = GameMenu.make(s, def)
	m.order = label_order
	return m


func label(item: String, font: String, text: String, align: int) -> void:
	labels[item] = [font, text, align]


func button(item: String, action := Callable(), disabled := false) -> void:
	buttons[item] = {"points": [], "pressed": false, "disabled": disabled}
	actions[item] = action
	_anim(item)


func set_disabled(item: String, v: bool) -> void:
	if buttons.has(item) and buttons[item].disabled != v:
		buttons[item].disabled = v
		_anim(item)


## ButtonMenuItem::UpdateAnimation: the item held on "disabled", "active" (pressed) or "idle".
func _anim(b: String) -> void:
	var st: Dictionary = buttons[b]
	menu.goto_and_stop(b, "disabled" if st.disabled else ("active" if st.pressed or b == focus else "idle"))


## PC play: the keyboard's highlight moves to button `b` ("" clears it).
func set_focus(b: String) -> void:
	var old := focus
	focus = b
	if buttons.has(old):
		_anim(old)
	if buttons.has(b):
		_anim(b)


## AbstractMenuItem::SpriteSetVisible(false) (and SetEnabled(false): the item neither draws nor takes input).
func hide(item: String) -> void:
	menu.set_visible(item, false)
	if buttons.has(item):
		buttons[item].hidden = true


## AbstractMenuItem::SetEnabled: the item's sprite shown or hidden with it; a disabled item neither draws (its
## LabelMenuItem::Draw returns) nor takes input.
func set_enabled(item: String, v: bool) -> void:
	menu.set_visible(item, v)
	if v:
		disabled_items.erase(item)
	else:
		disabled_items[item] = true
	if buttons.has(item):
		buttons[item].hidden = not v


func start_intro() -> void:
	menu.start_animation(GameMenu.INTRO)


func update(dt: float) -> void:
	menu.update(dt)
	if not ghosts.is_empty() and menu.anim != ghost_anim:
		# the switch now shows another clip, with its own copy of the content: its hidden labels keep the box of
		# that copy's first update (oracle, menu_upgrades: the intro's first frame to 10752, the idle place from 10760)
		ghost_anim = menu.anim
		for it in ghosts:
			ghosts[it] = menu.item_box(it)
	if on_update.is_valid():
		on_update.call(dt)
	if overlay != null:
		overlay.update(dt)


## The subclass's Input (CampaignMenu: its submenu and control menu first); it calls own_input for the menu's items.
var on_input: Callable


func input(gi: Dictionary) -> bool:
	if overlay != null:
		return overlay.input(gi)
	if on_input.is_valid():
		return on_input.call(gi)
	return own_input(gi)


## The menu's ButtonMenuItems in turn (AbstractMenu::Input); returns whether one took the input.
func own_input(gi: Dictionary) -> bool:
	var used := false
	for b in buttons.keys():
		var st: Dictionary = buttons[b]
		if st.get("hidden", false):
			continue
		var box := button_box(b)
		st.points = [box.position, Vector2(box.end.x, box.position.y), box.end, Vector2(box.position.x, box.end.y)]
		st.visible = menu.switch.visible and menu.item_state(b) != null
		var was: bool = st.pressed
		var r := UiButtons.item_input(st, gi)
		if was != st.pressed:
			_anim(b)
		if r[1]:
			Sound.cue("menu_select")  # ButtonMenuItem::Input: the item's cue
		if r[1] and actions[b].is_valid():
			actions[b].call()
		used = used or r[0]
	return used


## The area a button takes input on: its item's box, or the box of the round button drawn for it (RoundButton,
## "box_fn": a dialog choice that is a button only on the PC).
func button_box(b: String) -> Rect2:
	var st: Dictionary = buttons.get(b, {})
	if st.has("box_fn"):
		return st.box_fn.call()
	return menu.item_box(b)


## Whether a label item is drawn: in its parents' frame ranges and not hidden by SpriteSetVisible.
func _shown(item: String) -> bool:
	if menu.item_state(item, false) == null:
		return false
	for n in menu.items(item):
		if not n.visible:
			return false
	return true


func draw(vis: Visualizer) -> void:
	var first_batch := vis._batch + 1
	if pre_draw.is_valid():
		pre_draw.call(vis)
	if panel != "":
		var pst: Variant = menu.item_state(panel)
		if pst != null:
			# PanelMenuItem::PreDraw: the nine fills (Textures/menubg_*) over the item's box grown by half its border,
			# 32-unit corners, in the item's colour
			var b := menu.item_box(panel).grow(panel_grow)
			var xs := [b.position.x, F32.add(b.position.x, 32.0), F32.sub(b.end.x, 32.0), b.end.x]
			var ys := [b.position.y, F32.add(b.position.y, 32.0), F32.sub(b.end.y, 32.0), b.end.y]
			var col := Visualizer.c32(pst.color)
			for r in 3:
				for c in 3:
					var rect := [xs[c], ys[r], F32.sub(xs[c + 1], xs[c]), F32.sub(ys[r + 1], ys[r])]
					vis.ops.append(["fill", "Textures/%s[4444].png" % PANEL[r * 3 + c], 1, 1, rect, 0.0, col,
						[1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, rect[0], rect[1], 0.0, 1.0]])
	vis._begin(Visualizer.IDENTITY, "AbstractMenu::Draw")
	var q := []
	menu.draw(q)
	if quad_filter.is_valid():
		quad_filter.call(q)
	vis._quads(q, SCREEN2)
	if menu.switch.visible:
		for item in order:
			if item_draws.has(item):
				item_draws[item].call(vis)
				continue
			if not labels.has(item) or disabled_items.has(item) or (not _shown(item) and not ghosts.has(item)):
				continue
			var l: Array = labels[item]
			vis._label_at(ghosts[item] if ghosts.has(item) else menu.item_box(item), BmFont.get_font(l[0]), l[1], l[2], menu.item_color(item), SCREEN2)
	if focus != "":
		_draw_focus(vis)
	if post_draw.is_valid():
		post_draw.call(vis)
	if wide_pin != "" and Wide.on:
		_pin(vis, first_batch)
	if overlay != null:
		vis.ops.append(["pbegin", 1, Visualizer.IDENTITY])
		vis.ops.append(["prect", [-11.0, -11.0, 491.0, 332.0], Visualizer.c32(Color(0, 0, 0, 0.5))])
		overlay.draw(vis)


## Widescreen: the batches this menu began are drawn pinned (the Painter reads the frame's "pins", GameFlow.step), and
## its shown buttons are registered for the touches (Wide.remap_menu_touch).
func _pin(vis: Visualizer, first_batch: int) -> void:
	var pins: Dictionary = vis.get_meta("pins", {})
	for b in range(first_batch, vis._batch + 1):
		pins[b] = wide_pin
	vis.set_meta("pins", pins)
	for b in buttons:
		if buttons[b].get("hidden", false) or not menu.switch.visible or menu.item_state(b) == null:
			continue
		var box := button_box(b)
		Wide.menu_buttons.append([box, Wide.hud_side(wide_pin, box.get_center(), false)])


## PC play: the keyboard's button's label again in gold, over its own (only while the arrow keys point at it; buttons
## whose "active" look is their label alone, as the dialogs' choices, show it so).
func _draw_focus(vis: Visualizer) -> void:
	if buttons.has(focus) and buttons[focus].has("box_fn"):
		return  # a round button shows the highlight in its own art (RoundButton)
	var item := "label_" + focus.trim_prefix("button_")
	if not labels.has(item) or not menu.switch.visible:
		return
	var c := menu.item_color(item)
	var l: Array = labels[item]
	vis._label_at(menu.item_box(item), BmFont.get_font(l[0]), l[1], l[2], Color(1.0, 0.83, 0.25, c.a), SCREEN2)
