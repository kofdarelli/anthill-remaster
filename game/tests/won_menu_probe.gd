## The won screen alone (no level): steps GameWonMenu as World::Update does from its creation and prints, per frame,
## the menu's switch frame, label_black's alpha, the shown score and the star's place, for quick checks against the
## oracle's dumps (frame 0 here = level 0's frame 10477).
##   godot --headless --audio-driver Dummy --path game -s res://tests/won_menu_probe.gd -- [frames]
extends SceneTree


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var n := int(args[0]) if args.size() > 0 else 10
	var text := Simulator.load_text("en")
	var s := SceneFile.open("Sprites/ingame.bin")
	var w := WonMenu.make(s, text, {"title": "Warmup", "parts": [170, 76, 0, 0], "tiers": [[0, false]]})
	w.start_animation()
	for f in n:
		if f > 0:
			w.update(0.01666666753590107)
		var st = w.menu.item_state("label_black")
		var c: Color = w.menu.item_color("label_black")
		print("%d switch %s frame %d black a %.4f (%d) score %d star %s %s" % [10477 + f, w.menu.switch.def_name,
			w.menu.switch.last_child_at_frame().frame if w.menu.switch.last_child_at_frame() else -1, c.a,
			int(c.a * 255 + 0.0001), w.shown, w.stars[0].pos, w.stars[0].color])
	quit(0)
