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
	if level_name == "boot":
		_boot(want, last)
		return
	var game := GameData.load_all()
	var level := LevelData.load_level(level_name, game)
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var touches: Dictionary = ReplayPlay.read_touches(root.path_join("build/oracle/%s.play.jsonl" % level_name))
	var rng := Randomizer.new()
	var rs: Dictionary = level.geo.rand_level_ctor
	rng.set_state(int(rs.z), int(rs.w))
	var sim := Simulator.new(level, rng)
	sim.load_level()
	var world := GameWorld.new(sim)
	sim.make_interfaces = true
	world.enable_ui()
	sim.update()
	var vis := Visualizer.new()
	var out_dir := root.path_join("build/port/draws")
	DirAccess.make_dir_recursive_absolute(out_dir)
	# the creeps' animation labels, as tools/oracle/sprite_probe.py logs the original's (label changes per creep)
	DirAccess.make_dir_recursive_absolute(root.path_join("build/port/sprites"))
	var anim := FileAccess.open(root.path_join("build/port/sprites/%s.anim.jsonl" % level_name), FileAccess.WRITE)
	var last_label := {}
	for i in last + 1:
		for t in touches.get(i, []):
			world.touch(t[0], t[1])
		sim.events.clear()
		world.input()
		sim.update()
		world.input_handler.post_update(Simulator.DT)
		for c in sim.creeps:
			if not c.get("alive", true) or c.get("zombie", false):
				continue
			if last_label.get(c.id, "") != c.anim:
				last_label[c.id] = c.anim
				anim.store_line(JSON.stringify({"frame": i, "id": c.id, "def": c.type, "label": c.anim}))
		var d := vis.build(world, level, i)
		if want.has(i):
			var cam: GameCamera = world.camera
			d.camera = cam.snapshot()
			d.effects = sim.effects.map(func(e): return [e.id, e.name, e.pos.x, e.pos.y, e.group])
			var f := FileAccess.open(out_dir.path_join("%s_%d.json" % [level_name, i]), FileAccess.WRITE)
			f.store_string(JSON.stringify(d))
			f.close()
			print("frame %d: %d ops" % [i, d.ops.size()])
	anim.close()
	quit(0)


## Boot mode: the game from its start (GameFlow), fed the oracle's taps and randomizer states from
## build/oracle/draws/boot_log.jsonl (tools/oracle/draw_frames.py boot); writes build/port/draws/boot_<frame>.json.
func _boot(want: Dictionary, last: int) -> void:
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var touches := {}
	var flow := GameFlow.new()
	flow.save.persist = false
	for line in FileAccess.get_file_as_string(root.path_join("build/oracle/draws/boot_log.jsonl")).split("\n"):
		if line == "":
			continue
		var r: Array = JSON.parse_string(line)
		if r[0] == "tap":
			var p := [Vector2(r[3], r[4])]
			touches[int(r[1])] = [["Began", p]]
			touches[int(r[1]) + 2] = [["Ended", p]]
		elif r[0] == "rand":
			flow.rand_feed[int(r[1])] = [r[3], r[4]]
	var out_dir := root.path_join("build/port/draws")
	DirAccess.make_dir_recursive_absolute(out_dir)
	for i in range(1, last + 1):
		for t in touches.get(i, []):
			flow.touch(t[0], t[1])
		var d := flow.step()
		if want.has(i):
			var f := FileAccess.open(out_dir.path_join("boot_%d.json" % i), FileAccess.WRITE)
			f.store_string(JSON.stringify(d))
			f.close()
			print("frame %d: %d ops" % [i, d.ops.size()])
	quit(0)
