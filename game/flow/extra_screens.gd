## The port's two screens in place of the original's online services and shop (owner's decisions, docs/DECISIONS.md),
## both built from the original's own dialog, menu_rate (Menus/menus.bin: panel_rate with its nine menubg fills,
## label_title, the text block label_rate_text, two choice buttons, the Back button; its studio photo and the
## buttons' icons hidden), with the SetText alignments RateMenu (ctor 0x28e7..) gives the same items: title 7, text 8,
## choice labels 3.
##
## Cheats: the two star packs the shop sold ("20 stars", "45 stars": the original's own button texts) switched on or
## off for free; the stars they give come on top of the stars won by play (SaveData.bonus_stars), which stay as they
## are. Opened where the shop was reached: the upgrades menu's Buy stars button; until that menu is ported, the
## campaign control menu's Upgrades button opens it.
##
## Best scores: Scoreloop's button on the main menu opens the best score of each won level, kept on this computer
## (SaveData.best), eight to a page; the two choice buttons turn the pages. Nothing is sent anywhere.
class_name ExtraScreens
extends RefCounted

const ORDER := ["label_rate_text", "label_dontrate", "label_rate", "label_title", "label_mainmenu"]
const PER_PAGE := 8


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


## The cheats dialog; back: where its Back button leads.
static func cheats(flow: GameFlow, back: Callable) -> MenuScreen:
	var m := _dialog(flow, "Cheats", back)
	var refresh := func() -> void:
		var c: Dictionary = flow.save.cheats
		var lines := "The shop's star packs, free. The stars you win by playing stay as they are; these come on top.\n\n"
		lines += "%s: %s\n" % [flow.t("menu_upgrades_buystars_button1"), "on" if c.stars_tier1 else "off"]
		lines += "%s: %s\n\n" % [flow.t("menu_upgrades_buystars_button2"), "on" if c.stars_tier2 else "off"]
		lines += "Extra stars now: %d" % flow.save.bonus_stars()
		m.label("label_rate_text", "map_medium", lines, 8)
	var toggle := func(k: String) -> void:
		flow.save.cheats[k] = not flow.save.cheats[k]
		flow.save.save()
		refresh.call()
	m.label("label_dontrate", "map_medium", flow.t("menu_upgrades_buystars_button1"), 3)
	m.label("label_rate", "map_medium", flow.t("menu_upgrades_buystars_button2"), 3)
	m.button("button_dontrate", toggle.bind("stars_tier1"))
	m.button("button_rate", toggle.bind("stars_tier2"))
	refresh.call()
	m.start_intro()
	return m


## The local best scores, a page at a time.
static func best_scores(flow: GameFlow, back: Callable) -> MenuScreen:
	var m := _dialog(flow, "Best scores", back)
	var rows := []
	for lv in Campaign.get_campaign().order():
		if flow.save.best.has(lv):
			rows.append([lv, flow.save.best_score(lv)])
	var pages := maxi(1, ceili(rows.size() / float(PER_PAGE)))
	var page := [0]
	var refresh := func() -> void:
		var text := ""
		if rows.is_empty():
			text = "No level won yet. Win a level and its best score is kept here."
		for i in range(page[0] * PER_PAGE, mini(rows.size(), (page[0] + 1) * PER_PAGE)):
			var lv: String = rows[i][0]
			text += "%s: %d\n" % [flow.t("menu_campaign_%s_name" % lv), rows[i][1]]
		if pages > 1:
			text += "\nPage %d of %d" % [page[0] + 1, pages]
		m.label("label_rate_text", "map_medium", text, 8)
		m.set_disabled("button_dontrate", page[0] == 0)
		m.set_disabled("button_rate", page[0] >= pages - 1)
	var turn := func(d: int) -> void:
		page[0] = clampi(page[0] + d, 0, pages - 1)
		refresh.call()
	m.label("label_dontrate", "map_medium", "Previous", 3)
	m.label("label_rate", "map_medium", "Next", 3)
	m.button("button_dontrate", turn.bind(-1))
	m.button("button_rate", turn.bind(1))
	refresh.call()
	if pages == 1:  # nothing to turn
		m.hide("button_dontrate")
		m.hide("button_rate")
	m.start_intro()
	return m
