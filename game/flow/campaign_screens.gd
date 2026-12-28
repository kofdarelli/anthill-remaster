## The campaign menus (Menus/menus.bin): CampaignMenu (menu_campaign: the territories' minimaps), the
## CampaignControlMenu drawn with it (menu_campaigncontroller: Back, Upgrades) and the territory's MapMenu
## (menu_levelmap<N>: the levels, opened over the campaign menu by CampaignMenu::OpenTerritory / StartSubMenu).
##
## Order (oracle boot frame 600): the campaign menu, its submenu, the control menu, each drawn as MenuScreen draws.
## CampaignMenu::Update runs its own menu, the control menu and the submenu (oracle: campaign idle at 495, the control
## menu at 511, the map at 537).
## Which territories and levels are open comes from the save (SaveData.territory_open: UnlockedByLevel); Infinity (map3)
## has no condition, and its minimap starts its only level at once (OnMapPressed 0x339410, Type "OneLevel"). Locked minimaps stand on their "disabled" frames (the closed
## map), map5 and map6 (not in this version's menus) are hidden.
class_name CampaignScreens
extends RefCounted

const CAMPAIGN_LABELS := ["label_map5_new", "label_minimap5", "label_map4_new", "label_minimap4", "label_map3_new",
	"label_minimap3", "label_minimap2", "label_minimap1", "label_minimap0", "label_minimap6", "label_campaigntitle"]
const CONTROL_LABELS := ["label_upgrades", "label_mainmenu"]

var flow: GameFlow
var screen: MenuScreen  # CampaignMenu
var control: MenuScreen  # CampaignControlMenu
var sub: MenuScreen = null  # MapMenu
var map: MapScreen = null


func _init(f: GameFlow) -> void:
	flow = f
	var s := f.menus_scene
	screen = MenuScreen.make(s, "menu_campaign", CAMPAIGN_LABELS)
	screen.label("label_campaigntitle", "white_menu_big", f.t("menu_campaign_title"), 7)
	for i in 7:
		var b := "button_minimap%d" % i
		if screen.menu.items(b).is_empty():
			continue
		if i >= 5:
			screen.button(b)
			screen.hide(b)
			continue
		screen.label("label_minimap%d" % i, "white_small", f.t("menu_campaign_map%d_title" % i), 1)
		var open := f.save.territory_open("map%d" % i)
		screen.button(b, _open_territory.bind(i), not open)
	# the New! badges: CampaignMenu's ctor plays each label_<map>_new from frame 0 (SpriteGotoAndPlay(0); the
	# wobble at label_new_anim frames 35-63: oracle boot frames 523-530, the menu made at 473), then shows it or not:
	# Infinity's (map3) on a new install; The Expanse's (map4) and map5's hidden (oracle frame 500)
	for i in 7:
		screen.menu.goto_and_play("label_map%d_new" % i, 0)
		if not f.save.territory_new("map%d" % i):
			screen.hide("label_map%d_new" % i)
	control = MenuScreen.make(s, "menu_campaigncontroller", CONTROL_LABELS)
	control.label("label_upgrades", "white_menu_medium", f.t("menu_campaign_button_upgrades"), 3)
	control.label("label_mainmenu", "white_menu_medium", f.t("menu_campaign_button_back"), 7)
	control.button("button_upgrades", f.start_upgrade_menu)
	control.button("button_mainmenu", _back)
	control.wide_pin = "corners"  # widescreen: Back and Upgrades in the window's bottom corners, as the level's HUD
	screen.on_update = _update
	screen.on_input = input
	# the keys (Esc, the arrows, Enter) reach the control menu's Back and Upgrades and the open map's levels, not the
	# minimaps under the map
	screen.key_menus = func() -> Array: return [sub if sub != null else screen, control]
	screen.post_draw = _draw_rest
	screen.start_intro()
	control.start_intro()


func _update(dt: float) -> void:
	control.update(dt)
	if sub != null:
		sub.update(dt)


func _draw_rest(vis: Visualizer) -> void:
	if sub != null:
		sub.draw(vis)
	control.draw(vis)


## CampaignMenu::Input: the submenu takes the input while it is open, then the control menu, then the minimaps.
func input(gi: Dictionary) -> bool:
	if sub != null:
		return sub.input(gi) or control.input(gi)
	return control.input(gi) or screen.own_input(gi)


## CampaignMenu::OnMapPressed -> OpenTerritory: the territory's MapMenu as the submenu, its intro at once; a territory
## of one level (Infinity) has no map: its level starts (OnLevelSelected).
func _open_territory(i: int) -> void:
	if sub != null:
		return
	var ter: Dictionary = Campaign.get_campaign().territory("map%d" % i)
	flow.save.territory_visited(ter.name)
	if ter.one_level:
		flow.start_game(ter.levels[0])
		return
	map = MapScreen.new(flow, i)
	sub = map.screen
	sub.start_intro()


## Back: the map closes first (CampaignMenu::CloseSubMenu), else the main menu.
func _back() -> void:
	if sub != null:
		sub = null
		map = null
		return
	flow._start_main_menu()
