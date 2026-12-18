## The game's chain, headless, through main.gd as the window runs it (nothing saved to user://): the boot menus with
## the oracle's taps (build/oracle/draws/boot_log.jsonl) to level 0; in the level the pause button, the pause menu's
## Close, back on the map; then a won level 0 (sim.won set and its score given) through the won screen's Continue,
## back on the map with level 1 open and the best score kept.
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
	check("pause menu open", main.menus.pause != null)
	var close: Rect2 = main.menus.pause.menu.item_box("button_close")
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
	print("fails: %d" % fails)
	quit(1 if fails else 0)
