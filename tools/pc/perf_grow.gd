extends SceneTree
## How the update's parts grow as a level runs on with no input: env PROBE="LEVEL UPDATES CHUNK"
var main: Node
func _initialize() -> void:
	var a := OS.get_environment("PROBE").split(" ", false)
	Pc.on = true
	Pc.persist = false
	Pc.s = Pc.DEFAULTS.duplicate(true)
	Pc.keys = Pc.default_keys()
	Pc._loaded = true
	main = load("res://main.gd").new()
	root.add_child(main)
	if main.save == null:
		main._ready()
	main.save.persist = false
	main.save.unlocked = {a[0]: true}
	_run.call_deferred(a[0], int(a[1]), int(a[2]))
func _run(level: String, n: int, chunk: int) -> void:
	main.flow._logos_end()
	for i in 5: await process_frame
	main._start_level(level)
	main.set_physics_process(false)
	var run = main.run
	if OS.get_environment("KEYS") == "1":
		run.vis.keys_on = true
	var s := 0
	var b := 0
	for i in n:
		var t0 := Time.get_ticks_usec()
		run.sim.update()
		var t1 := Time.get_ticks_usec()
		var d: Dictionary = run.vis.build(run.world, run.level, run.frame)
		run.frame += 1
		var t2 := Time.get_ticks_usec()
		s += t1 - t0
		b += t2 - t1
		if (i + 1) % chunk == 0:
			var ops := 0
			for k in d:
				if d[k] is Array: ops += d[k].size()
			print("t %4d s  sim %.2f ms  build %.2f ms  list entries %d  objects %d" % [(i + 1) / 60, s / 1000.0 / chunk, b / 1000.0 / chunk, ops, Performance.get_monitor(Performance.OBJECT_COUNT)])
			s = 0
			b = 0
	quit()
