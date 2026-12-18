## Prints a definition of a scene file: labels, frames, instances with their frame ranges and keys.
##   godot --headless --path game -s res://tests/scene_dump.gd -- Sprites/ingame.bin menu_popup [depth]
extends SceneTree


func _dump(s: SceneFile, name: String, depth: int, ind: String) -> void:
	var d: Dictionary = s.defs.get(name, {})
	if d.is_empty():
		return
	print("%s%s frames=%d labels=%s shapes=%s" % [ind, name, d.frames, d.labels, d.shapes.map(func(x): return x.name)])
	if depth <= 0 or SpriteDraw.is_bitmap(name):
		return
	for i in d.instances:
		var ks: Array = i.keys.map(func(k): return [k.start, k.end, snappedf(k.x, 0.01), snappedf(k.y, 0.01), snappedf(k.sx, 0.01), snappedf(k.sy, 0.01), snappedf(k.rgba[3], 0.01), k.visible])
		print("%s  - %s : %s @(%.2f, %.2f) s(%.2f,%.2f) [%d..%d] vis=%s a=%.2f keys=%s" % [ind, i.name + " d=" + str(i.depth), i.def, i.x, i.y, i.sx, i.sy, i.start, i.end, i.visible, i.rgba[3], ks if ks.size() <= 6 or OS.has_environment("ALLKEYS") else str(ks.slice(0, 6)) + "...(%d)" % ks.size()])
		_dump(s, i.def, depth - 1, ind + "    ")


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	_dump(SceneFile.open(a[0]), a[1], int(a[2]) if a.size() > 2 else 2, "")
	quit(0)
