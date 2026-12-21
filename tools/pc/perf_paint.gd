## perf_bot's play with the window's painting timed: every update's list goes to the game's Painter (smooth motion on,
## as in play), Smoother.push is timed, and after each update a frame is drawn (Painter.draw_us: one paint). Prints per
## 10 s of game time the update's list size, the push and the paint in ms.
##   PROBE="level1 200" Godot --audio-driver Dummy --path game -s ../tools/pc/perf_paint.gd   (a window: --headless
##   does not draw)
extends "perf_bot.gd"


func _go(level_name: String, secs: int) -> void:
	main.flow._logos_end()
	for i in 5: await process_frame
	main._start_level(level_name)
	main.set_physics_process(false)
	main.smooth_mode = 1
	run = main.run
	run.vis.keys_on = true
	sim = run.sim
	var painter: Painter = main.painter
	painter.smooth = true
	main.set_process(false)
	var b := 0
	var pu := 0
	var pa := 0
	var np := 0
	var nops := 0
	var chunk := 600
	for i in secs * 60:
		sim.events.clear()
		_tutorial()
		if i % 60 == 30 and sim.update_count >= Simulator.HOLD_UPDATES:
			_play()
		sim.update()
		var t1 := Time.get_ticks_usec()
		var l: Dictionary = run.vis.build(run.world, run.level, run.frame)
		run.frame += 1
		var t2 := Time.get_ticks_usec()
		painter.push(l)
		if i == 0:
			print("statics: ground %d parallax %d" % [l.statics.ground.size(), l.statics.parallax.size()])
		var t3 := Time.get_ticks_usec()
		b += t2 - t1
		pu += t3 - t2
		nops += (l.ops as Array).size()
		if i % 6 == 0:
			painter.frac = 0.5
			var before := painter.paints
			await process_frame
			if painter.paints > before:
				pa += painter.draw_us
				np += 1
		if OS.get_environment("CULLCHECK") == "1" and i % 300 == 150:
			# the same list painted with and without leaving out the static pieces off screen: the same pixels
			var imgs := []
			painter.set_process(false)
			for c in [false, true]:
				Painter.cull = c
				painter.frac = 0.5
				painter.queue_redraw()
				await process_frame
				await process_frame
				imgs.append(root.get_texture().get_image())
			painter.set_process(true)
			print("cull check %d: %s" % [i, "SAME" if imgs[0].get_data() == imgs[1].get_data() else "DIFF"])
		if (i + 1) % chunk == 0:
			print("t %4d s  build %.2f ms  push %.2f ms  paint %.2f ms (%d)  ops %d  creeps %d" % [(i + 1) / 60, b / 1000.0 / chunk,
				pu / 1000.0 / chunk, pa / 1000.0 / maxi(np, 1), np, nops / chunk, sim.creeps.size()])
			b = 0
			pu = 0
			pa = 0
			np = 0
			nops = 0
		if sim.won or sim.hive_destroyed_update >= 0:
			break
	quit()
