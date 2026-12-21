## The original pictures: sprite sheets with their frame lists (<sheet>.txt: `<prefix>_$sym_N[4444] = x y w h`
## in sheet pixels) and loose textures, loaded from assets_original/apk/assets (the empty .png names stand for the
## .webp beside them, as the original's path remap does). Rects handed out are in content units (sheet pixels / 2),
## the unit of the original's batch entries.
class_name Atlas
extends RefCounted

const SHEETS := ["Sprites/ingame_0[4444].png", "Sprites/ingame_0[8888].png", "Levels/levels_0[4444].png"]

static var _frames := {}  # "$sym_N[4444]" -> [sheet path, Rect2 content units]
static var _tex := {}

## HD art (Stage 2, tools/hd/upscale.py): each picture is swapped at load for its HD version in assets_hd/ (same
## layout, N times the size). The HD texture reports the original's size (ImageTexture.set_size_override), so every
## source rect, tile size and picture size stays in the original's units: what is drawn, where and in which order
## does not change, only the pixels sampled are finer. A picture without an HD version stays the original.
## On for play; off under `-s` scripts (the draw-list and chain tests), and ANTHILL_HD=0 / 1 decides over both.
static var hd := _hd_default()


static func _hd_default() -> bool:
	var e := OS.get_environment("ANTHILL_HD")
	if e != "":
		return e != "0"
	var a := OS.get_cmdline_args()
	return not (a.has("-s") or a.has("--script"))


## Switches HD art on or off; textures are loaded again on their next use.
static func set_hd(on: bool) -> void:
	if on != hd:
		hd = on
		_tex.clear()
		_gen += 1
		_mutex.lock()
		_warm.clear()
		_mutex.unlock()
		if _thread != null:
			warm()


static func hd_dir() -> String:
	return GameRoot.path().path_join("assets_hd")


static func assets_dir() -> String:
	return GameRoot.path().path_join("assets_original/apk/assets")


static func _load_frames() -> void:
	# "ingame_0_$sym_942[4444] = x y w h"; the [8888] sheet's names have no suffix ("ingame_$sym_1292"), as the
	# scene's bitmap definitions of it ("$sym_1292")
	var re := RegEx.create_from_string("^\\S+?_(\\$sym_\\d+(\\[\\d+\\])?)\\s*=\\s*(\\d+) (\\d+) (\\d+) (\\d+)")
	for sheet in SHEETS:
		var f := FileAccess.open(assets_dir().path_join(sheet.get_basename() + ".txt"), FileAccess.READ)
		if f == null:
			continue
		while not f.eof_reached():
			var m := re.search(f.get_line())
			if m:
				_frames[m.get_string(1)] = [sheet, Rect2(float(m.get_string(3)) / 2, float(m.get_string(4)) / 2,
					float(m.get_string(5)) / 2, float(m.get_string(6)) / 2)]


## [sheet path, Rect2] of a bitmap symbol ("$sym_942[4444]"), or [] if no sheet lists it.
static func frame(sym: String) -> Array:
	if _frames.is_empty():
		_load_frames()
	return _frames.get(sym, [])


## The texture of a picture path as the original names it (e.g. "Textures/path_dot_worker[4444].png").
static func texture(path: String) -> Texture2D:
	if _tex.has(path):
		return _tex[path]
	_mutex.lock()
	var w: Variant = _warm.get(path, false)
	_warm.erase(path)
	_mutex.unlock()
	if not (w is bool):
		_tex[path] = w
		return w
	var t := _make(path)
	_tex[path] = t
	return t


## Loads every picture on a background thread from the start, so a picture's first appearance in play never waits
## for its file, its decoding and its HD mipmaps (80-600 ms freezes on the phone before). texture() takes what is
## ready and makes the rest itself as before; the pictures and what is drawn are the same.
static var _warm := {}  # picture path -> Texture2D, made on the thread, taken by texture()
static var _mutex := Mutex.new()
static var _thread: Thread = null
static var _gen := 0


static func warm() -> void:
	var paths: Array[String] = []
	for d in ["Menus", "Backdrops", "Sprites", "Levels", "Textures"]:  # what the player sees first, first
		_list_png(assets_dir().path_join(d), d, paths)
	if _thread != null and _thread.is_started():
		_thread.wait_to_finish()
	_thread = Thread.new()
	_thread.start(_warm_all.bind(paths, _gen), Thread.PRIORITY_LOW)


## Stops the loading thread (quitting): it ends after the picture it is on.
static func stop() -> void:
	_gen += 1
	if _thread != null and _thread.is_started():
		_thread.wait_to_finish()
	_thread = null


static func _list_png(dir: String, rel: String, out: Array[String]) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".png"):
			out.append(rel.path_join(f))
	for sub in DirAccess.get_directories_at(dir):
		_list_png(dir.path_join(sub), rel.path_join(sub), out)


static func _warm_all(paths: Array[String], gen: int) -> void:
	var t0 := Time.get_ticks_msec()
	for path in paths:
		if gen != _gen:
			return
		var t := _make(path)
		_mutex.lock()
		if gen == _gen and t != null:
			_warm[path] = t
		_mutex.unlock()
	print("pictures loaded: %d in %.1f s" % [paths.size(), (Time.get_ticks_msec() - t0) / 1000.0])


static func _make(path: String) -> Texture2D:
	var p := assets_dir().path_join(path)
	if not FileAccess.file_exists(p) or FileAccess.get_file_as_bytes(p).size() == 0:
		p = p.get_basename() + ".webp"
	var img := Image.load_from_file(p)
	var t: Texture2D = ImageTexture.create_from_image(img) if img != null else null
	if hd and img != null:
		var h := _hd_texture(path, img.get_size())
		if h != null:
			t = h
	return t


## The HD version of a picture, with mipmaps (smooth when drawn smaller than its pixels), reporting the original's
## size; null when there is none or its size is not a whole multiple of the original's.
static func _hd_texture(path: String, size: Vector2i) -> Texture2D:
	var p := hd_dir().path_join(path.get_basename() + ".png")
	if not FileAccess.file_exists(p):
		return null
	var img := Image.load_from_file(p)
	if img == null or img.get_width() % size.x != 0 or img.get_width() / size.x * size.y != img.get_height():
		return null
	img.generate_mipmaps()
	var t := ImageTexture.create_from_image(img)
	t.set_size_override(size)
	return t
