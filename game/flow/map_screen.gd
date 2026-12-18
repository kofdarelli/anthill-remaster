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
	screen.post_draw = _draw_icons


const STAR_SPACING := 15.0
const ICON_DX := 6.0


## MapMenu::Draw after the menu's own (AbstractMenu::Draw): one batch with each level's stars (UpdateStars), then
## each level's icon (UpdateIcons), as their sprites stand.
## Stars (level_star, "active" for the stars the best score reached, else "inactive"), one per star tier (the level's
## StarTiers and the win's own): in the level's label_stars_level<K> rect, centred on its height, 15 apart from
## 7.5 in (east labels: flush right), closer together when they do not fit (then from the left).
## Icon: button_level_unlocked_states / _locked_ / button_bosslevel_locked_states (the territory's last level) at
## the label_button_level<K> rect's top left, on its button's state label (idle / active).
func _draw_icons(vis: Visualizer) -> void:
	var camp := Campaign.get_campaign()
	var q := []
	for k in levels.size():
		var lv: Dictionary = camp.levels[levels[k]]
		for side in ["w", "e"]:
			var item := "label_stars_level%d_%s" % [k, side]
			if screen.menu.items(item).is_empty() or not screen._shown(item):
				continue
			var r := screen.menu.item_box(item)
			var col := screen.menu.item_color(item)  # AbstractMenuItem::GetSpriteWorldColor
			var n: int = lv.tiers.size() + 1
			var lit := flow.save.stars(levels[k])
			var sp := STAR_SPACING
			var off := r.size.x - n * STAR_SPACING if side == "e" else 0.0
			if r.size.x - 7.5 < n * STAR_SPACING:
				sp = (r.size.x - 7.5) / n
				off = 0.0
			for i in n:
				var star := SpriteClock.make(flow.menus_scene, "level_star")
				star.hold(flow.menus_scene.label_frame("level_star", "active" if i < lit else "inactive"))
				var pos := Vector2(r.position.x + 7.5 + off + i * sp, r.position.y + r.size.y * 0.5)
				SpriteDraw.flatten_live(flow.menus_scene, star, Transform2D(0.0, pos), col, q, {"@depth": true})
	for k in levels.size():
		var item := "label_button_level%d" % k
		if screen.menu.items(item).is_empty():
			continue
		var open: bool = flow.save.is_unlocked(levels[k])
		var def := "button_level_unlocked_states"
		if not open:
			def = "button_bosslevel_locked_states" if k == levels.size() - 1 else "button_level_locked_states"
		var icon := SpriteClock.make(flow.menus_scene, def)
		var b: Dictionary = screen.buttons.get("button_level%d" % k, {})
		icon.hold(flow.menus_scene.label_frame(def, "active" if b.get("pressed", false) else "idle"))
		# + ICON_DX: measured, not derived (oracle boot frame 560: all seven icons of map0 stand 6 points right of the
		# label's bounds; UpdateIcons reads Polygon::CalculateBounds fields not yet identified)
		var at := screen.menu.item_box(item).position + Vector2(ICON_DX, 0.0)
		SpriteDraw.flatten_live(flow.menus_scene, icon, Transform2D(0.0, at), screen.menu.item_color(item), q, {"@depth": true})
	vis._begin(Visualizer.IDENTITY, "_ZN3imf7MapMenu4DrawEv")
	vis._quads(q, MenuScreen.SCREEN2)
