extends SceneTree
## Where the update time goes: the game's own update split into its parts, headless is enough. env PROBE="LEVEL UPDATES"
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
	_run.call_deferred(a[0], int(a[1]))
func _run(level: String, n: int) -> void:
	main.flow._logos_end()
	for i in 5: await process_frame
	main._start_level(level)
	main.set_physics_process(false)
	var t := {"pre_step": 0, "world.input+sim": 0, "vis.build": 0, "whole _physics_process": 0}
	var run = main.run
	for i in n:
		var t0 := Time.get_ticks_usec()
		main._physics_process(0.0)
		t["whole _physics_process"] += Time.get_ticks_usec() - t0
	# the parts, on fresh updates
	for i in n:
		var t0 := Time.get_ticks_usec()
		if main.pcg != null: main.pcg.pre_step()
		var t1 := Time.get_ticks_usec()
		run.sim.update()
		var t2 := Time.get_ticks_usec()
		run.vis.build(run.world, run.level, run.frame)
		var t3 := Time.get_ticks_usec()
		t["pre_step"] += t1 - t0
		t["world.input+sim"] += t2 - t1
		t["vis.build"] += t3 - t2
	for k in t:
		print("%-24s %.2f ms per update" % [k, t[k] / 1000.0 / n])
	quit()
