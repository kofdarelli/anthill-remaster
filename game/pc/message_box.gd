## The original's native message boxes (MessageBoxHandler::ShowAlert / ShowYesNo: Android dialogs outside the game's
## drawing) rebuilt in the game's own dialog art: the rate dialog (menu_rate: panel_rate with its nine menubg fills, its
## title in map_title), its studio photo and choice icons hidden, a picture of the game's own over the message (map_medium,
## centred), and the choices as round buttons (RoundButton) in the panel's bottom corners, as the won menu places Play
## Again and Continue. Used for the options menu's Reset progress box and the upgrades menu's first-visit help and
## "Skip upgrade?" reminder.
##
## Shown over a menu as its `overlay` (MenuScreen): the menu stays drawn under a half-dark rect and the box alone takes
## the input; Esc (and Enter with nothing highlighted) press the box's back choice, the arrows move between its choices.
class_name MessageBox
extends RefCounted

const CHOICES := ["button_dontrate", "button_rate"]  # the dialog's two choice buttons: bottom left, bottom right


## title, message: the texts; picture: [scene "m" (menus) or "i" (in-game), def] drawn over the message; choices:
## [[item (button_dontrate left / button_rate right), RoundButton, Callable], ...]; back: the item Esc presses.
static func make(flow: GameFlow, title: String, message: String, picture: Array, choices: Array, back: String) -> MenuScreen:
	# the texts' line breaks were made for the phone dialog's width: in the wider box the lines are joined and wrapped
	# again (a blank line, a new paragraph, stays)
	message = message.replace("\r", "").replace("\n\n", "\u0001").replace("\n", " ").replace("\u0001", "\n\n")
	var m := MenuScreen.make(flow.menus_scene, "menu_rate", ExtraScreens.ORDER)
	m.panel = "panel_rate"
	m.panel_grow = 18.0
	m.label("label_title", "map_title", title, 7)
	m.label("label_mainmenu", "white_menu_medium", flow.t("menu_options_back"), 7)
	for art in ["$126$", "$122$", "$124$"]:
		m.menu.set_visible(art, false)
	m.button("button_mainmenu")
	m.hide("button_mainmenu")
	var specs := {}
	for c in choices:
		m.button(c[0], c[2])
		specs[c[0]] = c[1]
	for b in CHOICES:
		if not specs.has(b):
			m.button(b)
			m.hide(b)
	m.back_item = back
	# the message centred under the picture, between the title and the choices
	m.post_draw = func(vis: Visualizer) -> void:
		var st: Variant = m.menu.item_state("label_rate_text")
		if st == null or not m.menu.switch.visible:
			return
		var p := m.menu.item_box("panel_rate")
		if not picture.is_empty():
			var q := []
			RoundButton._fit(q, picture[0], picture[1], Vector2(p.get_center().x, p.position.y + 78.0), 44.0, st.color)
			vis._begin(Visualizer.IDENTITY, "AbstractMenu::Draw")
			vis._quads(q, MenuScreen.SCREEN2)
		var font := BmFont.get_font("map_medium")
		# between the picture and the choices' row
		var box := Rect2(p.position.x + 30.0, p.position.y + 104.0, p.size.x - 60.0, p.size.y - 104.0 - 50.0)
		var w := _widest(font, message)
		if w <= box.size.x or box.size.x / w < 0.8:
			# as it is (wrapped where a line is far too long for the box)
			vis._label_at(box, font, message, 0, st.color, MenuScreen.SCREEN2)
		else:
			# the original's lines kept as they are, the block shrunk a little to the box's width (as fit_label does)
			var wide := Rect2(box.get_center().x - (w + 8.0) * 0.5, box.position.y, w + 8.0, box.size.y)
			vis._label_at(wide, font, message, 0, st.color, MenuScreen.SCREEN2, -1, box.size.x / w)
	RoundButton.attach(m, specs, func() -> Dictionary:
		var p := m.menu.item_box("panel_rate")
		return {"button_dontrate": p.position + Vector2(26.0, p.size.y - 26.0),
			"button_rate": p.position + Vector2(p.size.x - 26.0, p.size.y - 26.0)})
	m.start_intro()
	return m


## The width of a message's longest line.
static func _widest(font: BmFont, t: String) -> float:
	var w := 0.0
	for line in t.split("\n"):
		w = maxf(w, font.text_width(line))
	return w
