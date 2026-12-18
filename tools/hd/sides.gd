extends SceneTree
## Side-by-side pictures of the same draw list painted with the original art (left) and the HD art (right), at SCALE
## times the 960 x 640 window (3 = 2880 x 1920 each side, about a 4K screen's height). The draw lists are the port's
## own (build/port/draws/*.json, written by game/tests/draw_frames.gd); only the pictures sampled differ.
##   godot --audio-driver Dummy --screen 1 --path game -s ../tools/hd/sides.gd -- OUT_DIR SCALE name=list.json ...
## Needs a window (rendering), so not --headless. Writes OUT_DIR/<name>_hd_side.png.

var out := ""
var k := 3.0
var items: Array = []
var vp: SubViewport
var painter: Painter


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	out = a[0]
	k = float(a[1])
	items = Array(a.slice(2))
	DirAccess.make_dir_recursive_absolute(out)
	vp = SubViewport.new()
	vp.size = Vector2i(roundi(960 * k), roundi(640 * k))
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var bg := ColorRect.new()
	bg.color = Color.BLACK
	bg.size = Vector2(vp.size)
	vp.add_child(bg)
	painter = Painter.new()
	painter.scale = Vector2(k, k)
	vp.add_child(painter)
	_run.call_deferred()


func _run() -> void:
	for item: String in items:
		var name := item.get_slice("=", 0)
		var list: Variant = JSON.parse_string(FileAccess.get_file_as_string(item.get_slice("=", 1)))
		if not list is Dictionary:
			print("cannot read ", item)
			continue
		var pics: Array[Image] = []
		for on in [false, true]:
			Atlas.set_hd(on)
			painter._filter()
			painter.list = list
			painter.queue_redraw()
			for i in 3:
				await RenderingServer.frame_post_draw
			pics.append(vp.get_texture().get_image())
		var w := pics[0].get_width()
		var h := pics[0].get_height()
		var side := Image.create(w * 2 + 16, h, false, Image.FORMAT_RGBA8)
		side.fill(Color(0.16, 0.16, 0.16))
		side.blit_rect(pics[0], Rect2i(0, 0, w, h), Vector2i.ZERO)
		side.blit_rect(pics[1], Rect2i(0, 0, w, h), Vector2i(w + 16, 0))
		var p := out.path_join(name + "_hd_side.png")
		side.save_png(p)
		print(p)
	quit()
