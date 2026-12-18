## BmFont's layouts against the original's FontLayout (build/oracle/fonts.json, tools/oracle/font_probe.py):
## every entry's glyph, position and alignment offsets, and the bounds.
##   godot --headless --audio-driver Dummy --path game -s res://tests/font_check.gd
extends SceneTree


func _init() -> void:
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(root.path_join("build/oracle/fonts.json")))
	var bad := 0
	var n := 0
	for lay in d.layouts:
		var c: Dictionary = lay.case
		var f := BmFont.get_font(c.font)
		var r := Rect2(c.rect[0], c.rect[1], c.rect[2], c.rect[3])
		var ents: Array
		if String(c.get("fn", "multi")) == "multi":
			ents = f.create_multiline(c.text, r, int(c.get("align", 8)), int(c.get("line", 0)))
		else:
			ents = f.create_simple_linear(c.text, r, int(c.get("align", 8)))
		n += 1
		var ok: bool = ents.size() == lay.entries.size()
		if ok:
			for i in ents.size():
				var a: Array = lay.entries[i]
				var b: Array = ents[i]
				if int(a[0]) != int(b[0][0]) or int(a[5]) != int(b[5]):
					ok = false
				for k in range(1, 5):
					if absf(float(a[k]) - float(b[k])) > 1e-4:
						ok = false
		if not ok:
			bad += 1
			if bad <= 5:
				print("differs: ", c)
				print("  oracle ", lay.entries.slice(0, 8))
				print("  port   ", ents.slice(0, 8).map(func(e): return [e[0][0], e[1], e[2], e[3], e[4], e[5]]))
	print("%d layouts, %d differ" % [n, bad])
	quit(0)
