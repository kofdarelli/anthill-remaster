## Records the draw lists of a bot-played level (tools/pc/perf_bot.gd's player), to prove a change of the drawing code
## leaves them byte for byte as they were: one line per update with the SHA-256 of var_to_bytes(Visualizer.build's
## list), and the whole list (var_to_str) at the chosen updates.
##   PROBE="level1 200" KEYS=1 OUT=<file> AT="3600 7200" Godot --headless --audio-driver Dummy --path game -s ../tools/pc/draw_record.gd
## KEYS: Visualizer.keys_on (smooth motion's keys and camera, 1 as in play; 0 as the checks). Compare two OUT files
## with cmp/diff (tools/perf_busy_build.sh --same does it for main and the working tree).
extends "perf_bot.gd"


func _go(level_name: String, secs: int) -> void:
	main.flow._logos_end()
	for i in 5: await process_frame
	main._start_level(level_name)
	main.set_physics_process(false)
	run = main.run
	run.vis.keys_on = OS.get_environment("KEYS") != "0"
	# the toolbar's clock counts from the game's start: the frames the flow passed before the level depend on the
	# machine's speed (loading), so the records take the oracle's 316 and two runs compare frame for frame
	run.vis.boot_frames = 316
	sim = run.sim
	var at := {}
	for s in OS.get_environment("AT").split(" ", false):
		at[int(s)] = true
	var f := FileAccess.open(OS.get_environment("OUT"), FileAccess.WRITE)
	for i in secs * 60:
		sim.events.clear()
		_tutorial()
		if i % 60 == 30 and sim.update_count >= Simulator.HOLD_UPDATES:
			_play()
		sim.update()
		var out: Dictionary = run.vis.build(run.world, run.level, run.frame)
		run.frame += 1
		var h := HashingContext.new()
		h.start(HashingContext.HASH_SHA256)
		h.update(var_to_bytes(out))
		f.store_line("%d %s %d" % [i, h.finish().hex_encode(), (out.ops as Array).size()])
		if at.has(i):
			f.store_line(var_to_str(out))
		if sim.won or sim.hive_destroyed_update >= 0:
			f.store_line("ended %d won %s" % [i, sim.won])
			break
	f.close()
	quit()
