## The level's own menus over the game (Sprites/ingame.bin): the pause menu (menu_pause, opened by ui_top's
## button_pause: Continue, Restart, Close = back to the map) and the game over menu (menu_gameover, when the hive is
## destroyed: Play again, Close = back to the map, the level's hint).
## Built on MenuScreen like the boot menus, but NOT yet checked against oracle draw lists (no oracle dump of a paused
## or lost level so far): item names, texts and fonts come from the scene file and the text keys, the label fonts
## and alignments follow the won screen's.
class_name LevelMenus
extends RefCounted

var scene: SceneFile
var text := {}
var pause: MenuScreen = null
var over: MenuScreen = null
var on_continue: Callable
var on_restart: Callable
var on_exit: Callable
var pause_box := Rect2()  # ui_top's button_pause, where it stands when idle


func _init(ingame: SceneFile, t: Dictionary) -> void:
	scene = ingame
	text = t
	var top := GameMenu.make(scene, "ui_top")
	top.start_animation(GameMenu.IDLE)
	pause_box = top.item_box("button_pause")


func _t(k: String) -> String:
	return String(text.get(k, k))


func open() -> MenuScreen:
	return pause if pause != null else over


func open_pause() -> void:
	pause = MenuScreen.make(scene, "menu_pause", ["label_title", "label_continue", "label_playagain", "label_close"])
	pause.label("label_title", "map_title", _t("game_pause_title"), 7)
	pause.label("label_continue", "map_medium", _t("game_pause_button_continue"), 7)
	pause.label("label_playagain", "map_medium", _t("game_pause_button_restart"), 7)
	pause.button("button_continue", func() -> void:
		pause.menu.exit()
		pause.set_meta("on_outro", func() -> void:
			pause = null
			if on_continue.is_valid():
				on_continue.call()))
	pause.button("button_playagain", func() -> void: _call(on_restart))
	pause.button("button_close", func() -> void: _call(on_exit))
	pause.start_intro()


func open_game_over(level_name: String) -> void:
	over = MenuScreen.make(scene, "menu_gameover", ["label_black", "label_title", "label_playagain", "label_messagetitle", "label_message"])
	over.label("label_title", "map_title", _t("game_gameover_title"), 7)
	over.label("label_playagain", "map_medium", _t("game_gameover_button_restart"), 7)
	over.label("label_messagetitle", "map_title", _t("menu_gameover_hint_title"), 0)
	var hint := "menu_gameover_hint_" + level_name
	over.label("label_message", "map_medium", _t(hint) if text.has(hint) else "", 1)
	over.button("button_playagain", func() -> void: _call(on_restart))
	over.button("button_close", func() -> void: _call(on_exit))
	over.start_intro()


func _call(c: Callable) -> void:
	if c.is_valid():
		c.call()


## The game's input while no menu is open: a tap on the pause button opens the pause menu (returns true).
func game_input(gi: Dictionary) -> bool:
	if open() == null and gi.get("began", false) and pause_box.has_point(gi.get("down_pos", Vector2(-99, -99))):
		open_pause()
		return true
	return false


func update(dt: float) -> void:
	var m := open()
	if m == null:
		return
	var was := m.menu.outro_done
	m.update(dt)
	if m.menu.outro_done and not was and m.has_meta("on_outro"):
		(m.get_meta("on_outro") as Callable).call()


func input(gi: Dictionary) -> bool:
	var m := open()
	return m != null and m.input(gi)


func draw(vis: Visualizer) -> void:
	var m := open()
	if m != null:
		m.draw(vis)
