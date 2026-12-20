## imf::AbstractMenu with its SwitchMenuItem (decompile 0x33b710..0x33e438, SwitchMenuItem 0x366910..0x369f8c):
## one menu sprite of a scene file and its clocks, the idle / intro / outro animation and the menu items the code
## drives by instance name (buttons' states, visibility).
##
## Construction (AbstractMenu::AbstractMenu): the menu's sprite tree at the screen centre (ScreenSize / 2 = 240, 160),
## held on the frame of the screen format's label ("iphone") when it has one; the switch sprite (+0x64) is the root's
## first child in range there (menu_popup_iphone, ui_iphone), or the root itself (ui_banner has no format labels).
## The switch gets Sprite+0x6c: SpriteSimulator updates all its visible children, in their frame range or not, so the
## idle, intro and outro clips all keep running (the tutorial's button_close pulse runs in all three copies). The
## SwitchMenuItem starts with animation 3 (none) and its sprite hidden, so nothing under it runs until the first
## StartAnimation.
##
## StartAnimation(n) (AbstractMenu 0x33b9c8 -> SwitchMenuItem 0x366910): the switch is shown, goes to and stops on its
## label ("idle" 0, "intro" 1, "outro" 2); for intro and outro its last child in range (the clip of that label) plays
## once from frame 0; then the menu's Update runs with a zero time (the subclass's Update: ToolbarBanner goes from idle
## to its outro there).
##
## Update (0x33bad0): the whole tree's clocks (SpriteSimulator::UpdateSprite), then SwitchMenuItem::Update
## (0x366bc0): when the switch's last child in range is done, its done flag is cleared and the intro goes to idle
## (SwitchMenuItem::StartAnimation(0): no zero update) or the outro ends (outro_done: AbstractMenu::OnOutroEnded,
## +0x68). The menu is drawn where its tree stands: hidden nodes and their subtrees neither run nor draw.
## Evidence B: tools/oracle/menu_probe.py logs every StartAnimation, PlayOnce, visibility change and the menus'
## trees; docs/PORT.md "Menus".
class_name GameMenu
extends RefCounted

const LABELS := ["idle", "intro", "outro"]
const IDLE := 0
const INTRO := 1
const OUTRO := 2
const NONE := 3

var scene: SceneFile
var def_name := ""
var root: SpriteClock
var switch: SpriteClock
var anim := NONE  # SwitchMenuItem+0x6c
var outro_done := false  # AbstractMenu+0x68
var origin := Vector2(240.0, 160.0)  # the root's position: ScreenSize / 2
## The subclass's Update (ToolbarBanner, ToolbarSimpleBanner): StartAnimation's zero-time update calls it.
var on_update: Callable
var _items_cache := {}  # item name -> the nodes named so (items)
var _chains_cache := {}  # item name -> the paths from the switch to the nodes named so (item_state)


static func make(s: SceneFile, def: String, format := "iphone") -> GameMenu:
	var m := GameMenu.new()
	m.scene = s
	m.def_name = def
	m.root = SpriteClock.make(s, def)
	m.root.name = def
	var f := s.label_frame(def, format)
	if f < 0:
		m.switch = m.root
	else:
		m.root.hold(f)
		m.switch = m.root.first_child_in_order()
	m.switch.all_kids = true
	# SwitchMenuItem::FindMenuItems: a sprite named animation... (no menu item) starts playing, looping
	# (menu_upgrades' animation_star; oracle level 0 frames 10738, 10740)
	for n in m.switch.find_prefix("animation"):
		n.do_play()
	m.root.update(0.0)
	m.switch.visible = false  # SwitchMenuItem's constructor: SpriteSetVisible(false) on its own sprite
	return m


func start_animation(n: int) -> void:
	_switch_start(n)
	outro_done = false
	if on_update.is_valid():
		on_update.call(0.0)
	else:
		update(0.0)


## AbstractMenu::Exit: the outro, unless it already runs.
func exit() -> void:
	if anim != OUTRO:
		start_animation(OUTRO)


func _switch_start(n: int) -> void:
	anim = n
	switch.visible = true
	switch.goto_and_stop(scene, LABELS[n])
	if n == INTRO or n == OUTRO:
		var c := switch.last_child_at_frame()
		if c != null:
			c.play_once()


func update(dt: float) -> void:
	root.update(dt)
	var c := switch.last_child_at_frame()
	if c != null and c.done:
		c.done = false
		if anim == INTRO:
			_switch_start(IDLE)
		elif anim == OUTRO:
			outro_done = true


## The nodes of the menu named `item` (every copy: an item is found by instance name under the switch sprite).
func items(item: String) -> Array:
	# the sprite tree is made once and never changes its shape: the nodes named `item` are looked for once
	# (callers go through the array, never change it)
	var c: Variant = _items_cache.get(item)
	if c == null:
		c = switch.find_all(item)
		_items_cache[item] = c
	return c


## AbstractMenuItem::SpriteSetVisible: every node named `item` and its subtree.
func set_visible(item: String, v: bool) -> void:
	for n in items(item):
		n.set_visible_tree(v)


## AbstractMenuItem::SpriteSetPosition: the local position of every node named `item`.
func set_pos(item: String, p: Vector2) -> void:
	switch.set_pos_all(item, p)


## The GetSpriteColor of an item: its world colour (the original premultiplies it by its alpha; the port's draw
## list does that when it packs colours, Visualizer.c32), 0 when it is not drawn.
func item_color(item: String) -> Color:
	var st: Variant = item_state(item)
	if st == null or not switch.visible:
		return Color(0, 0, 0, 0)
	return st.color


## AbstractMenuItem::SpriteGotoAndPlay(f): every node named `item` plays (looping) from frame f.
func goto_and_play(item: String, f: int) -> void:
	for n in items(item):
		n.goto_and_play(f)


## AbstractMenuItem::SpriteGotoAndStop (ButtonMenuItem::UpdateAnimation: "idle", "active", "disabled").
func goto_and_stop(item: String, label: String) -> void:
	for n in items(item):
		n.goto_and_stop(scene, label)


## The world transform and colour of the first node named `item` in the drawn part of the tree (its key transforms
## at its parents' frames), as SpriteSimulator leaves them at +0xa4.. and +0x94 for the item's polygon and
## GetSpriteColor; null when the node is not in its parent's frame range or is hidden somewhere above it.
## vis: hidden nodes (Sprite+0x5c) end the search (GetSpriteColor); without it only the frame ranges count (the
## item's polygon, which keeps its place while the item is hidden).
func item_state(item: String, vis := true) -> Variant:
	# The first node named `item` in the preorder walk of the drawn part of the tree. The walk is the same as
	# _find_state's, but along the paths to the nodes of that name (made once: the tree's shape never changes), so a
	# lookup costs the depth of the tree and not its size. Same arithmetic, in the same order.
	var chains: Array = _chains_cache.get(item, [])
	if not _chains_cache.has(item):
		chains = []
		_collect_chains(switch, [], item, chains)
		_chains_cache[item] = chains
	if chains.is_empty():
		return null
	var base := _base()
	for chain in chains:
		var xf := base
		var col := Color.WHITE
		var ok := true
		var last: SpriteClock = null
		for link in chain:
			var node: SpriteClock = link[0]
			var k: SpriteClock = link[1]
			if (vis and not k.visible) or node.frame < k.start or node.frame > k.end:
				ok = false
				break
			var st: Array = scene.inst_state(node.def_name, node.frame, link[3])
			if vis and not st[0]:
				ok = false
				break
			if k.pos == null:
				xf = xf * (st[1] as Transform2D)
			else:
				xf = xf * _local(link[2], SceneFile.key_at(link[2].keys, node.frame), k.pos)
			col = col * (st[2] as Color)
			last = k
		if ok:
			return {"xf": xf, "color": col, "node": last}
	return null


## Every path (a list of [parent clock, child clock, the child's instance]) from `node` down to a clock named `item`,
## in the preorder walk's order; a path ends at its first named clock.
func _collect_chains(node: SpriteClock, path: Array, item: String, out: Array) -> void:
	var insts: Array = scene.defs.get(node.def_name, {}).get("instances", [])
	for i in node.kids.size():
		var k: SpriteClock = node.kids[i]
		var p := path + [[node, k, insts[i], i]]
		if k.name == item:
			out.append(p)
		else:
			_collect_chains(k, p, item, out)


func _base() -> Transform2D:
	# the switch's transform under the root: the root at the screen centre, the switch at its instance position
	if switch == root:
		return Transform2D(0.0, origin)
	var insts: Array = scene.defs[def_name].instances
	for i in root.kids.size():
		if root.kids[i] == switch:
			var inst: Dictionary = insts[i]
			var k := SceneFile.key_at(inst.keys, root.frame)
			return Transform2D(0.0, origin) * _local(inst, k)
	return Transform2D(0.0, origin)


static func _local(inst: Dictionary, k: Dictionary, at: Variant = null) -> Transform2D:
	var base: Vector2 = at if at != null else Vector2(inst.x, inst.y)
	var pos := base + Vector2(k.get("x", 0.0), k.get("y", 0.0))
	var sc := Vector2(inst.sx * k.get("sx", 1.0), inst.sy * k.get("sy", 1.0))
	return Transform2D(inst.rot + k.get("rot", 0.0), sc, 0.0, pos)


static func _colour(inst: Dictionary, k: Dictionary) -> Color:
	var rgba: Array = inst.rgba
	var kc: Array = k.get("rgba", [1.0, 1.0, 1.0, 1.0])
	return Color(rgba[0] * kc[0], rgba[1] * kc[1], rgba[2] * kc[2], rgba[3] * kc[3])


func _find_state(node: SpriteClock, xf: Transform2D, col: Color, item: String, vis: bool) -> Variant:
	var d: Dictionary = scene.defs.get(node.def_name, {})
	var insts: Array = d.get("instances", [])
	for i in node.kids.size():
		var k: SpriteClock = node.kids[i]
		if (vis and not k.visible) or node.frame < k.start or node.frame > k.end:
			continue
		var inst: Dictionary = insts[i]
		var key := SceneFile.key_at(inst.keys, node.frame)
		if vis and not key.get("visible", true):
			continue
		var t := xf * _local(inst, key, k.pos)
		var c := col * _colour(inst, key)
		if k.name == item:
			return {"xf": t, "color": c, "node": k}
		var r: Variant = _find_state(k, t, c, item, vis)
		if r != null:
			return r
	return null


## The item's box: its `bounds` shape through its world transform (AbstractMenuItem::UpdatePolygon; the polygon's
## bounds as LabelMenuItem::Draw and ToolbarBanner::Draw place it).
func item_box(item: String) -> Rect2:
	var st: Variant = item_state(item, false)
	if st == null:
		return Rect2()
	var pts := scene.shape_points(String(st.node.def_name), "bounds")
	if pts.size() < 3:
		return Rect2(st.xf.origin, Vector2.ZERO)
	var r := Rect2(st.xf * pts[0], Vector2.ZERO)
	for q in pts:
		r = r.expand(st.xf * q)
	return r


## AbstractMenu::Draw: the switch sprite (SpriteVisualizer::DrawSprite) as quads, each bitmap at its instance's
## depth (model z); ctl as SpriteDraw.flatten_live takes it.
func draw(out: Array, ctl := {}) -> void:
	if not switch.visible:
		return
	var c := {"@depth": true}
	c.merge(ctl, true)
	SpriteDraw.flatten_live(scene, switch, _base(), Color.WHITE, out, c)
