## Smooth motion measured in a real window (not headless): a level runs at the monitor's rate while a scripted camera
## pan goes through the game's own input (PcGame.pan), and for every rendered frame the camera position the painter
## actually painted (and one creep's) and the frame time are logged.
##   ANTHILL_BENCH=level33,on,8,1 godot --audio-driver Dummy --screen 1 --path game res://tests/smooth_bench.tscn -- level33
## ANTHILL_BENCH = <level>,<on|off>,<seconds of panning>,<vsync 1|0>[,<pan units per update, default 2>]
## Settings are test settings (nothing read from or written to the player's settings file's values): borderless on the
## monitor the window opened on, HD and widescreen on, VSync and the cap as asked.
## Prints one JSON line (RESULT ...) and writes build/smooth/<level>_<mode>_v<vsync>.csv, a row per frame:
## t_us, painted camera x, y, zoom, paints so far, painted creep x, y, pan active (1 when the last 4 updates all moved
## the camera by the pan step in one direction: the frames the evenness is judged on).
extends Node

var main: Node
var level := "level0"
var mode_on := true
var pan_secs := 8.0
var vsync := true
var step := 2.0
var rows: Array = []
var _tick := 0
var _warm := 240  # updates before the pan: the loading overlay and the first spawns
var _pan_ticks := 0
var _dir := 1.0
var _last_x := 0.0
var _moves: Array = []  # the camera's x step of the last updates
var _active := false
var _probe := -1
var _cands := {}
var _shots := 0
var _done := false
var _t0 := 0


func _ready() -> void:
	var cfg := OS.get_environment("ANTHILL_BENCH").split(",")
	level = cfg[0]
	mode_on = cfg[1] == "on"
	pan_secs = float(cfg[2])
	vsync = cfg[3] == "1"
	if cfg.size() > 4:
		step = float(cfg[4])
	_pan_ticks = int(pan_secs * 60.0)
	Pc.persist = false
	Pc.s = Pc.DEFAULTS.duplicate(true)
	Pc.s.window_mode = 1
	Pc.s.vsync = vsync
	Pc.s.fps_cap = 0
	Pc.s.hd = true
	Pc.s.wide = true
	Pc.s.smooth = mode_on
	Pc.keys = Pc.default_keys()
	Pc._loaded = true
	main = load("res://main.gd").new()
	main.smooth_mode = 1 if mode_on else 0
	main.keep_keys = true
	add_child(main)
	print("screens: ", DisplayServer.get_screen_count(), " this one ", get_window().current_screen, " refresh ",
		DisplayServer.screen_get_refresh_rate(get_window().current_screen), " size ", DisplayServer.screen_get_size(get_window().current_screen),
		" window ", get_window().size, " vsync ", DisplayServer.window_get_vsync_mode(), " max_fps ", Engine.max_fps)
	RenderingServer.frame_post_draw.connect(_frame)


func _physics_process(_dt: float) -> void:
	if main.sim == null or main.world == null:
		return
	_tick += 1
	if _tick % 60 == 0:
		print("tick ", _tick, " fps ", Engine.get_frames_per_second(), " process ms ", snappedf(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, 0.01),
			" physics ms ", snappedf(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, 0.01), " ops ", main.painter.list.get("ops", []).size())
	var cam: GameCamera = main.world.camera
	var x: float = cam.m_t.x
	_moves.append(x - _last_x)
	_last_x = x
	if _moves.size() > 4:
		_moves.pop_front()
	_active = false
	if _moves.size() == 4 and _tick > _warm + 4:
		_active = true
		for m in _moves:
			if absf(m - step * _dir * -1.0) > 0.05 and absf(m - step * _dir) > 0.05:
				_active = false
		# all four moves the same sign and size
		for m in _moves:
			if absf(m - _moves[0]) > 0.05 or absf(m) < step * 0.9:
				_active = false
	if _tick > _warm and _tick <= _warm + _pan_ticks and main.pcg != null:
		# the pan goes right, then back left half way: the camera stays inside the level
		var k := _tick - _warm
		_dir = 1.0 if k < _pan_ticks / 2 else -1.0
		main.pcg.pan += Vector2(step * _dir, 0.0)
	# pick a creep to follow: the quad whose model moved most between two updates, 40 updates before the pan
	if _tick == _warm - 40 or _tick == _warm - 30:
		_candidates(_tick == _warm - 30)
	if _tick == _warm + _pan_ticks + 30 and not _done:
		_done = true
		_finish()


func _candidates(second: bool) -> void:
	var l: Dictionary = main.painter.list
	var keys: Dictionary = l.get("keys", {})
	for i in keys:
		var k := int(keys[i])
		if k < 0 or k >= (1 << 40):
			continue
		var o: Array = l.ops[i]
		if o[0] != "quad":
			continue
		var p := Vector2(o[7][12], o[7][13])
		if not second:
			_cands[k] = p
		elif _cands.has(k):
			var d := p.distance_to(_cands[k])
			if d > 3.0 and d < 40.0 and (_probe < 0 or d > p.distance_to(Vector2.ZERO) * 0.0 + _cands.get("best", 0.0)):
				_probe = k
				_cands["best"] = d
	if second:
		main.painter.probe_key = _probe
		print("probe key ", _probe)


func _frame() -> void:
	var p: Painter = main.painter
	if _t0 == 0:
		_t0 = Time.get_ticks_usec()
	rows.append([Time.get_ticks_usec(), p.painted_cam.x, p.painted_cam.y, p.painted_zoom, p.paints, p.probe_pos.x, p.probe_pos.y, 1 if _active else 0, _tick])
	if _shots < 2 and _tick > _warm + _pan_ticks + 8 and rows.size() % 20 == 0:  # after the pan: writing a picture stalls a frame
		_shots += 1
		DirAccess.make_dir_recursive_absolute(_out_dir())
		get_viewport().get_texture().get_image().save_png(_out_dir().path_join("%s_%s_frame%d.png" % [level, "on" if mode_on else "off", _shots]))


func _finish() -> void:
	var name := "%s_%s_v%d" % [level, "on" if mode_on else "off", 1 if vsync else 0]
	var dir := _out_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(dir.path_join(name + ".csv"), FileAccess.WRITE)
	for r in rows:
		f.store_line(",".join(r.map(func(v): return str(v))))
	f.close()
	var res := _stats()
	res["name"] = name
	res["screen"] = get_window().current_screen
	res["refresh"] = DisplayServer.screen_get_refresh_rate(get_window().current_screen)
	res["window"] = [get_window().size.x, get_window().size.y]
	print("RESULT ", JSON.stringify(res))
	var rf := FileAccess.open(dir.path_join(name + ".json"), FileAccess.WRITE)  # (an exported game has no console)
	rf.store_string(JSON.stringify(res))
	rf.close()
	get_tree().quit()


## build/smooth of the project (the game's folder is game/; an exported game's is the program's own folder).
func _out_dir() -> String:
	if OS.has_feature("editor"):
		return ProjectSettings.globalize_path("res://").path_join("../build/smooth")
	return OS.get_executable_path().get_base_dir().path_join("smooth")


func _stats() -> Dictionary:
	# frame times over the whole run after the warm-up, and the evenness over the frames of the steady pan
	var ft := []
	var cam_steps := []
	var probe_steps := []
	var zero_cam := 0
	var zero_probe := 0
	var n_act := 0
	for i in range(1, rows.size()):
		var a: Array = rows[i - 1]
		var b: Array = rows[i]
		if int(b[8]) < _warm - 20 or int(b[8]) > _warm + _pan_ticks + 4:
			continue  # the level's loading and the first seconds are not what is measured
		ft.append((b[0] - a[0]) / 1000.0)
		if int(a[7]) == 1 and int(b[7]) == 1:
			n_act += 1
			var d: float = absf(b[1] - a[1])
			cam_steps.append(d)
			if d < 1e-6:
				zero_cam += 1
			var e: float = Vector2(b[5], b[6]).distance_to(Vector2(a[5], a[6]))
			probe_steps.append(e)
			if e < 1e-6:
				zero_probe += 1
	ft.sort()
	var tot := 0.0
	for v in ft:
		tot += v
	var res := {
		"frames": ft.size(), "fps": snappedf(1000.0 * ft.size() / maxf(tot, 1.0), 0.1),
		"ft_mean_ms": snappedf(tot / maxf(ft.size(), 1), 0.001), "ft_p99_ms": snappedf(ft[int(ft.size() * 0.99)], 0.001) if ft.size() > 0 else 0.0,
		"ft_max_ms": snappedf(ft[ft.size() - 1], 0.001) if ft.size() > 0 else 0.0, "pan_frames": n_act,
	}
	res["cam_cv"] = snappedf(_cv(cam_steps), 0.0001)
	res["cam_zero_share"] = snappedf(float(zero_cam) / maxf(n_act, 1), 0.0001)
	res["cam_step_mean"] = snappedf(_mean(cam_steps), 0.0001)
	res["creep_cv"] = snappedf(_cv(probe_steps), 0.0001)
	res["creep_zero_share"] = snappedf(float(zero_probe) / maxf(n_act, 1), 0.0001)
	return res


func _mean(a: Array) -> float:
	var s := 0.0
	for v in a:
		s += v
	return s / maxf(a.size(), 1)


func _cv(a: Array) -> float:
	var m := _mean(a)
	if m <= 0.0:
		return 0.0
	var s := 0.0
	for v in a:
		s += (v - m) * (v - m)
	return sqrt(s / a.size()) / m
