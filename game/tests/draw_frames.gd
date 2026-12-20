## The port's draw list for chosen frames of a replayed level, in the oracle's format (tools/oracle/draw_frames.py),
## to paint (tools/render_draws.py) and compare (tools/compare_draws.py) with the original's.
##   godot --headless --audio-driver Dummy --path game -s res://tests/draw_frames.gd -- level0 300,1500,5000,10400
##   -> build/port/draws/level0_<frame>.json
## The level runs from the recorded touches (build/oracle/<level>.play.jsonl), as replay_play.gd's touches mode does;
## the Visualizer runs every frame (its sprite clocks), only the chosen frames are written.
extends SceneTree

const ReplayPlay := preload("res://tests/replay_play.gd")


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var level_name: String = args[0] if args.size() > 0 else "level0"
	var want := {}
	for s in (args[1] if args.size() > 1 else "300,1500,5000,10400").split(","):
		want[int(s)] = true
	var last: int = want.keys().max()
	if level_name == "boot" or level_name.begins_with("boot_"):
		_boot(want, last, level_name)
		return
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	# the touches: the level's recording, or the taps an oracle run made (tools/oracle/draw_frames.py --name/--taps);
	# a name other than a level's (level11_pause) runs the level its name starts with
	var touch_file := root.path_join("build/oracle/%s.play.jsonl" % level_name)
	if not FileAccess.file_exists(touch_file):
		touch_file = root.path_join("build/oracle/%s.taps.jsonl" % level_name)
	var touches: Dictionary = ReplayPlay.read_touches(touch_file) if FileAccess.file_exists(touch_file) else {}
	# a recording made with play.py --out (level1.burn): that recording's touches, the level its name starts with;
	# ANTHILL_UPGRADES=a,b the upgrades its profile owned, ANTHILL_IMMORTAL_HIVE=1 the hive kept alive after every
	# update (tools/oracle/draw_frames.py --play REC --script NAME --heal)
	var real_level := level_name.get_slice("_", 0).get_slice(".", 0)
	var upgrades: Array = Array(OS.get_environment("ANTHILL_UPGRADES").split(",", false))
	var run := LevelRun.make(real_level, true, {}, upgrades)
	if OS.get_environment("ANTHILL_IMMORTAL_HIVE") == "1":
		run.after_update = func() -> void:
			if not run.sim.hive.is_empty():
				run.sim.hive.hp = run.sim.hive.maxhp
	var sim := run.sim
	var level := run.level
	var world := run.world
	var vis := run.vis
	var out_dir := root.path_join(_port_dir()).path_join("draws")
	DirAccess.make_dir_recursive_absolute(out_dir)
	# the creeps' animation labels, as tools/oracle/sprite_probe.py logs the original's (label changes per creep)
	DirAccess.make_dir_recursive_absolute(root.path_join(_port_dir()).path_join("sprites"))
	var anim := FileAccess.open(root.path_join(_port_dir()).path_join("sprites/%s.anim.jsonl" % level_name), FileAccess.WRITE)
	var last_label := {}
	# the level's end (the won screen's Continue faded out): the System switches to the menus (main.gd _to_map),
	# which go on with the level's shared randomizer; from the next frame the menus are drawn (GameFlow)
	var flow: GameFlow = null
	var ended := [false]
	vis.on_fade_done = func() -> void: ended[0] = true
	for i in last + 1:
		if flow != null:
			var fd := flow.step()
			if want.has(i):
				var ff := FileAccess.open(out_dir.path_join("%s_%d.json" % [level_name, i]), FileAccess.WRITE)
				ff.store_string(JSON.stringify(fd))
				ff.close()
				print("frame %d: %d ops (menus)" % [i, fd.ops.size()])
			continue
		var d := run.step(touches.get(i, []))
		if ended[0]:
			# the System switches to the menus in the frame the fade ends; they run and draw in that frame
			flow = GameFlow.new()
			flow.save.persist = false
			_boot_title(flow, root, level_name)
			flow.frame = i + vis.boot_frames
			flow.save.level_won(real_level, sim.score)  # main.gd's _to_map: the won level's score (stars, units)
			flow.return_to_map(real_level, [sim.rng.z, sim.rng.w], sim.won)
			print("frame %d: back to the menus, randomizer %d %d" % [i, sim.rng.z, sim.rng.w])
			d = flow.step()
		for c in sim.creeps:
			if not c.get("alive", true) or c.get("zombie", false):
				continue
			if last_label.get(c.id, "") != c.anim:
				last_label[c.id] = c.anim
				anim.store_line(JSON.stringify({"frame": i, "id": c.id, "def": c.type, "label": c.anim}))
		if want.has(i):
			var cam: GameCamera = world.camera
			d.camera = cam.snapshot()
			d.effects = sim.effects.map(func(e): return [e.id, e.name, e.pos.x, e.pos.y, e.group])
			d.projectiles = (sim.projectiles + sim.new_projectiles).map(func(p): return [p.id, p.pd.sprite, p.pos.x, p.pos.y, p.rot, int(p.pd.kind)])
			var f := FileAccess.open(out_dir.path_join("%s_%d.json" % [level_name, i]), FileAccess.WRITE)
			f.store_string(JSON.stringify(d))
			f.close()
			print("frame %d: %d ops" % [i, d.ops.size()])
	anim.close()
	quit(0)


## The port's output folder, relative to the project root: ANTHILL_PORT_DIR (parallel checks in worktrees), else
## build/port.
static func _port_dir() -> String:
	return OS.get_environment("ANTHILL_PORT_DIR") if OS.has_environment("ANTHILL_PORT_DIR") else "build/port"


## The boot's loading menu as the oracle run made it (its first LoadingMenu "rand" row in <level>_log.jsonl): the
## title it showed is the one the next loading menu may not show again (the window's GameFlow remembers it itself).
func _boot_title(flow: GameFlow, root: String, level_name: String) -> void:
	var path := root.path_join("build/oracle/draws/%s_log.jsonl" % level_name.get_slice("_", 0))
	for line in FileAccess.get_file_as_string(path).split("\n"):
		if line.begins_with("[\"rand\"") and line.contains("LoadingMenu"):
			var r: Array = JSON.parse_string(line)
			flow.rng.set_state(int(r[3]), int(r[4]))
			flow._loading_menu(true)
			return


## Boot mode: the game from its start (GameFlow), fed the oracle's taps and randomizer states from
## build/oracle/draws/<name>_log.jsonl (tools/oracle/draw_frames.py boot [--name NAME --taps ...]); writes
## build/port/draws/<name>_<frame>.json. Name "boot": the boot's own taps (Play, map0, level0); "boot_options": the
## main menu's Options (tools/oracle/draw_frames.py boot ... --name boot_options --taps 400:button_options,...).
func _boot(want: Dictionary, last: int, name := "boot") -> void:
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var touches := {}
	var flow := GameFlow.new()
	flow.save.persist = false
	for line in FileAccess.get_file_as_string(root.path_join("build/oracle/draws/%s_log.jsonl" % name)).split("\n"):
		if line == "":
			continue
		var r: Array = JSON.parse_string(line)
		if r[0] == "tap":
			var p := [Vector2(r[3], r[4])]
			touches[int(r[1])] = [["Began", p]]
			touches[int(r[1]) + 2] = [["Ended", p]]
		elif r[0] == "rand":
			flow.rand_feed[int(r[1])] = [r[3], r[4]]
	var out_dir := root.path_join(_port_dir()).path_join("draws")
	DirAccess.make_dir_recursive_absolute(out_dir)
	for i in range(1, last + 1):
		for t in touches.get(i, []):
			flow.touch(t[0], t[1])
		var d := flow.step()
		if want.has(i):
			var f := FileAccess.open(out_dir.path_join("%s_%d.json" % [name, i]), FileAccess.WRITE)
			f.store_string(JSON.stringify(d))
			f.close()
			print("frame %d: %d ops" % [i, d.ops.size()])
	quit(0)
