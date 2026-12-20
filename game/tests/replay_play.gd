## Replay a played level (tools/oracle/play.py) in the port and write one row per frame, to compare with the
## oracle's own replay of the same recording (tools/oracle/replay_play.py, build/oracle/<level>.replay.jsonl).
##
##   Godot --headless --audio-driver Dummy --path game -s res://tests/replay_play.gd -- level0 [frames] [commands]
##
## Input comes in one of two layers:
##   commands  the simulator-level calls the oracle made on each frame (trail built from these points, ant
##             bought, tutorial step entered), read from the oracle's replay log. This checks the simulation
##             alone: trails, ants, fights, deaths, score.
##   touches   the recorded touches, through the port's input layer (InputHandler, camera, trail drawing,
##             trail menu, toolbar, tutorial buttons), as the original gets them; no commands are fed.
## Writes ../build/port/<level>.play.jsonl: rows {"f", "rng", "creeps", "other", "res", "score", "tut", "ev"},
## row f being the state after the update that follows frame f (the oracle log's convention).
extends SceneTree


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var level_name: String = args[0] if args.size() > 0 else "level0"
	var frames: int = int(args[1]) if args.size() > 1 else 100000
	var mode: String = args[2] if args.size() > 2 else "commands"
	# the recording's name when it is not the level's own (play.py --out NAME): build/oracle/NAME.play.jsonl,
	# written to build/port/NAME.play.jsonl
	var rec_name: String = args[3] if args.size() > 3 else level_name
	var immortal := OS.get_environment("ANTHILL_IMMORTAL_HIVE") == "1"
	# ANTHILL_HIVE_FLOOR=N: the hive's hit points raised to N after every frame when lower (scripts/gameplay.py)
	var floor_hp := F32.r(float(OS.get_environment("ANTHILL_HIVE_FLOOR"))) if OS.get_environment("ANTHILL_HIVE_FLOOR") != "" else 0.0
	var game := GameData.load_all()
	# ANTHILL_UPGRADES=a,b: the upgrades the recording's profile owned (e.g. scripts/level1_burn.py: bomber_upgrade2)
	if OS.get_environment("ANTHILL_UPGRADES") != "":
		Upgrades.apply(game, Array(OS.get_environment("ANTHILL_UPGRADES").split(",")))
	var level := LevelData.load_level(level_name, game)
	if level == null:
		quit(2)
		return
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var feed := _read_commands(root.path_join("build/oracle/%s.replay.jsonl" % rec_name), mode)
	if mode != "touches" or OS.get_environment("ANTHILL_PAST_REPLAY") != "1":
		frames = mini(frames, int(feed.get("frames", frames)))  # (ANTHILL_PAST_REPLAY=1: touches beyond the replay log)
	var touches := read_touches(root.path_join("build/oracle/%s.play.jsonl" % rec_name)) if mode == "touches" else {}
	var rng := Randomizer.new()
	var rs: Dictionary = level.geo.rand_level_ctor
	rng.set_state(int(rs.z), int(rs.w))
	var sim := Simulator.new(level, rng)
	sim.load_level()
	var world := GameWorld.new(sim)
	if mode == "touches":
		sim.make_interfaces = true
		world.enable_ui()
	sim.update()  # the load-frame update; play.py's frame 0 is the state after it
	# ANTHILL_PORT_DIR (relative to the project root): write elsewhere than build/port (parallel checks in worktrees)
	var out_dir := root.path_join(OS.get_environment("ANTHILL_PORT_DIR") if OS.has_environment("ANTHILL_PORT_DIR") else "build/port")
	DirAccess.make_dir_recursive_absolute(out_dir)
	var f := FileAccess.open(out_dir.path_join(rec_name + ".play.jsonl"), FileAccess.WRITE)
	# widescreen (ANTHILL_WIDE=1, window ANTHILL_WIDE_WINDOW, default 2560x1080): each recorded touch goes where a
	# player of the wide window puts the finger (Wide.touch_to_window: a pinned button where it is drawn) and back
	# through the window's own mapping (Wide.to_screen, Wide.remap_touch); it must come back the same point
	var wide_vp := Vector2.ZERO
	var wide_state := {}
	var wide_diff := 0
	var wide_outside := 0
	if Wide.on and mode == "touches":
		var ws := OS.get_environment("ANTHILL_WIDE_WINDOW").split("x")
		wide_vp = Wide.logical_size(Vector2(float(ws[0]), float(ws[1])) if ws.size() == 2 else Vector2(2560, 1080))
		print("widescreen round trip: viewport %s, margin %s" % [wide_vp, Wide.margin(wide_vp)])
	for i in frames:
		for t in touches.get(i, []):
			if wide_vp != Vector2.ZERO and not _on_screen(t[1]):
				wide_outside += 1  # the recording's script touched outside the phone's screen: no finger can
				world.touch(t[0], t[1])  # (it may be under a pinned HUD item in the wide window)
				continue
			if wide_vp != Vector2.ZERO:
				var win := Wide.touch_to_window(t[0], t[1], world, wide_vp, wide_state)
				var back := Wide.window_touch(t[0], win, world, false, wide_vp)
				var same: bool = back.size() == t[1].size()
				for k in back.size():
					same = same and back[k] == t[1][k]
				if not same:
					wide_diff += 1
					print("widescreen: frame %d %s %s came back as %s (%.9f, %.9f)" % [i, t[0], t[1], back, back[0].x - t[1][0].x, back[0].y - t[1][0].y])
				world.touch(t[0], back)
				continue
			world.touch(t[0], t[1])
		sim.events.clear()
		if mode == "touches":
			world.input()
		for c in feed.get(i, []):
			sim.command(c)
		sim.update()
		if immortal and not sim.hive.is_empty():
			sim.hive.hp = sim.hive.maxhp  # tools/oracle/scripts/immortal_hive.py does the same after every frame
		if floor_hp > 0.0 and not sim.hive.is_empty() and sim.hive.hp < floor_hp:
			sim.hive.hp = floor_hp
		world.input_handler.post_update(Simulator.DT)  # System::Update's fixed frame time
		var row := sim.snapshot(i)
		row.erase("frame")
		row.erase("t")
		row.f = i
		row.ev = sim.events.duplicate()
		row.merge(sim.tutorial.snapshot(), true)
		row.cam = world.camera.snapshot()
		# the hive's hit points and the larvae's food per second (scripts/gameplay.py records the same)
		row.hive_hp = [sim.hive.hp, sim.hive.maxhp] if not sim.hive.is_empty() else null
		row.food_per_second = [sim.food_per_second, sim.food_generators]
		f.store_line(JSON.stringify(row))
	f.close()
	if wide_vp != Vector2.ZERO:
		print("widescreen round trip: %d touches differ (%d outside the original screen fed as they are)" % [wide_diff, wide_outside])
	print("replay_play %s (%s): %d frames, %d creeps made, %d random draws" % [level_name, mode, frames, sim.next_id, rng.draws])
	quit(0)


## The oracle's simulator-level calls, by frame: {frame: [command, ...], "frames": n}. A command is the event
## array as the oracle logged it (["ConstructTrail", kind, hive id, points], ["TryBuyAnt", kind], ...), plus
## the tutorial's inputs from the player: ["next"] for a tap released on the message's next button, and
## ["input", signal] for the signals the input layer sends (scrolled, zoomed, trail_menu_shown, ...).
func _read_commands(path: String, mode: String) -> Dictionary:
	var out := {}
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		push_error("no oracle replay log at " + path)
		return out
	var n := 0
	const WORLD_SIGNALS := ["scrolled", "zoomed"]  # made by GameWorld in touches mode
	const INPUT_SIGNALS := ["scrolled", "zoomed", "trail_menu_shown", "trail_menu_done"]
	const TAKE := ["ConstructTrail", "TryBuyAnt", "CancelCreepTrail", "CancelBuildTrail", "SelectTrail", "ClearSelectedTrail"]
	const FEED_IN_TOUCHES := false  # true: still feed the commands not made by the ported drawing layer
	const DRAWN := ["CancelBuildTrail", "SelectTrail", "ClearSelectedTrail", "trail_menu_shown"]  # made by the port in touches mode
	while not fa.eof_reached():
		var line := fa.get_line()
		if line.is_empty():
			continue
		var r: Dictionary = JSON.parse_string(line)
		var fr := int(r.f)
		var cmds: Array = []
		var ids := 0
		var prev := ""
		for e in r.ev:
			if e[0] == "Entity" and int(e[1]) == 4:
				ids += 1  # an Interface (trail menu button, selection marker): only its id matters here
			elif e[0] == "ClearSelectedTrail" and prev == "Signal" and cmds.size() > 0 and cmds[-1][0] == "CancelCreepTrail":
				pass  # CancelCreepTrail's own ClearSelectedTrail
			elif e[0] == "ClearSelectedTrail" and prev == "SelectTrail":
				pass  # SelectTrail's own ClearSelectedTrail
			elif e[0] == "CancelBuildTrail" and prev == "StartTrail":
				pass  # StartTrail's own cancel; the port's PostUpdate does that part
			elif mode == "touches" and String(e[0]) in DRAWN:
				pass
			elif e[0] == "ConstructTrail" and mode == "touches":
				cmds.append(["ConstructTrail", e[1], e[2], null])  # the port's own build trail's points
			elif e[0] == "ConstructTrail":
				# the trail's spline goes through the build trail's spline points, which end on the trail's target
				# (snapped to a resource by the drawing input); the oracle dumps them with the new CreepTrail
				var pts: Array = e[3]
				for d in r.ev:
					if d[0] == "TrailDump":
						pts = d[2]["input"]
				cmds.append(["ConstructTrail", e[1], e[2], pts])
			elif e[0] in TAKE:
				cmds.append(e)
			elif e[0] == "Signal" and String(e[1]) in INPUT_SIGNALS and not (mode == "touches" and (String(e[1]) in WORLD_SIGNALS or String(e[1]) in DRAWN)):
				cmds.append(["input", e[1]])
			elif e[0] == "touch" and e[1] == "Ended" and e[2].size() == 1 and Vector2(e[2][0][0], e[2][0][1]).distance_to(Vector2(473, 52)) < 1.0:
				cmds.append(["next"])
			prev = String(e[0])
		if ids > 0 and mode != "touches":
			cmds.append(["ids", ids])
		if mode == "touches" and not FEED_IN_TOUCHES:
			cmds.clear()  # the port's own input layer makes all of it
		if not cmds.is_empty():
			out[fr] = cmds
		n = fr + 1
	out["frames"] = n
	return out


## The recorded touches (tools/oracle/play.py), by frame: {frame: [[kind, [Vector2, ...]], ...]}, applied before
## that frame's update as the oracle's replay does.
static func read_touches(path: String) -> Dictionary:
	var out := {}
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		push_error("no recording at " + path)
		return out
	while not fa.eof_reached():
		var line := fa.get_line()
		if line.is_empty():
			continue
		var r: Dictionary = JSON.parse_string(line)
		if not r.has("touch"):
			continue
		var pts: Array = []
		for p in r.points:
			pts.append(Vector2(F32.r(p[0]), F32.r(p[1])))
		var fr := int(r.frame)
		if not out.has(fr):
			out[fr] = []
		out[fr].append([String(r.touch), pts])
	return out


static func _on_screen(pts: Array) -> bool:
	for p in pts:
		if p.x < 0.0 or p.y < 0.0 or p.x > 480.0 or p.y > 320.0:
			return false
	return true
