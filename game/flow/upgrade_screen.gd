## The upgrades menu, imf::UpgradeMenu (Menus/menus.bin menu_upgrades; ctor 0x286d68, UpdateTextFields 0x284eb8,
## ShowScreen 0x285fb0, Update 0x2867cc, OnUpgradePressed 0x2860a0, OnBackPressed 0x283ae8). Opened by
## Menus::StartUpgradeMenu (method 1) after a won level (StartPostLoadingMenu: the GotoUpgradeScreen setting) and from
## the campaign control menu's Upgrades button; Back is Menus::StartCampaignMenu (the territory of the level played
## last, CurrentTerritory, when there is one); Buy stars was the shop (Menus::SelectProduct), in the port the cheats.
##
## Two screens in one menu: 0, the four ant columns (name, three skills with their cost, star icon and + button, a lock
## over a unit no won level has introduced yet), and 1, the info box of one upgrade (its title, cost, description,
## Close and Upgrade). ShowScreen enables the items of one screen and disables the other's, then UpdateTextFields:
##   - "Available:" number: SessionSystem::GetFreeStarsCount (stars of the won levels + bonus stars - stars spent);
##   - per unit: introduced (SessionSystem::IsUnitIntroduced) hides its lock; its skills' icon, title, cost and button
##     are shown only when introduced (SpriteSetVisible: the titles and costs of a locked unit still lay out their
##     text, in colour 0); a bought upgrade's button shows its star ("state" sub-sprite on "upgraded"); a button is
##     disabled (its lock picture) unless the unit is introduced and the upgrade available (its required one bought);
##   - the info box: title, cost, description, and "" (can buy) / "You need more stars!" / "Already upgraded"; the
##     Upgrade button is disabled unless the upgrade can be bought.
## Update: each ant's close-up grows to 1.15 (the info box's unit) or shrinks to 0.85 and greys (the others) at 0.7 per
## second; on screen 0 all go back to 1.
## The original also shows two native message boxes (Android dialogs, outside the game's drawing): the first-visit help
## (OnIntroEnded 0x281498: once, the "UpgradeHelpShown" setting; MessageBoxHandler::ShowAlert with
## menu_upgrades_help_title / _message / _button_text) and "Skip upgrade?" (OnBackPressed 0x283ae8: with more than 2
## stars won and none spent, GetUnlockedStarsCount > 2 and GetFreeStarsCount >= it, ShowYesNo with
## menu_upgrades_reminder_title / _message / _button_yes / _button_no; ExitScreenCallback(1), Yes, leaves, No stays).
## In play the port draws them in the game's own dialog art over the menu (MessageBox, the menu's overlay); in the
## oracle comparisons (Pc.on false) they are left out, as the oracle has no dialog layer.
class_name UpgradeScreen
extends RefCounted

const ORDER := ["label_upgrades", "label_starsleft", "label_starsleft_number", "label_character_worker",
	"label_character_soldier", "label_character_spitter", "label_character_bomber", "label_worker_icon1",
	"label_worker_cost0", "label_worker_cost1", "label_worker_cost2", "label_worker", "label_worker_skill0",
	"label_worker_skill1", "label_worker_skill2", "label_soldier_cost0", "label_soldier_cost1", "label_soldier_cost2",
	"label_soldier", "label_soldier_skill0", "label_soldier_skill1", "label_soldier_skill2", "label_bomber_cost0",
	"label_bomber_cost1", "label_bomber_cost2", "label_bomber", "label_bomber_skill0", "label_bomber_skill1",
	"label_bomber_skill2", "label_spitter_cost0", "label_spitter_cost1", "label_spitter_cost2", "label_spitter",
	"label_spitter_skill0", "label_spitter_skill1", "label_spitter_skill2", "label_worker_icon0", "label_worker_icon2",
	"label_soldier_icon1", "label_soldier_icon0", "label_soldier_icon2", "label_bomber_icon1", "label_bomber_icon0",
	"label_bomber_icon2", "label_spitter_icon1", "label_spitter_icon0", "label_spitter_icon2", "label_lock_worker",
	"label_lock_soldier", "label_lock_spitter", "label_lock_bomber", "label_frame_upgradeinfo", "label_skill",
	"label_skilltext", "label_cost", "label_info_star", "label_cancel", "label_upgrade", "label_noupgrade",
	"label_mainmenu", "label_buystars"]
const INFO_ITEMS := ["label_info_star", "label_frame_upgradeinfo", "label_skill", "label_cost", "label_skilltext",
	"label_noupgrade", "button_cancel", "button_upgrade", "label_cancel", "label_upgrade"]
const SMALL := 0.8500000238418579  # DAT_00286d0c
const BIG := 1.149999976158142  # DAT_00286d14
const RATE := 0.699999988079071  # DAT_00286d10

var flow: GameFlow
var save: SaveData
var screen: MenuScreen
var current := 0  # +0x98: 0 the columns, 1 the info box
var selected := ""  # +0x9c: the upgrade the info box shows
var scales := {}  # CharacterItem +4 per unit
var _dirty := false  # +0xa0: text fields to update in the next Update (a purchase came in)
var main_items: Array = []  # +0x80: the columns' items
var _back: Callable
var _intro_seen := false  # OnIntroEnded ran


func _init(f: GameFlow, back: Callable, store: Callable) -> void:
	flow = f
	save = f.save
	screen = MenuScreen.make(f.menus_scene, "menu_upgrades", ORDER)
	var m := screen
	m.panel = "panel_upgrades"
	m.panel_grow = 18.0
	m.label("label_mainmenu", "white_menu_medium", f.t("menu_upgrades_button_back"), 7)
	_back = back
	m.button("button_mainmenu", _back_pressed)
	m.label("label_buystars", "white_menu_medium", f.t("menu_upgrades_button_buystars"), 3)
	m.button("button_buystars", store)
	m.label("label_upgrades", "map_title", f.t("menu_upgrades_title"), 7)
	m.label("label_starsleft", "map_medium", f.t("menu_upgrades_stars_prefix"), 3)
	for u in Upgrades.UNITS:
		scales[u] = 1.0
		m.label("label_%s" % u, "map_medium", f.t("menu_upgrades_%s_name" % u), 0)
		main_items.append("label_%s" % u)
		for i in 3:
			var name := "%s_upgrade%d" % [u, i]
			main_items.append_array(["label_%s_skill%d" % [u, i], "label_%s_icon%d" % [u, i], "label_%s_cost%d" % [u, i],
				"button_%s_skill%d" % [u, i]])
			m.button("button_%s_skill%d" % [u, i], _select.bind(name))
	m.label("label_cancel", "map_medium", f.t("menu_upgrades_info_cancel"), 7)
	m.label("label_upgrade", "map_medium", f.t("menu_upgrades_info_upgrade"), 3)
	m.button("button_cancel", func() -> void: show_screen(0))
	m.button("button_upgrade", _buy)
	m.on_update = _update
	show_screen(0)
	m.start_intro()
	for it in m.ghosts:  # the boxes the hidden labels keep: the intro's first frame (StartAnimation's zero update)
		m.ghosts[it] = m.menu.item_box(it)
	m.ghost_anim = m.menu.anim


## UpgradeMenu::ShowScreen(n)
func show_screen(n: int) -> void:
	for it in (main_items if n == 0 else INFO_ITEMS):
		screen.set_enabled(it, true)
	for it in (INFO_ITEMS if n == 0 else main_items):
		screen.set_enabled(it, false)
	update_text_fields()
	current = n


## UpgradeMenu::UpdateTextFields
func update_text_fields() -> void:
	var m := screen
	m.label("label_starsleft_number", "map_medium", str(save.free_stars()), 7)
	for u in Upgrades.UNITS:
		var intro := save.is_unit_introduced(u)
		if intro:
			m.menu.set_visible("label_lock_%s" % u, false)
		for i in 3:
			var name := "%s_upgrade%d" % [u, i]
			var d := Upgrades.get_def(name)
			var items := ["label_%s_icon%d" % [u, i], "label_%s_skill%d" % [u, i], "label_%s_cost%d" % [u, i], "button_%s_skill%d" % [u, i]]
			for it in items:
				m.menu.set_visible(it, intro)
				if intro:
					m.ghosts.erase(it)
				elif not m.ghosts.has(it):
					m.ghosts[it] = m.menu.item_box(it)
			if save.has_upgrade(name):
				for b in m.menu.items("button_%s_skill%d" % [u, i]):
					for st in b.find_all("state"):
						st.goto_and_stop(m.scene, "upgraded")
			m.label("label_%s_skill%d" % [u, i], "map_small", flow.t(d.title), 8)
			m.label("label_%s_cost%d" % [u, i], "map_small", str(d.cost), 0)
			m.set_disabled("button_%s_skill%d" % [u, i], not intro or not save.is_available(name))
	if selected != "":
		var d := Upgrades.get_def(selected)
		m.label("label_skill", "map_medium", flow.t(d.title), 7)
		m.label("label_cost", "map_medium", str(d.cost), 3)
		m.label("label_skilltext", "map_small", flow.t(d.description), 8)
		if save.has_upgrade(selected):
			m.label("label_noupgrade", "map_medium", flow.t("menu_campaign_upgrade_already_bought"), 0)
		elif save.can_buy(selected):
			m.label("label_noupgrade", "map_medium", "", 0)
			return
		else:
			m.label("label_noupgrade", "map_medium", flow.t("menu_campaign_upgrade_too_expensive"), 0)
		m.set_enabled("button_upgrade", false)
		m.set_enabled("label_upgrade", false)


## OnUpgradeSelectPressed -> EnableInfoScreen
func _select(name: String) -> void:
	selected = name
	show_screen(1)


## OnUpgradePressed: SessionSystem::BuyUpgrade, Save, back to the columns.
func _buy() -> void:
	if selected != "":
		save.buy(selected)
	show_screen(0)


## UpgradeMenu::Update: the close-ups' scale and colour, then the menu (AbstractMenu::Update runs before this hook in
## MenuScreen.update; the original scales first, which only matters for the frame a scale changes).
func _update(dt: float) -> void:
	if not _intro_seen and screen.menu.anim == GameMenu.IDLE:
		_intro_seen = true
		_on_intro_ended()
	if _dirty:
		_dirty = false
		update_text_fields()
	var unit := ""
	if selected != "" and current == 1:
		unit = String(Upgrades.get_def(selected).unit)
	for u in Upgrades.UNITS:
		var target := 1.0
		if unit != "":
			target = BIG if u == unit else SMALL
		var s: float = scales[u]
		var diff := F32.sub(target, s)
		var step := F32.mul(dt, RATE)
		if absf(diff) < step:
			s = target
		else:
			s = F32.add(s, step if diff > 0.0 else -step)
		scales[u] = s
		var nodes := screen.menu.items("label_character_%s" % u)
		for n in nodes:
			n.scale = null if s == 1.0 else Vector2(s, s)
			n.tint = null
			if s < 1.0:
				# grey towards 0.4 as it shrinks to 0.85: t = (s - 0.85) x -6.666667 + 1
				var t := F32.add(F32.mul(F32.add(s, -SMALL), -6.666667938232422), 1.0)
				var g := F32.add(F32.mul(t, 0.4000000059604645), F32.sub(1.0, t))
				n.tint = Color(g, g, g, 1.0)


# ---- the two native message boxes, in the game's dialog art (MessageBox) ---------------------------------------

## Whether the boxes are shown: in play, not in the oracle comparisons (the oracle has no dialog layer).
static func dialogs() -> bool:
	return Pc.on or Pc.phone


## UpgradeMenu::OnIntroEnded: the help, once (the UpgradeHelpShown setting, saved at once).
func _on_intro_ended() -> void:
	if save.seen.get("UpgradeHelpShown", false):
		return
	if dialogs():
		screen.overlay = MessageBox.make(flow, flow.t("menu_upgrades_help_title"), flow.t("menu_upgrades_help_message"),
			["m", "icon_star_upgraded_gfx"],
			[["button_rate", RoundButton.make("glyph", "button_check_gfx", flow.t("menu_upgrades_help_button_text"), true), _close_box]],
			"button_rate")
		screen.overlay.set_focus("button_rate")
	save.seen["UpgradeHelpShown"] = true
	save.save()


## UpgradeMenu::OnBackPressed: with more than 2 stars won and none of them spent, "Skip upgrade?" first; else back.
func _back_pressed() -> void:
	var free := save.free_stars()
	var won := save.unlocked_stars()
	if (won < 1 or won <= free) and won > 2 and dialogs():
		screen.overlay = MessageBox.make(flow, flow.t("menu_upgrades_reminder_title"), flow.t("menu_upgrades_reminder_message"),
			["m", "icon_star_upgraded_gfx"], [
				["button_dontrate", RoundButton.make("menu", "menubutton_exit_gfx", flow.t("menu_upgrades_reminder_button_no")), _close_box],
				["button_rate", RoundButton.make("glyph", "button_check_gfx", flow.t("menu_upgrades_reminder_button_yes"), true), _leave],
			], "button_dontrate")
		screen.overlay.set_focus("button_dontrate")
		return
	_back.call()


func _close_box() -> void:
	screen.overlay = null


## ExitScreenCallback(1): Yes, the upgrades menu is left.
func _leave() -> void:
	screen.overlay = null
	_back.call()
