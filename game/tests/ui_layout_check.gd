## Compares the button hit areas built from Sprites/ingame.bin (UiLayout) with the oracle's export data/ui.json
## (if it exists) and prints the largest difference per area.
##   Godot --headless --audio-driver Dummy --path game -s res://tests/ui_layout_check.gd
extends SceneTree


func _diff(a: Array, b: Array) -> float:
	if a.size() != b.size():
		return INF
	var m := 0.0
	for i in a.size():
		m = maxf(m, maxf(absf(float(a[i][0]) - float(b[i][0])), absf(float(a[i][1]) - float(b[i][1]))))
	return m


func _init() -> void:
	var t := Time.get_ticks_msec()
	var lay := UiLayout.get_layout()
	print("scene read and layout built in %d ms" % (Time.get_ticks_msec() - t))
	var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var f := FileAccess.open(root.path_join("data/ui.json"), FileAccess.READ)
	if f == null:
		print("no data/ui.json to compare with"); quit(); return
	var want: Dictionary = JSON.parse_string(f.get_as_text())
	for i in want.trail_menu.size():
		var a: Dictionary = lay.trail_menu[i]
		var b: Dictionary = want.trail_menu[i]
		print("trail menu %-8s %s offset %s/%s  points max diff %.9f" % [a.name, "ok" if a.name == b.name else "NAME " + b.name, a.offset, b.offset, _diff(a.points, b.points)])
	print("delete button points max diff %.9f" % _diff(lay.delete_button.points, want.delete_button.points))
	for k in want.items:
		print("item %-15s max diff %.9f" % [k, _diff(lay.items.get(k, []), want.items[k])])
	print("label area ", lay.get("label_area"))
	quit()
