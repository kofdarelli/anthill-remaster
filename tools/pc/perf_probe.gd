extends SceneTree
## Frame-time probe in a real window, with the game's own 60 Hz updates running as in play.
##   godot --audio-driver Dummy --screen 1 --log-file <file> --path game -s ../tools/pc/perf_probe.gd -- LEVEL SECONDS MODE VSYNC
## Arguments go in env PROBE="LEVEL SECONDS MODE VSYNC" (main.gd reads the user args itself).
## MODE: windowed | full | exclusive. VSYNC: on | off (off = uncapped, as fps_cap 0). A fifth word, SMOOTH on | off,
## sets main.smooth_mode (the smooth-motion painter; a probe run from a script is plain frames unless it says "on").
## Prints frame-time percentiles, hitches, and the worst frames with the update and draw cost around them.

var main: Node
var level := "level21"
var secs := 40.0
var mode := "exclusive"
var vsync := false
var t0 := 0
var last := 0
var frames: Array = []        # [usec since start, frame ms, process ms, physics ms, draw calls, objects]
var started := false
var smooth := -1
var ticks0 := 0
var _last_tick := 0
var _last_paint := 0
var paints_us: Array = []
var ticks_us: Array = []


func _initialize() -> void:
	var a := OS.get_environment("PROBE").split(" ", false)
	if a.size() > 0: level = a[0]
	if a.size() > 1: secs = float(a[1])
	if a.size() > 2: mode = a[2]
	if a.size() > 3: vsync = a[3] == "on"
	if a.size() > 4 and a[4] in ["on", "off"]: smooth = 1 if a[4] == "on" else 0
	Pc.on = true
	Pc.persist = false
	Pc.s = Pc.DEFAULTS.duplicate(true)
	Pc.s.hd = true
	Pc.s.wide = true
	Pc.keys = Pc.default_keys()
	Pc._loaded = true
	main = load("res://main.gd").new()
	if "smooth_mode" in main:
		main.smooth_mode = smooth
	root.add_child(main)
	if main.save == null:
		main._ready()
	main.save.persist = false
	main.save.unlocked = {level: true}
	_run.call_deferred()


func _run() -> void:
	match mode:
		"exclusive": root.mode = Window.MODE_EXCLUSIVE_FULLSCREEN
		"full": root.mode = Window.MODE_FULLSCREEN
		_: root.mode = Window.MODE_WINDOWED
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	for i in 20:
		await process_frame
	Wide.apply(root)
	main.flow._logos_end()
	for i in 10:
		await process_frame
	main._start_level(level)
	for i in 120:
		await process_frame
	print("probe: %s %s vsync %s window %s refresh %.0f Hz" % [level, mode, "on" if vsync else "off", root.size,
		DisplayServer.screen_get_refresh_rate(root.current_screen)])
	t0 = Time.get_ticks_usec()
	last = t0
	ticks0 = main._ticks
	started = true
	process_frame.connect(_frame)


func _frame() -> void:
	var now := Time.get_ticks_usec()
	frames.append([now - t0, (now - last) / 1000.0, Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
		Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		Performance.get_monitor(Performance.OBJECT_COUNT)])
	last = now
	if main.painter.paints != _last_paint:
		_last_paint = main.painter.paints
		paints_us.append(main.painter.draw_us)
	if main._ticks != _last_tick:
		_last_tick = main._ticks
		ticks_us.append(main.tick_us)
	if now - t0 >= secs * 1e6:
		process_frame.disconnect(_frame)
		_report()
		quit()


func _pct(xs: Array, p: float) -> float:
	return xs[mini(xs.size() - 1, int(p * xs.size()))]


func _report() -> void:
	var ft: Array = frames.map(func(f): return f[1])
	ft.sort()
	var n := ft.size()
	var phys: Array = frames.map(func(f): return f[3])
	phys.sort()
	var proc: Array = frames.map(func(f): return f[2])
	proc.sort()
	var over := func(ms: float) -> int: return frames.filter(func(f): return f[1] > ms).size()
	print("frames %d in %.1f s = %.0f fps" % [n, secs, n / secs])
	if not ticks_us.is_empty():
		var tu := ticks_us.duplicate()
		tu.sort()
		print("one update ms  p50 %.2f  p99 %.2f  max %.2f  (simulation, input and draw list: _physics_process)" % [tu[tu.size() / 2] / 1000.0, tu[mini(tu.size() - 1, int(tu.size() * 0.99))] / 1000.0, tu[tu.size() - 1] / 1000.0])
	if not paints_us.is_empty():
		var pu := paints_us.duplicate()
		pu.sort()
		print("one paint ms   p50 %.2f  p99 %.2f  max %.2f  (Painter._draw, %d paints)" % [pu[pu.size() / 2] / 1000.0, pu[mini(pu.size() - 1, int(pu.size() * 0.99))] / 1000.0, pu[pu.size() - 1] / 1000.0, pu.size()])
	print("game updates per second %.1f (60 = real time)" % [(main._ticks - ticks0) / secs])
	print("frame ms   p50 %.2f  p95 %.2f  p99 %.2f  max %.2f" % [_pct(ft, .5), _pct(ft, .95), _pct(ft, .99), ft[n - 1]])
	print("update ms  p50 %.2f  p99 %.2f  max %.2f   (game rules, per frame)" % [_pct(phys, .5), _pct(phys, .99), phys[n - 1]])
	print("process ms p50 %.2f  p99 %.2f  max %.2f" % [_pct(proc, .5), _pct(proc, .99), proc[n - 1]])
	print("hitches: >16.7 ms %d, >25 ms %d, >50 ms %d, >100 ms %d" % [over.call(16.7), over.call(25.0), over.call(50.0), over.call(100.0)])
	var worst := frames.duplicate()
	worst.sort_custom(func(x, y): return x[1] > y[1])
	for f in worst.slice(0, 8):
		print("  worst: at %.2f s  frame %.1f ms  update %.1f ms  process %.1f ms  draws %d  objects %d" % [f[0] / 1e6, f[1], f[3], f[2], f[4], f[5]])
