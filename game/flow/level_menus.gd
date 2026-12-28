## The level's own World menus (Sprites/ingame.bin), each run in the World's menu slot (World+0xa4, Visualizer.world_menu)
## as the won screen is: it gets the frame's time first, everything after it a zero time; it is drawn last in
## World::Draw and takes the World's input alone (GameWorld.menu_input).
##
## PauseMenu (ctor 0x34b5a0, Draw 0x34e1b8), made by World::DoPause when ui_top's button_pause fires (oracle,
## level 11: down at 300, released at 302, the menu drawn from 302): menu_pause with label_title "Paused" (map_title,
## SetText alignment 7), label_continue "Continue" (3), label_playagain "Restart" (7), label_close "Exit" (7) and
## panel_pause (nine fills, border 36). Draw: a PrimitiveBatch (identity) rect (-11, -11, 491, 332) in (0, 0, 0,
## label_black's alpha), then AbstractMenu::Draw. Continue (+0x6c, World's handler) removes the menu at once, no outro
## (oracle: tap at 400, released 402, gone from 403); Restart (+0x70) and Exit (+0x74) start the System's transition.
##
## GameOverMenu (ctor 0x35c96c, Draw 0x35be74), made by World::Update once the hive is destroyed (level 11 with no
## input: the hive dies at frame 4537, the menu is drawn from 4538): menu_gameover with label_title "Game Over" (7),
## label_close "Exit" (7), label_playagain "Restart" (3), label_messagetitle "Hint:" (0), label_message (1):
## menu_gameover_hint_<level> when the text table has it, else menu_gameover_hint_universal<Next(count)> from the
## shared randomizer; panel_gameover; drawn as the pause menu.
## Evidence B: build/oracle/draws/level11_pause_*.json, level11_lost_*.json (tools/oracle/draw_frames.py --name/--taps).
class_name LevelMenus
extends RefCounted

const PAUSE_ORDER := ["label_black", "label_close", "label_continue", "label_playagain", "label_title"]
const OVER_ORDER := ["label_black", "label_close", "label_playagain", "label_title", "label_message", "label_messagetitle"]

var scene: SceneFile
var text := {}
var vis: Visualizer
var world: GameWorld
var level_name := ""
var on_restart: Callable
var on_exit: Callable
var on_lost: Callable  # the hive is gone, before the menu is made
var pause_box := Rect2()  # ui_top's button_pause, where it stands when idle


func _init(v: Visualizer, w: GameWorld, t: Dictionary, level: String) -> void:
	vis = v
	world = w
	scene = v.ingame
	text = t
	level_name = level
	var top := GameMenu.make(scene, "ui_top")
	top.start_animation(GameMenu.IDLE)
	pause_box = top.item_box("button_pause")
	vis.lost_menu = open_game_over


func _t(k: String) -> String:
	return String(text.get(k, k))


## The World menu open now (pause or game over), or null.
func open() -> MenuScreen:
	return vis.world_menu


func is_pause() -> bool:
	return vis.world_menu != null and vis.world_menu.name == "menu_pause"


func _start(m: MenuScreen) -> void:
	vis.world_menu = m
	world.menu_input = m.input
	m.start_intro()


func _close() -> void:
	vis.world_menu = null
	world.menu_input = Callable()


## PauseMenu::Draw and GameOverMenu::Draw before AbstractMenu::Draw: the dark rect in label_black's alpha.
static func _dark(m: MenuScreen) -> Callable:
	return func(v: Visualizer) -> void:
		v.ops.append(["pbegin", 1, Visualizer.IDENTITY])
		v.ops.append(["prect", [-11.0, -11.0, 491.0, 332.0], Visualizer.c32(Color(0, 0, 0, m.menu.item_color("label_black").a))])


func open_pause() -> void:
	var m := MenuScreen.make(scene, "menu_pause", PAUSE_ORDER)
	m.paused_by_transition = false
	m.panel = "panel_pause"
	m.panel_grow = 18.0
	m.label("label_title", "map_title", _t("game_pause_title"), 7)
	m.label("label_continue", "map_medium", _t("game_pause_button_continue"), 3)
	m.label("label_playagain", "map_medium", _t("game_pause_button_restart"), 7)
	m.label("label_close", "map_medium", _t("game_pause_button_exit"), 7)
	m.button("button_continue", _close)
	m.button("button_playagain", func() -> void: _call(on_restart))
	m.button("button_close", func() -> void: _call(on_exit))
	m.pre_draw = _dark(m)
	_start(m)


func open_game_over() -> MenuScreen:
	_call(on_lost)
	var m := MenuScreen.make(scene, "menu_gameover", OVER_ORDER)
	m.paused_by_transition = false
	m.panel = "panel_gameover"
	m.panel_grow = 18.0
	m.label("label_title", "map_title", _t("game_gameover_title"), 7)
	m.label("label_close", "map_medium", _t("game_gameover_button_exit"), 7)
	m.label("label_playagain", "map_medium", _t("game_gameover_button_restart"), 3)
	m.label("label_messagetitle", "map_title", _t("menu_gameover_hint_title"), 0)
	var hint := "menu_gameover_hint_" + level_name
	if not text.has(hint):
		var n := 0
		while text.has("menu_gameover_hint_universal%d" % n):
			n += 1
		hint = "menu_gameover_hint_universal%d" % world.sim.rng.next_n(n)
	m.label("label_message", "map_medium", _t(hint), 1)
	if world.sim.spawns.inf != null:
		# Infinity always ends here. The original shows the score on a menu of its own (GameWonSurvivalMenu, not
		# ported); the hint's place shows it instead.
		m.label("label_messagetitle", "map_title", "Score: %d" % world.sim.score, 0)
		m.label("label_message", "map_medium", "Best score: %d" % maxi(world.sim.score, vis.best_score), 1)
	m.button("button_playagain", func() -> void: _call(on_restart))
	m.button("button_close", func() -> void: _call(on_exit))
	m.pre_draw = _dark(m)
	_start(m)
	return m


func _call(c: Callable) -> void:
	if c.is_valid():
		c.call()


## ToolbarTop's button_pause (World::Input, no World menu open): the finger lifted on it fires the button, which
## opens the pause menu (World::DoPause; oracle, level 11: down at 300, up at 302, the menu drawn from 302, the world
## still from 302 on); the touch goes no further (returns true).
func pause_input(gi: Dictionary) -> bool:
	if vis.world_menu == null and vis.won == null and gi.get("up", false) \
			and pause_box.has_point(gi.get("up_pos", Vector2(-99, -99))):
		open_pause()
		return true
	return false
