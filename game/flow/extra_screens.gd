## The port's two screens in place of the original's online services and shop (owner's decisions, docs/DECISIONS.md),
## both built from the original's own dialog, menu_rate (Menus/menus.bin: panel_rate with its nine menubg fills,
## label_title, the text block label_rate_text, two choice buttons, the Back button; its studio photo and the
## buttons' icons hidden), with the SetText alignments RateMenu (ctor 0x28e7..) gives the same items: title 7, text 8,
## choice labels 3.
##
## Cheats: the two star packs the shop sold ("20 stars", "45 stars": the original's own button texts) switched on or
## off for free; the stars they give come on top of the stars won by play (SaveData.bonus_stars), which stay as they
## are. Opened where the shop was reached: the upgrades menu's Buy stars button.
##
## Best scores: Scoreloop's button on the main menu opens the best score of each won level, kept on this computer
## (SaveData.best), with the stars it earned, eight to a page; the two choice buttons turn the pages. Nothing is sent
## anywhere.
class_name ExtraScreens
extends RefCounted

const ORDER := ["label_rate_text", "label_dontrate", "label_rate", "label_title", "label_mainmenu"]
const PER_PAGE := 7
const ROW_STEP := 23.0


static func _dialog(flow: GameFlow, title: String, back: Callable) -> MenuScreen:
	var m := MenuScreen.make(flow.menus_scene, "menu_rate", ORDER)
	m.panel = "panel_rate"
	m.panel_grow = 18.0
	m.label("label_title", "map_title", title, 7)
	m.label("label_mainmenu", "white_menu_medium", flow.t("menu_campaign_button_back"), 7)
	m.button("button_mainmenu", back)
	# the rate dialog's own pictures do not belong here: the studio's photo ($126$) and the choice buttons'
	# star and no-entry icons ($122$, $124$)
	for art in ["$126$", "$122$", "$124$"]:
		m.menu.set_visible(art, false)
	return m


## The cheats dialog; back: where its Back button leads. Each star pack is a row: its name and On / Off on the
## left, its switch on the right drawn with the upgrades menu's skill button (button_upgrade: the "+" while off, the
## gold star of a bought upgrade while on, grown while pressed); under the text, the stars the packs add now, with
## the upgrades menu's star.
static func cheats(flow: GameFlow, back: Callable) -> MenuScreen:
	var m := _dialog(flow, "Cheats", back)
	var keys := {"button_dontrate": "stars_tier1", "button_rate": "stars_tier2"}
	var names := {"button_dontrate": flow.t("menu_upgrades_buystars_button1"), "button_rate": flow.t("menu_upgrades_buystars_button2")}
	var refresh := func() -> void:
		var c: Dictionary = flow.save.cheats
		m.label("label_rate_text", "map_medium", "The shop's star packs, free.\nTheir stars add to the ones you win.\n\nExtra stars: %d" % flow.save.bonus_stars(), 8)
		m.label("label_dontrate", "map_medium", "%s:  %s" % [names.button_dontrate, "On" if c.stars_tier1 else "Off"], 3)
		m.label("label_rate", "map_medium", "%s:  %s" % [names.button_rate, "On" if c.stars_tier2 else "Off"], 3)
	var toggle := func(k: String) -> void:
		flow.save.cheats[k] = not flow.save.cheats[k]
		flow.save.save()
		refresh.call()
	m.button("button_dontrate", toggle.bind("stars_tier1"))
	m.button("button_rate", toggle.bind("stars_tier2"))
	for l in ["label_dontrate", "label_rate"]:  # a little room between On / Off and the switch
		m.menu.set_pos(l, Vector2(-139.0, 3.0))
	var switches := {}
	for b in keys:
		switches[b] = SpriteClock.make(flow.menus_scene, "button_upgrade")
	var star := SpriteClock.make(flow.menus_scene, "icon_star_upgraded_gfx")
	m.post_draw = func(vis: Visualizer) -> void:
		if not m.menu.switch.visible:
			return
		var q := []
		for b in keys:
			var st: Variant = m.menu.item_state(b)
			if st == null:
				continue
			var sw: SpriteClock = switches[b]
			sw.goto_and_stop(flow.menus_scene, "active" if m.buttons[b].pressed else "idle")
			for n in sw.find_all("state"):
				n.goto_and_stop(flow.menus_scene, "upgraded" if flow.save.cheats[keys[b]] else "unlocked")
			sw.update(0.0, true)
			SpriteDraw.flatten_live(flow.menus_scene, sw, st.xf, st.color, q, {"@depth": true})
		# the star after "Extra stars:", where the text's last line ends
		var tb := m.menu.item_box("label_rate_text")
		var tst: Variant = m.menu.item_state("label_rate_text")
		if tst != null:
			var font := BmFont.get_font("map_medium")
			var lb := font.bounds(font.create_multiline(String(m.labels.label_rate_text[1]), tb, 8, 0))
			var text_lines := String(m.labels.label_rate_text[1]).split("\n")
			var last := font.bounds(font.create_multiline(text_lines[text_lines.size() - 1], tb, 8, 0))
			SpriteDraw.flatten_live(flow.menus_scene, star, Transform2D(0.0, Vector2(0.7, 0.7), 0.0,
				Vector2(tb.position.x + last.end.x + 3.0, tb.position.y + lb.end.y - 12.0)), tst.color, q, {"@depth": true})
		vis._begin(Visualizer.IDENTITY, "AbstractMenu::Draw")
		vis._quads(q, MenuScreen.SCREEN2)
	refresh.call()
	m.start_intro()
	return m


## The local best scores, a page at a time: a row per won level, its name on the left, the stars its best score
## earned (the upgrades menu's star; the ones still to earn dimmed) and the score on the right, in the dialog's own
## fonts; Previous / Next (round buttons in the panel's bottom corners) turn the pages.
static func best_scores(flow: GameFlow, back: Callable) -> MenuScreen:
	var m := _dialog(flow, "Best scores", back)
	var camp := Campaign.get_campaign()
	var rows := []
	for lv in camp.order():
		if flow.save.best.has(lv):
			rows.append([lv, flow.save.best_score(lv)])
	var pages := maxi(1, ceili(rows.size() / float(PER_PAGE)))
	var page := [0]
	# Previous and Next as round buttons in the panel's bottom corners (RoundButton): the won menu's Continue glyph,
	# mirrored for Previous
	var prev := RoundButton.make("glyph", "button_continue_gfx", "Previous")
	prev.mirror = true
	var nxt := RoundButton.make("glyph", "button_continue_gfx", "Next", true)
	var refresh := func() -> void:
		var text := ""
		if rows.is_empty():
			text = "No level won yet.\nWin one and its best score shows here."
		m.label("label_rate_text", "map_medium", text, 8)
		nxt.text = "Next  (%d/%d)" % [page[0] + 1, pages] if pages > 1 else "Next"
		m.set_disabled("button_dontrate", page[0] == 0)
		m.set_disabled("button_rate", page[0] >= pages - 1)
	var turn := func(d: int) -> void:
		page[0] = clampi(page[0] + d, 0, pages - 1)
		refresh.call()
	m.button("button_dontrate", turn.bind(-1))
	m.button("button_rate", turn.bind(1))
	var star := SpriteClock.make(flow.menus_scene, "icon_star_upgraded_gfx")
	m.post_draw = func(vis: Visualizer) -> void:
		var tst: Variant = m.menu.item_state("label_rate_text")
		if tst == null or not m.menu.switch.visible or rows.is_empty():
			return
		var tb := m.menu.item_box("label_rate_text")
		var col: Color = tst.color
		var font := BmFont.get_font("map_medium")
		var q := []
		var first: int = page[0] * PER_PAGE
		for i in range(first, mini(rows.size(), first + PER_PAGE)):
			var lv: String = rows[i][0]
			var y: float = tb.position.y + (i - first) * ROW_STEP
			vis._label_at(Rect2(tb.position.x, y, 220.0, 22.0), font, flow.t("menu_campaign_%s_name" % lv), 7, col, MenuScreen.SCREEN2)
			vis._label_at(Rect2(tb.position.x + 300.0, y, 90.0, 22.0), font, str(rows[i][1]), 3, col, MenuScreen.SCREEN2)
			var have := flow.save.stars(lv)
			var most: int = int(camp.levels.get(lv, {}).get("win_stars", 1)) + camp.levels.get(lv, {}).get("tiers", []).size()
			for k in most:
				var c := col if k < have else Color(col.r * 0.5, col.g * 0.5, col.b * 0.5, col.a * 0.75)
				SpriteDraw.flatten_live(flow.menus_scene, star, Transform2D(0.0, Vector2(0.6, 0.6), 0.0,
					Vector2(tb.position.x + 236.0 + k * 20.0, y + 8.0)), c, q, {"@depth": true})
		vis._begin(Visualizer.IDENTITY, "AbstractMenu::Draw")
		vis._quads(q, MenuScreen.SCREEN2)
	RoundButton.attach(m, {"button_dontrate": prev, "button_rate": nxt}, func() -> Dictionary:
		var p := m.menu.item_box("panel_rate")
		return {"button_dontrate": p.position + Vector2(26.0, p.size.y - 26.0),
			"button_rate": p.position + Vector2(p.size.x - 26.0, p.size.y - 26.0)})
	refresh.call()
	if pages == 1:  # nothing to turn
		m.hide("button_dontrate")
		m.hide("button_rate")
	m.start_intro()
	return m
