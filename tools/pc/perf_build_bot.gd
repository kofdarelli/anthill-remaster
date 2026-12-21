## Visualizer.build's cost while the bot plays a level (tools/pc/perf_bot.gd's player, the lists with smooth motion's
## keys as in play): per 10 s of game time the mean and the median of one update's build, and at the end the busiest
## chunk's (the highest median: a median does not move much when another program takes the processor for a moment).
##   PROBE="level1 200" Godot --headless --audio-driver Dummy --path game -s ../tools/pc/perf_build_bot.gd
## Last line: "BUILD <level> worst median <ms> at <s> s, mean <ms>".
extends "perf_bot.gd"


func _go(level_name: String, secs: int) -> void:
	main.flow._logos_end()
	for i in 5: await process_frame
	main._start_level(level_name)
	main.set_physics_process(false)
	run = main.run
	run.vis.keys_on = true
	sim = run.sim
	var chunk := 600
	var times := PackedInt64Array()
	var worst := -1.0
	var worst_at := 0
	var worst_mean := 0.0
	for i in secs * 60:
		sim.events.clear()
		_tutorial()
		if i % 60 == 30 and sim.update_count >= Simulator.HOLD_UPDATES:
			_play()
		sim.update()
		var t1 := Time.get_ticks_usec()
		run.vis.build(run.world, run.level, run.frame)
		run.frame += 1
		times.append(Time.get_ticks_usec() - t1)
		if times.size() == chunk:
			var sum := 0
			for t in times:
				sum += t
			times.sort()
			var med := times[chunk / 2] / 1000.0
			var mean := sum / 1000.0 / chunk
			print("t %4d s  build mean %.2f ms  median %.2f ms  p90 %.2f ms  creeps %d  resources %d" % [(i + 1) / 60, mean, med,
				times[chunk * 9 / 10] / 1000.0, sim.creeps.size(), sim.resources.size()])
			if med > worst:
				worst = med
				worst_at = (i + 1) / 60
				worst_mean = mean
			times = PackedInt64Array()
		if sim.won or sim.hive_destroyed_update >= 0:
			break
	print("BUILD %s worst median %.2f ms at %d s, mean %.2f ms" % [level_name, worst, worst_at, worst_mean])
	quit()
