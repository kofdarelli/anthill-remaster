## "boot": the game from its start (GameFlow) with the oracle's taps and randomizer states (Play, map 0, level 0;
## build/oracle/draws/boot_log.jsonl, as tests/draw_frames.gd's boot mode), up to the level's start (frame 650).
##
## The port's sound calls for a replayed level, against the original's (build/oracle/sounds/<level>.jsonl, recorded by
## tools/audio/oracle_sounds.py from the same touches):
##   godot --headless --audio-driver Dummy --path game -s res://tests/sounds.gd -- level0 [frames]
## The level runs from its recorded touches (build/oracle/<level>.play.jsonl) as tests/draw_frames.gd runs it; nothing
## is played (Sound plays nothing under -s), the calls are logged. Per cue: the original's count, the port's, and how
## many of the port's fall within 2 frames of one of the original's. Writes build/port/sounds/<level>.jsonl.
## The last line: "SOUND MATCH" when every cue's counts are equal and every call is within 2 frames, else the
## cues that differ.
extends SceneTree

const ReplayPlay := preload("res://tests/replay_play.gd")
const NEAR := 2


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var level_name: String = args[0] if args.size() > 0 else "level0"
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var oracle := _read_oracle(root.path_join("build/oracle/sounds/%s.jsonl" % level_name))
	# boot: up to the level's start (650); the oracle's boot log goes on to the level's World (StopMusic at 658)
	var frames: int = int(args[1]) if args.size() > 1 else (651 if level_name == "boot" else int(oracle.last) + 1)
	var tf := root.path_join("build/oracle/%s.play.jsonl" % level_name)
	var touches: Dictionary = ReplayPlay.read_touches(tf) if FileAccess.file_exists(tf) else {}  # level 11: no input
	Sound.record = true
	Sound.calls = []
	if level_name == "boot":
		_boot(root, frames)
	else:
		var run := LevelRun.make(level_name)
		# after the won screen's Continue has faded out, the System switches to the menus (main.gd _to_map, as
		# tests/draw_frames.gd runs it): the loading menu over the menu world, then the upgrades or campaign menu
		var flow: GameFlow = null
		var ended := [false]
		run.vis.on_fade_done = func() -> void: ended[0] = true
		for i in frames:
			Sound.frame = i
			if flow != null:
				flow.step()
				continue
			run.step(touches.get(i, []))
			if ended[0]:
				flow = GameFlow.new()
				flow.save.persist = false
				flow.frame = i
				Sound.frame = i
				flow.save.level_won(level_name, run.sim.score)
				flow.return_to_map(level_name, [run.sim.rng.z, run.sim.rng.w], run.sim.won)
				flow.step()
	var port := {}
	DirAccess.make_dir_recursive_absolute(root.path_join("build/port/sounds"))
	var f := FileAccess.open(root.path_join("build/port/sounds/%s.jsonl" % level_name), FileAccess.WRITE)
	for c in Sound.calls:
		f.store_line(JSON.stringify({"f": c[0], "call": c[1], "name": c[2]}))
		var key: String = c[2] if c[1] == "cue" else c[1] + " " + c[2]
		if not port.has(key):
			port[key] = []
		port[key].append(int(c[0]))
	f.close()
	var bad: Array = []
	var keys: Array = oracle.calls.keys()
	for k in port:
		if not keys.has(k):
			keys.append(k)
	keys.sort()
	print("%-28s %8s %8s %8s" % ["call", "original", "port", "near"])
	for k in keys:
		var a: Array = (oracle.calls.get(k, []) as Array).filter(func(x: int) -> bool: return x < frames)
		var b: Array = port.get(k, [])
		var near := 0
		for x in b:
			for y in a:
				if absi(x - y) <= NEAR:
					near += 1
					break
		print("%-28s %8d %8d %8d" % [k, a.size(), b.size(), near])
		if a.size() != b.size() or near != b.size():
			bad.append(k)
	print("SOUND MATCH" if bad.is_empty() else "SOUND DIFFERS: " + ", ".join(bad))
	quit(0)


## The original's calls before `frames`: cue name -> frames; music calls as "music <file>", "stop_music ".
func _read_oracle(path: String) -> Dictionary:
	var calls := {}
	var last := 0
	for line in FileAccess.get_file_as_string(path).split("\n"):
		if line == "":
			continue
		var r: Dictionary = JSON.parse_string(line)
		var fr := int(r.f)
		var key := ""
		match String(r.call):
			"cue":
				key = r.cue
			"load_music":
				key = "music " + String(r.file)
			"stop_music":
				if fr < 0:
					# the World's constructor, before the level's first frame (the oracle's level start logs it twice:
					# the harness's World and the level's; one World is made here)
					if calls.has("stop_music ") and 0 in calls["stop_music "]:
						continue
					fr = 0
				key = "stop_music "
			_:
				continue
		last = maxi(last, fr)
		if not calls.has(key):
			calls[key] = []
		calls[key].append(fr)
	return {"calls": calls, "last": last}


## The boot's menus, fed the oracle's taps (down at the tap's frame, up two frames later) and randomizer states.
func _boot(root: String, frames: int) -> void:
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
	for i in range(1, frames):
		for t in touches.get(i, []):
			flow.touch(t[0], t[1])
		Sound.frame = i
		flow.step()
