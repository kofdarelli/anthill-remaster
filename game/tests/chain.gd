## The game's chain, headless, through main.gd as the window runs it (nothing saved to user://): the boot menus with
## the oracle's taps (build/oracle/draws/boot_log.jsonl) to level 0; in the level the pause button, the pause menu's
## Continue and Restart, the game over menu's Play Again (Restart), the pause menu's Close, back on the map; then a won level 0 (sim.won set and its score given) through the won screen's Continue,
## level 1 open and the best score kept; the upgrades menu it opens (a purchase, the cheats through Buy stars, Back to
## the campaign, Upgrades again, the bought upgrade in the next level); the local best scores.
##   godot --headless --audio-driver Dummy --path game -s res://tests/chain.gd
extends SceneTree

var main: Node
var fails := 0


func check(what: String, ok: bool) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func tap(p: Vector2) -> void:
	main.pending.append(["Began", [p]])
	main._physics_process(0.0)
	main.pending.append(["Ended", [p]])


func run(n: int) -> void:
	for i in n:
		main._physics_process(0.0)


func _initialize() -> void:
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	main = load("res://main.gd").new()
	get_root().add_child(main)
	if main.save == null:
		main._ready()  # a script's tree readies its nodes on the first frame, after _initialize
	main.save.persist = false
	main.save.unlocked = {"level0": true}
	main.save.best = {}
	var taps := {}
	for line in FileAccess.get_file_as_string(root.path_join("build/oracle/draws/boot_log.jsonl")).split("\n"):
		if line.begins_with("[\"tap\""):
			var r: Array = JSON.parse_string(line)
			taps[int(r[1])] = Vector2(r[3], r[4])
	for f in range(1, 700):
		if taps.has(f):
			tap(taps[f])
		else:
			run(1)
		if main.sim != null:
			break
	check("level 0 started from the map (boot frame %d)" % main.flow.frame, main.sim != null and main.level_name == "level0")
	run(600)
	var pb: Rect2 = main.menus.pause_box
	tap(pb.get_center())
	run(60)
	check("pause menu open", main.menus.is_pause())
	# Continue: the menu goes at once and the game runs on
	tap(main.menus.open().menu.item_box("button_continue").get_center())
	run(1)
	var uc: int = main.sim.update_count
	run(10)
	check("Continue closes the pause menu", main.menus.open() == null and main.sim.update_count == uc + 10)
	# Restart from the pause menu: the level again from its start
	tap(pb.get_center())
	run(60)
	var old_sim: Simulator = main.sim
	tap(main.menus.open().menu.item_box("button_playagain").get_center())
	run(90)
	check("Restart from pause starts the level again", main.sim != null and main.sim != old_sim
		and main.menus.open() == null and main.level_name == "level0")
	# Play Again from the game over menu: the level again from its start
	run(30)
	main.menus.open_game_over()
	run(60)
	old_sim = main.sim
	tap(main.menus.open().menu.item_box("button_playagain").get_center())
	run(90)
	check("Play Again from game over starts the level again", main.sim != null and main.sim != old_sim
		and main.menus.open() == null)
	run(30)
	tap(pb.get_center())
	run(60)
	var close: Rect2 = main.menus.open().menu.item_box("button_close")
	tap(close.get_center())
	run(40)
	check("back on the menus after Close", main.sim == null and main.flow.state == 1)
	run(120)
	check("map0 open again", main.flow.campaign != null and main.flow.campaign.map != null)
	# a won level 0: straight to the won screen's Continue
	main._start_level("level0")
	main.sim.won = true
	main.sim.score = 1234
	main._to_map()
	check("best score kept", main.save.best_score("level0") == 1234)
	check("level 1 open", main.save.is_unlocked("level1"))
	check("back on the menus after the win", main.sim == null and main.flow.state == 1)
	run(10)
	# after a win the upgrades menu (Menus::StartPostLoadingMenu: GotoUpgradeScreen), its stars, a purchase, the cheats
	# through Buy stars, Back to the campaign menu with the level's territory open, Upgrades from there
	run(120)
	var um: MenuScreen = main.flow.current
	check("upgrades menu after the win", um != null and um.name == "menu_upgrades"
		and um.labels.label_starsleft_number[1] == str(main.save.free_stars()) and main.save.free_stars() >= 1)
	var free: int = main.save.free_stars()
	tap(um.menu.item_box("button_worker_skill0").get_center())
	run(5)
	check("Speed's info box open", main.flow.upgrades.current == 1 and main.flow.upgrades.selected == "worker_upgrade0")
	tap(um.menu.item_box("button_upgrade").get_center())
	run(5)
	check("Speed bought for 1 star", main.save.has_upgrade("worker_upgrade0") and main.save.free_stars() == free - 1
		and main.flow.upgrades.current == 0)
	tap(um.menu.item_box("button_buystars").get_center())
	run(90)
	var cm: MenuScreen = main.flow.current
	check("cheats open from Buy stars", cm != null and cm.name == "menu_rate" and cm.labels.label_title[1] == "Cheats")
	tap(cm.menu.item_box("button_rate").get_center())
	run(5)
	check("45 stars cheat on", main.save.cheats.stars_tier2 and main.save.bonus_stars() == 45
		and String(cm.labels.label_rate[1]).ends_with("On"))
	tap(cm.menu.item_box("button_rate").get_center())
	run(5)
	check("45 stars cheat off again", not main.save.cheats.stars_tier2 and main.save.bonus_stars() == 0)
	tap(cm.menu.item_box("button_mainmenu").get_center())
	run(120)
	check("Back from the cheats to the upgrades menu", main.flow.current != null and main.flow.current.name == "menu_upgrades")
	tap(main.flow.current.menu.item_box("button_mainmenu").get_center())
	run(120)
	check("Back from the upgrades to the campaign, territory open", main.flow.campaign != null
		and main.flow.current == main.flow.campaign.screen and main.flow.campaign.map != null)
	var ctl: MenuScreen = main.flow.campaign.control
	tap(ctl.menu.item_box("button_upgrades").get_center())
	run(90)
	check("upgrades open from the campaign's Upgrades", main.flow.current != null and main.flow.current.name == "menu_upgrades")
	# the bought upgrade reaches the level: worker MoveSpeed x 1.3
	main._start_level("level0")
	var ms: float = GameData.num(main.sim.game.creeps.worker, "MoveSpeed", 0.0)
	var base: float = GameData.num(GameData.load_all().creeps.worker, "MoveSpeed", 0.0)
	check("Speed upgrade in the level (MoveSpeed %s from %s)" % [ms, base], is_equal_approx(ms, F32.mul(base, F32.r(1.3))))
	main._leave()
	run(200)
	main.flow._start_main_menu()
	run(120)
	tap(main.flow.current.menu.item_box("button_gamecenter").get_center())
	run(90)
	var sm: MenuScreen = main.flow.current
	check("best scores open from Scoreloop", sm != null and sm.labels.label_title[1] == "Best scores"
		and main.save.best_score("level0") == 1234)
	tap(sm.menu.item_box("button_mainmenu").get_center())
	run(120)
	check("Back from the best scores to the main menu", main.flow.current != null and main.flow.current.name == "menu_main")
	print("fails: %d" % fails)
	quit(1 if fails else 0)
