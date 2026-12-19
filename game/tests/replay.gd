## Replay a level with no player input and write a recording in tools/oracle/record.py's format.
##
##   Godot --headless --audio-driver Dummy --path game -s res://tests/replay.gd -- level11 [seconds] [every]
##
## Writes ../build/port/<level>.jsonl. The randomizer starts from the state the original had when it began
## constructing imf::Level (data/levels/<level>.json "rand_level_ctor"; the menus and the loading screen
## draw from it before that).
## Then checks the spawn schedule against the original's own queue and prints a summary line.
extends SceneTree


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var level_name: String = args[0] if args.size() > 0 else "level11"
	var seconds: float = float(args[1]) if args.size() > 1 else 180.0
	var every: int = int(args[2]) if args.size() > 2 else 6
	var game := GameData.load_all()
	var level := LevelData.load_level(level_name, game)
	if level == null:
		quit(2)
		return
	var rng := Randomizer.new()
	var rs: Dictionary = level.geo.rand_level_ctor
	rng.set_state(int(rs.z), int(rs.w))
	var sim := Simulator.new(level, rng)
	sim.load_level()
	var ok := _check_queue(sim, level)
	sim.update()  # the update on the loading frame, before the recording starts
	var out_dir := ProjectSettings.globalize_path("res://").path_join("../build/port").simplify_path()
	DirAccess.make_dir_recursive_absolute(out_dir)
	var f := FileAccess.open(out_dir.path_join(level_name + ".jsonl"), FileAccess.WRITE)
	var frames := int(seconds * 60)
	# ANTHILL_TRACE=from:to also writes ../build/port/<level>.trace.jsonl: per frame label, the machine inputs, the
	# instructions run and the random draws (tools/oracle/trace_events.py's format, labels as the recording's rows)
	var tr := OS.get_environment("ANTHILL_TRACE").split(":")
	var tf: FileAccess = null
	if tr.size() == 2:
		tf = FileAccess.open(out_dir.path_join(level_name + ".trace.jsonl"), FileAccess.WRITE)
	for i in frames:
		if tf != null and i >= int(tr[0]) and i <= int(tr[1]):
			rng.trace = []
		sim.update()
		if rng.trace != null:
			tf.store_line(JSON.stringify({"f": i, "ev": rng.trace, "rng": [rng.z, rng.w]}))
			rng.trace = null
		if i % every == 0:
			f.store_line(JSON.stringify(sim.snapshot(i)))
	f.close()
	if tf != null:
		tf.close()
	print("replay %s: %d frames, %d creeps made, %d random draws, spawn queue %s" % [
		level_name, frames, sim.next_id, rng.draws, "matches the original" if ok else "DIFFERS"])
	quit(0 if ok else 1)


## The original's queue after its first update (prespawns already taken out) against ours.
func _check_queue(sim: Simulator, level: LevelData) -> bool:
	var want: Array = level.geo.get("spawn_queue_heap", [])
	if want.is_empty():
		print("no spawn_queue_heap in data/levels; schedule not checked")
		return true
	var mine: Array = sim.spawns.queue.duplicate()
	var pre: Array = []
	for e in mine:
		if e.time <= 0.0:
			pre.append(e)
	var heap: Array = mine.duplicate()
	while not heap.is_empty() and heap[0].time <= 0.0:
		SpawnSystem.heap_pop(heap)
	var bad := 0
	if OS.get_environment("ANTHILL_DUMP_QUEUE") != "":
		var qf := FileAccess.open("res://../build/port/%s.queue.json" % level.name, FileAccess.WRITE)
		qf.store_string(JSON.stringify(heap.map(func(e): return [e.type, e.x, e.y, e.time])))
		qf.close()
	if heap.size() != want.size():
		print("queue size: original %d port %d" % [want.size(), heap.size()])
		bad += 1
	for i in mini(heap.size(), want.size()):
		var a: Array = want[i]
		var b: Dictionary = heap[i]
		if a[1] != b.type or not is_equal_approx(a[3], b.x) or not is_equal_approx(a[4], b.y) or not is_equal_approx(a[5], b.time):
			if bad < 5:
				print("queue[%d]: original %s port %s" % [i, str(a), str(b)])
			bad += 1
	if sim.level.geo.has("spawn_queue_heap") and bad == 0:
		print("spawn queue: %d entries identical to the original's (order, type, x, y, time)" % heap.size())
	if not sim.spawns.errors.is_empty():
		print("spawn errors: ", sim.spawns.errors)
	return bad == 0
