## MapMenu (menu_levelmap<N>, ctor 0x3b3cc4): a territory's levels. The panel (panel_levelmap, nine fills), the
## territory's long title, the paths between the levels (PathMenuItem), per level a button (button_level<K>) with its
## title (label_title_level<K>_<w|e>: map_medium, aligned to the west 8 or the east 2 of the icon), an icon place
## (label_button_level<K>) and a stars place (label_stars_level<K>_<w|e>), both drawn by MapMenu::Draw.
## A level's button starts the level (MapMenu::OnLevelPressed -> CampaignMenu::OnLevelSelected -> Menus::StartGame);
## a locked level's button takes no input.
class_name MapScreen
extends RefCounted

var flow: GameFlow
var index := 0
var screen: MenuScreen
var levels: Array = []  # level names, in the territory's order (button_level<K>)


func _init(f: GameFlow, i: int) -> void:
	flow = f
	index = i
	var camp := Campaign.get_campaign()
	var ter: Dictionary = camp.territories[i]
	levels = ter.levels
	var def := "menu_levelmap%d" % i
	var order := ["label_maptitle"]
	for k in levels.size():
		for side in ["w", "e"]:
			order.append("label_stars_level%d_%s" % [k, side])
			order.append("label_title_level%d_%s" % [k, side])
		order.append("label_button_level%d" % k)
	screen = MenuScreen.make(f.menus_scene, def, order)
	screen.panel = "panel_levelmap"
	screen.panel_grow = 18.0
	screen.label("label_maptitle", "map_title", f.t(String(ter.long_title)), 7)
	for k in levels.size():
		var lv: Dictionary = camp.levels[levels[k]]
		for side in ["w", "e"]:
			var item := "label_title_level%d_%s" % [k, side]
			if not screen.menu.items(item).is_empty():
				screen.label(item, "map_medium", f.t(String(lv.title)), 8 if side == "w" else 2)
		screen.button("button_level%d" % k, f.start_game.bind(levels[k]), not f.save.is_unlocked(levels[k]))
