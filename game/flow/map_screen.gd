## MapMenu (menu_levelmap<N>, ctor 0x3b3cc4): a territory's levels. The panel (panel_levelmap, nine fills), the
## territory's long title, the paths between the levels (PathMenuItem), per level a button (button_level<K>) with its
## (<K>: the level's own number, as in its name: territory 1 has button_level7 to button_level13)
## title (label_title_level<K>_<w|e>: map_medium, aligned to the west 8 or the east 2 of the icon), an icon place
## (label_button_level<K>) and a stars place (label_stars_level<K>_<w|e>), both drawn by MapMenu::Draw.
## A level's button starts the level (MapMenu::OnLevelPressed -> CampaignMenu::OnLevelSelected -> Menus::StartGame);
## a locked level's button takes no input.
class_name MapScreen
extends RefCounted

var flow: GameFlow
var index := 0
var screen: MenuScreen
var levels: Array = []  # level names, in the territory's order (button_<name>)
var paths: Array = []  # [PathMenuItem name, level index]: path_<level>_<n> for n = 0, 1.. while the menu has one


func _init(f: GameFlow, i: int) -> void:
	flow = f
	index = i
	var camp := Campaign.get_campaign()
	var ter: Dictionary = camp.territories[i]
	levels = ter.levels
	var def := "menu_levelmap%d" % i
	var order := ["label_maptitle"]
	screen = MenuScreen.make(f.menus_scene, def, order)
	var probe := screen.menu
	for k in levels.size():
		var j := 0
		while not probe.items("path_%s_%d" % [levels[k], j]).is_empty():
			paths.append(["path_%s_%d" % [levels[k], j], k])
			order.append(paths[-1][0])
			j += 1
	for k in levels.size():
		for side in ["w", "e"]:
			order.append("label_stars_%s_%s" % [levels[k], side])
			order.append("label_title_%s_%s" % [levels[k], side])
		order.append("label_button_%s" % levels[k])
	screen.panel = "panel_levelmap"
	screen.panel_grow = 18.0
	screen.label("label_maptitle", "map_title", f.t(String(ter.long_title)), 7)
	for k in levels.size():
		var lv: Dictionary = camp.levels[levels[k]]
		for side in ["w", "e"]:
			var item := "label_title_%s_%s" % [levels[k], side]
			if not screen.menu.items(item).is_empty():
				screen.label(item, "map_medium", f.t(String(lv.title)), 8 if side == "w" else 2)
		screen.button("button_%s" % levels[k], f.start_game.bind(levels[k]), not f.save.is_unlocked(levels[k]))
	screen.post_draw = _draw_icons
	for pth in paths:
		screen.item_draws[pth[0]] = _draw_path.bind(pth[0], pth[1])


const STAR_SPACING := 15.0
const ICON_DEF := "button_level_states"


## MapMenu::Draw after the menu's own (AbstractMenu::Draw): one batch with each level's stars (UpdateStars), then
## each level's icon (UpdateIcons), as their sprites stand.
## Stars (level_star, "active" for the stars the best score reached, else "inactive"), one per star tier (the level's
## StarTiers and the win's own): in the level's label_stars_level<K> rect, centred on its height, 15 apart from
## 7.5 in (east labels: flush right), closer together when they do not fit (then from the left).
## Icon: button_level_states on the level's state label (unlocked, disabled, cleared, unlocked_boss, disabled_boss)
## at the label_button_level<K> rect's top left, its state sprite on the button's label (idle / active).
func _draw_icons(vis: Visualizer) -> void:
	var camp := Campaign.get_campaign()
	var q := []
	for k in levels.size():
		var lv: Dictionary = camp.levels[levels[k]]
		for side in ["w", "e"]:
			var item := "label_stars_%s_%s" % [levels[k], side]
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
		var item := "label_button_%s" % levels[k]
		if screen.menu.items(item).is_empty():
			continue
		# the ctor: button_level_states held on the level's state (Location+0x14, boss: Location+8, here the
		# territory's last level); UpdateIcons: its first visible child held on "idle" or "active" (the button
		# pressed, +0x51), the sprite at the item polygon's position + scale x its cached bounds minimum (+0x30, +0x34;
		# with a rotation Polygon::CalculateBounds), i.e. the label's box. The 6-unit (cleared: 10, -24) offsets are
		# the state sprites' own places inside button_level_states.
		var boss := k == levels.size() - 1
		var state_label: String = ["disabled", "unlocked", "cleared"][flow.save.state(levels[k])]
		if boss and state_label != "cleared":
			state_label += "_boss"
		var icon := SpriteClock.make(flow.menus_scene, ICON_DEF)
		icon.hold(flow.menus_scene.label_frame(ICON_DEF, state_label))
		var kid := icon.first_child_at_frame(flow.menus_scene)
		var b: Dictionary = screen.buttons.get("button_%s" % levels[k], {})
		if kid != null:
			kid.hold(flow.menus_scene.label_frame(kid.def_name, "active" if b.get("pressed", false) else "idle"))
		var at := screen.menu.item_box(item).position
		SpriteDraw.flatten_live(flow.menus_scene, icon, Transform2D(0.0, at), screen.menu.item_color(item), q, {"@depth": true})
	vis._begin(Visualizer.IDENTITY, "_ZN3imf7MapMenu4DrawEv")
	vis._quads(q, MenuScreen.SCREEN2)


const PATH_DOT := "Textures/path_dot_map[4444].png"
const PATH_STEP := 5.0  # MapMenu's ctor: PathMenuItem+0x48 = 5.0 (the item's own default is 16)
const K255 := 0.003921568859368563  # 1/255 as float32 (literal at 0x3b8724)


## PathMenuItem (Update 0x3b8748, Draw 0x3b8530; TexturePath::Draw 0x323c94): each update the item's "path"
## polygon marker in world coordinates (SpriteGetPolygonMarker) becomes a Spline2D (Generate); Draw begins its own
## batch (identity view) and TexturePath::Draw puts path_dot_map every 5 units from length 0, int(length / 5) dots,
## each centred on its point (minus half the texture size over the content scale: 2.5 / 2). Colour: the item's colour (MapMenu: 0x9e, 0x42,
## 0, 0xaa; 0xed, 0x64, 0, 0xff once the level is cleared) times GetSpriteColor's alpha byte / 255, per channel.
func _draw_path(vis: Visualizer, item: String, k: int) -> void:
	if screen.menu.item_state(item) == null:
		return
	var st: Variant = screen.menu.item_state(item, false)
	var pts := []
	for q in flow.menus_scene.shape_points(String(st.node.def_name), "path"):
		pts.append(st.xf * q)
	var sp := Spline2D.new()
	sp.generate(pts)
	var base := [0x9e, 0x42, 0x00, 0xaa]
	if flow.save.state(levels[k]) == 2:
		base = [0xed, 0x64, 0x00, 0xff]
	var a := float(clampi(int(screen.menu.item_color(item).a * 255 + 0.0001), 0, 255))
	var col := 0
	for c in 4:
		col |= int(F32.mul(F32.mul(float(base[c]), K255), a)) << (8 * c)
	vis._begin(Visualizer.IDENTITY, "_ZN3imf12PathMenuItem4DrawEv")
	if sp.table.is_empty():
		return
	var n := int(F32.div(sp.total_length(), PATH_STEP))
	for i in n:
		var p := sp.get_point(F32.mul(float(i), PATH_STEP))
		var x := F32.mla(p.x, 2.5, -0.5)
		var y := F32.mla(p.y, 2.5, -0.5)
		vis.ops.append(["quad", vis._batch, PATH_DOT, col, [0.0, 0.0, 2.5, 2.5], [0.0, 0.0], 0,
			[1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, x, y, 0.0, 1.0], MenuScreen.SCREEN2])
