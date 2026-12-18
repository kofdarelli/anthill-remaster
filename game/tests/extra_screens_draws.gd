## The port's own screens (game/flow/extra_screens.gd) as draw lists for tools/side_by_side.py: the boot to the
## campaign menu with the oracle's taps (as tests/chain.gd), then the upgrades menu (Upgrades), the cheats (its Buy
## stars; the 20 stars switched on) and the best scores (the main menu's Scoreloop), each 90 frames after its button;
## writes build/port/draws/extra_upgrades_1.json, extra_cheats_1.json and extra_scores_1.json. Nothing is saved to user://; level0 is given a best score so the list is not empty.
##   godot --headless --audio-driver Dummy --path game -s res://tests/extra_screens_draws.gd
extends SceneTree

var main: Node


func tap(p: Vector2) -> void:
	main.pending.append(["Began", [p]])
	main._physics_process(0.0)
	main.pending.append(["Ended", [p]])


func run(n: int) -> void:
	for i in n:
		main._physics_process(0.0)


func dump(name: String) -> void:
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var f := FileAccess.open(root.path_join("build/port/draws/%s.json" % name), FileAccess.WRITE)
	f.store_string(JSON.stringify(main.painter.list))
	f.close()
	print("wrote ", name)


func _initialize() -> void:
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	main = load("res://main.gd").new()
	get_root().add_child(main)
	if main.save == null:
		main._ready()
	main.save.persist = false
	main.save.unlocked = {"level0": true, "level1": true, "level2": true, "level3": true}
	main.save.best = {"level0": 246, "level1": 1830, "level2": 1200}
	var taps := {}
	for line in FileAccess.get_file_as_string(root.path_join("build/oracle/draws/boot_log.jsonl")).split("\n"):
		if line.begins_with("[\"tap\""):
			var r: Array = JSON.parse_string(line)
			taps[int(r[1])] = Vector2(r[3], r[4])
	for fr in range(1, 600):
		if taps.has(fr):
			tap(taps[fr])
		else:
			run(1)
	run(60)
	tap(main.flow.campaign.control.menu.item_box("button_upgrades").get_center())
	run(90)
	dump("extra_upgrades_1")
	tap(main.flow.current.menu.item_box("button_buystars").get_center())
	run(90)
	tap(main.flow.current.menu.item_box("button_dontrate").get_center())  # 20 stars on, 45 stars off
	run(10)
	dump("extra_cheats_1")
	main.flow._start_main_menu()
	run(120)
	tap(main.flow.current.menu.item_box("button_gamecenter").get_center())
	run(90)
	dump("extra_scores_1")
	quit(0)
