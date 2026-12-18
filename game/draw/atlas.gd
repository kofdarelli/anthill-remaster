## The original pictures: sprite sheets with their frame lists (<sheet>.txt: `<prefix>_$sym_N[4444] = x y w h`
## in sheet pixels) and loose textures, loaded from assets_original/apk/assets (the empty .png names stand for the
## .webp beside them, as the original's path remap does). Rects handed out are in content units (sheet pixels / 2),
## the unit of the original's batch entries.
class_name Atlas
extends RefCounted

const SHEETS := ["Sprites/ingame_0[4444].png", "Sprites/ingame_0[8888].png", "Levels/levels_0[4444].png"]

static var _frames := {}  # "$sym_N[4444]" -> [sheet path, Rect2 content units]
static var _tex := {}


static func assets_dir() -> String:
	return ProjectSettings.globalize_path("res://").path_join("..").simplify_path().path_join("assets_original/apk/assets")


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
	var p := assets_dir().path_join(path)
	if not FileAccess.file_exists(p) or FileAccess.get_file_as_bytes(p).size() == 0:
		p = p.get_basename() + ".webp"
	var img := Image.load_from_file(p)
	var t: Texture2D = ImageTexture.create_from_image(img) if img != null else null
	_tex[path] = t
	return t
