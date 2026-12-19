@tool
extends EditorPlugin
## On the PC the game reads its data, the original's pictures and the HD pictures from folders beside game/ (GameRoot).
## An Android app is one file, so this puts them inside it, at res://data, res://assets_original/apk/assets and
## res://assets_hd (GameRoot finds res:// there). The same folders as tools/build_release.py copies.
var _e := OutsideFiles.new()


func _enter_tree() -> void:
	add_export_plugin(_e)


func _exit_tree() -> void:
	remove_export_plugin(_e)


class OutsideFiles extends EditorExportPlugin:
	const FOLDERS := [
		["data", [".json", ".ogg", ".wav"]],
		["assets_original/apk/assets/Backdrops", []],
		["assets_original/apk/assets/Fonts", []],
		["assets_original/apk/assets/Levels", []],
		["assets_original/apk/assets/Menus", []],
		["assets_original/apk/assets/Sprites", []],
		["assets_original/apk/assets/Textures", []],
		["assets_hd", [".png", ".webp"]],
	]

	func _get_name() -> String:
		return "OutsideFiles"

	func _export_begin(features: PackedStringArray, _debug: bool, _path: String, _flags: int) -> void:
		if not features.has("android"):
			return
		var root := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
		var n := 0
		for d: Array in FOLDERS:
			var c := _folder(root.path_join(d[0]), "res://" + d[0], d[1])
			if c == 0:
				push_error("nothing in " + d[0])
			n += c
		print("outside files: ", n)

	func _folder(from: String, to: String, endings: Array) -> int:
		var n := 0
		for f in DirAccess.get_files_at(from):
			if not endings.is_empty() and not endings.any(func(e: String) -> bool: return f.ends_with(e)):
				continue
			add_file(to.path_join(f), FileAccess.get_file_as_bytes(from.path_join(f)), false)
			n += 1
		for s in DirAccess.get_directories_at(from):
			n += _folder(from.path_join(s), to.path_join(s), endings)
		return n
