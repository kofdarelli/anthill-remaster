## imf::GameWonMenu (ctor 0x345c84, Update 0x343f64, Draw 0x344adc; Ghidra addresses, the library's own are 0x10000
## lower): the "level cleared" screen, menu "menu_levelwon" of Sprites/ingame.bin, made by World::Update when the
## simulation reports the level won (level 0: frame 10477).
##
## Constructor: the labels' texts (LocalizationHandler lines; SetText alignments 7 for values and the title, 3 for the
## texts, as the oracle's SetText log shows), both buttons disabled (ButtonMenuItem+0x50, "disabled" label), the
## score parts (MenuData +0 food, +4 kills, +8 -, +0xc bonus) in label_resources / label_kills / label_bonus, the
## target score (+0xcc) their sum, the shown score (+0xd0) 0 (SetScore(0)), the count speed (+0xd4) 100, the button
## timer (+0xc8) 0.5 s; panel_levelwon is a PanelMenuItem (nine TextureFills of Textures/menubg_*, drawn before the
## menu's own quads); the stars: for i = 0.. while label_starpos<i> and label_stars<i> exist, tier n - 1 - i of the
## MenuData's tiers ({threshold, already earned}; tier 0 is {0, best score > 0}, then the level's StarTiers): a
## "star_levelwon" sprite (labels inactive 0, idle 7, active 14) at label_starpos<i>, label_stars<i> = "Completed"
## (i = 0) or ":<threshold>"; an earned tier's star is held on "idle"; a missing tier disables both items.
##
## Update(dt): AbstractMenu::Update; the button timer runs down and at < 0 enables both buttons; the shown score
## counts up: n = int(shown + speed x dt) (at most the target), speed = int(speed + dt x 80) (float32); each star
## takes its item's world colour and position (the item's polygon; 10000, 10000 without one), and when its tier is
## reached and not earned before, on "inactive", goes to "active" and its first visible child plays once (sound
## collect_resource); then its clocks run. SetScore(n) (label_score).
##
## Draw: a PrimitiveBatch (identity) rect over the normalised screen area grown by 10 (-11, -11, 491, 332) in
## (0, 0, 0, label_black's alpha); AbstractMenu::Draw (the panel's fills, the menu's quads, its labels in the menu's
## item order); then a QuadBatch (identity) with the star sprites (skipped while their colour's alpha is 0).
## Continue: the first press finalises the score (shows the target), a press after that ends the menu (+0x6c).
## Play Again: +0x70.
class_name WonMenu
extends RefCounted

const DEF := "menu_levelwon"
## AbstractMenu's items in the order AbstractMenu::Draw walks them (the oracle's LabelMenuItem::Draw marks).
const LABEL_ORDER := ["label_black", "label_title", "label_character_bomber", "label_continue", "label_stars0",
	"label_stars1", "label_stars2", "label_score", "label_scoretext", "label_message", "label_resourcestext",
	"label_killstext", "label_bonustext", "label_resources", "label_kills", "label_bonus", "label_starpos0",
	"label_starpos1", "label_starpos2", "label_stars3", "label_starpos3", "label_playagain"]
const PANEL := ["menubg_t_left", "menubg_top", "menubg_t_right", "menubg_left", "menubg", "menubg_right",
	"menubg_b_left", "menubg_bottom", "menubg_b_right"]

var scene: SceneFile
var menu: GameMenu
var labels := {}  # item -> [font name, text, alignment]
var target := 0  # +0xcc
var shown := -1  # +0xd0
var speed := 100  # +0xd4
var timer := 0.5  # +0xc8
var buttons := {}  # "button_continue" / "button_playagain" -> {points, pressed, disabled}
var stars: Array = []  # {clock: SpriteClock, item, threshold, earned, color, pos}
var on_continue: Callable  # the +0x6c event
var on_restart: Callable  # the +0x70 event


## data: {"title": level title, "parts": [food, kills, other, bonus], "tiers": [[threshold, earned], ...]}
static func make(s: SceneFile, text: Dictionary, data: Dictionary) -> WonMenu:
	var w := WonMenu.new()
	w.scene = s
	w.menu = GameMenu.make(s, DEF)
	w.menu.on_update = w.update
	var parts: Array = data.get("parts", [0, 0, 0, 0])
	var t := func(k: String) -> String: return String(text.get(k, k))
	w.labels["label_title"] = ["map_title", t.call("game_gamewon_title").replace("%1%", String(data.get("title", ""))), 7]
	w.labels["label_message"] = ["map_medium", t.call("game_gamewon_message"), 3]
	w.labels["label_continue"] = ["map_medium", t.call("game_gamewon_button_continue"), 3]
	w.labels["label_playagain"] = ["map_medium", t.call("game_gamewon_button_restart"), 7]
	w.labels["label_scoretext"] = ["map_medium", t.call("game_gamewon_score_label"), 3]
	w.labels["label_resourcestext"] = ["map_medium", t.call("game_gamewon_resources_label"), 3]
	w.labels["label_killstext"] = ["map_medium", t.call("game_gamewon_kills_label"), 3]
	w.labels["label_bonustext"] = ["map_medium", t.call("game_gamewon_bonus_label"), 3]
	w.labels["label_resources"] = ["map_medium", str(parts[0]), 7]
	w.labels["label_kills"] = ["map_medium", str(parts[1]), 7]  # (level 0: food 170, kills 76)
	w.labels["label_bonus"] = ["map_medium", str(parts[3]), 7]
	for b in ["button_continue", "button_playagain"]:
		w.buttons[b] = {"points": [], "pressed": false, "disabled": true}
		w._button_anim(b)
	w.target = int(parts[0]) + int(parts[1]) + int(parts[2]) + int(parts[3])
	w.set_score(0)
	var tiers: Array = data.get("tiers", [[0, false]])
	var i := 0
	while true:
		var pos_item := "label_starpos%d" % i
		var txt_item := "label_stars%d" % i
		if w.menu.items(pos_item).is_empty() or w.menu.items(txt_item).is_empty():
			break
		var k := tiers.size() - 1 - i
		if k < 0 or k >= tiers.size():
			w.menu.set_visible(pos_item, false)  # AbstractMenuItem::SetEnabled(false)
			w.menu.set_visible(txt_item, false)
		else:
			var clk := SpriteClock.make(s, "star_levelwon")
			var st := {"clock": clk, "item": pos_item, "threshold": int(tiers[k][0]), "earned": bool(tiers[k][1]),
				"color": Color(0, 0, 0, 0), "pos": Vector2(10000, 10000)}
			w.stars.append(st)
			w.labels[txt_item] = ["map_medium", t.call("game_gamewon_completed_text") if i == 0 else ":%d" % int(tiers[k][0]), 7]
			if st.earned:
				clk.goto_and_stop(s, "idle")
		i += 1
	return w


## World::StartMenu: the intro (AbstractMenu::StartAnimation(1) with its zero update), then the System's menu update
## in the same frame, also with a zero time (oracle menu probe: two zero updates at frame 10477).
func start_animation() -> void:
	menu.start_animation(GameMenu.INTRO)
	update(0.0)


## GameWonMenu::SetScore: label_score shows n.
func set_score(n: int) -> void:
	if shown != n:
		shown = n
		labels["label_score"] = ["map_title", str(n), 7]


func score_final() -> bool:
	return shown == target


## ButtonMenuItem::UpdateAnimation: "disabled", "active" while pressed, else "idle".
func _button_anim(b: String) -> void:
	var st: Dictionary = buttons[b]
	menu.goto_and_stop(b, "disabled" if st.disabled else ("active" if st.pressed or b == focus else "idle"))


## PC play (MenuNav): the button the keyboard points at, in its "active" look; "" for none.
var focus := ""


func set_focus(b: String) -> void:
	var old := focus
	focus = b
	for x in [old, b]:
		if buttons.has(x):
			_button_anim(x)


func update(dt: float) -> void:
	menu.update(dt)
	if 0.0 < timer:
		timer = F32.sub(timer, dt)
		if timer < 0.0:
			for b in buttons:
				buttons[b].disabled = false
				_button_anim(b)
	var n := int(F32.mla(float(shown), float(speed), dt))
	if target <= n:
		n = target
	speed = int(F32.add(float(speed), F32.mul(dt, 80.0)))
	for st in stars:
		st.color = menu.item_color(st.item)
		var box: Variant = _item_pos(st.item)
		st.pos = box if box != null else Vector2(10000, 10000)
		var clk: SpriteClock = st.clock
		if st.threshold <= n and not st.earned and scene.defs["star_levelwon"].labels.get(clk.frame, "") == "inactive":
			clk.goto_and_stop(scene, "active")
			Sound.cue("collect_resource")  # GameWonMenu::Update: a star earned
			var ch := clk.first_child_at_frame(scene)
			if ch != null:
				ch.once = false
				ch.playing = true
				if ch.done:
					ch.done = false
					ch.frame = 0
					ch.time = 0.0
				ch.once = true
		clk.update(dt)
	set_score(n)


## A star's place: the item's polygon (AbstractMenuItem+0x34) position plus its bounds' corner.
func _item_pos(item: String) -> Variant:
	var st: Variant = menu.item_state(item, false)
	if st == null:
		return null
	return menu.item_box(item).position


## AbstractMenu::Input over the buttons (ButtonMenuItem::Input): a press fires on release over the button.
func input(gi: Dictionary) -> bool:
	var used := false
	for b in ["button_continue", "button_playagain"]:
		var st: Dictionary = buttons[b]
		var box := menu.item_box(b)
		st.points = [box.position, Vector2(box.end.x, box.position.y), box.end, Vector2(box.position.x, box.end.y)]
		st.visible = menu.item_state(b) != null
		var was: bool = st.pressed
		var r := UiButtons.item_input(st, gi)
		if was != st.pressed:
			_button_anim(b)
		if r[1]:
			Sound.cue("menu_select")  # ButtonMenuItem::Input
			if b == "button_continue":
				if score_final():
					if on_continue.is_valid():
						on_continue.call()
				else:
					set_score(target)  # FinalizeScore
			elif on_restart.is_valid():
				on_restart.call()
		used = used or r[0]
	return used


## The draw list ops of GameWonMenu::Draw, through the Visualizer's helpers (its batches, quads and labels).
func draw(vis: Visualizer, screen2: Array) -> void:
	var black := menu.item_color("label_black")
	vis.ops.append(["pbegin", 1, Visualizer.IDENTITY])
	vis.ops.append(["prect", [-11.0, -11.0, 491.0, 332.0], Visualizer.c32(Color(0, 0, 0, black.a))])
	# PanelMenuItem::PreDraw: the nine fills (Textures/menubg_*) over the panel's box, 32-unit corners
	var pst: Variant = menu.item_state("panel_levelwon")
	if pst != null:
		# PanelMenuItem::Initialize keeps a border of 36 (+0x5c, the constant GameWonMenu passes): the box grows by half
		# of it on every side (oracle: 83, 32 .. 390, 276 around the item's 101, 50 .. 372, 258)
		var b := menu.item_box("panel_levelwon").grow(18.0)
		var xs := [b.position.x, F32.add(b.position.x, 32.0), F32.sub(b.end.x, 32.0), b.end.x]
		var ys := [b.position.y, F32.add(b.position.y, 32.0), F32.sub(b.end.y, 32.0), b.end.y]
		var col := Visualizer.c32(pst.color)
		for r in 3:
			for c in 3:
				var rect := [xs[c], ys[r], F32.sub(xs[c + 1], xs[c]), F32.sub(ys[r + 1], ys[r])]
				vis.ops.append(["fill", "Textures/%s[4444].png" % PANEL[r * 3 + c], 1, 1, rect, 0.0, col,
					[1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, rect[0], rect[1], 0.0, 1.0]])
	vis._begin(Visualizer.IDENTITY, "AbstractMenu::Draw (GameWonMenu)")
	var q := []
	menu.draw(q)
	vis._quads(q, screen2)
	for item in LABEL_ORDER:
		if not labels.has(item) or menu.item_state(item, false) == null:
			continue
		var l: Array = labels[item]
		vis._label_at(menu.item_box(item), BmFont.get_font(l[0]), l[1], l[2], menu.item_color(item), screen2)
	vis._begin(Visualizer.IDENTITY, "GameWonMenu::Draw")
	q = []
	for st in stars:
		if st.color.a <= 0.0:
			continue
		SpriteDraw.flatten_clock(scene, st.clock, Transform2D(0.0, st.pos), st.color, q, {"@depth": true})
	vis._quads(q, screen2)
