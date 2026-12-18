## Checks the Spline2D port against the original's trails: every CreepTrail the oracle replay dumped
## (build/oracle/<level>.replay.jsonl, "TrailDump" events) is rebuilt from its input points, and the control
## points and arc-length table must match bit for bit.
## godot --headless --audio-driver Dummy --path game -s res://tests/spline_check.gd -- level0
extends SceneTree


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var level := args[0] if args.size() > 0 else "level0"
	var path := ProjectSettings.globalize_path("res://").path_join("../build/oracle/%s.replay.jsonl" % level)
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("no oracle replay at " + path)
		quit(1)
		return
	var n := 0
	var bad := 0
	while not f.eof_reached():
		var line := f.get_line()
		if line.is_empty() or line.find("TrailDump") < 0:
			continue
		var row: Dictionary = JSON.parse_string(line)
		for ev in row["ev"]:
			if ev[0] != "TrailDump":
				continue
			n += 1
			var d: Dictionary = ev[2]
			var pts: Array = []
			for p in d["input"]:
				pts.append(Vector2(F32.r(p[0]), F32.r(p[1])))  # Godot's JSON number parse can be off by a double ulp
			var s := Spline2D.new()
			s.generate(pts)
			var msg := _compare(s, d)
			if msg != "":
				bad += 1
				print("trail %d (frame %d): %s" % [ev[1], row["f"], msg])
			else:
				var side := CreepTrailPath.side_points(s)
				msg = _cmp_list(side, d["side"], "side")
				if msg != "":
					bad += 1
					print("trail %d (frame %d): %s" % [ev[1], row["f"], msg])
	print("%d trails checked, %d differ" % [n, bad])
	quit(0 if bad == 0 else 1)


func _cmp_list(got: Array, want: Array, what: String) -> String:
	if got.size() != want.size():
		return "%s: %d entries, the original has %d" % [what, got.size(), want.size()]
	for i in got.size():
		var g = got[i]
		var w: Array = want[i]
		if g is Vector2:
			if g.x != F32.r(w[0]) or g.y != F32.r(w[1]):
				return "%s[%d]: (%.9f, %.9f), the original has %s" % [what, i, g.x, g.y, w]
		else:
			for k in w.size():
				if g[k] != F32.r(w[k]):
					return "%s[%d] field %d: %.9f, the original has %.9f" % [what, i, k, g[k], w[k]]
	return ""


func _compare(s: Spline2D, d: Dictionary) -> String:
	var m := _cmp_list(s.control, d["control"], "control")
	if m != "":
		return m
	return _cmp_list(s.table, d["table"], "table")
