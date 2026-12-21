## The folder that holds the game's data (data/, assets_original/, assets_hd/): the project's root while developing
## (the folder above game/, res://..), the program's own folder in the Windows build (build/release: Anthill.exe with
## the data next to it, tools/build_release.py), the working folder, or res:// in the Android app (the folders packed
## in by addons/outside_files). Found once, by data/text/en.json.
class_name GameRoot
extends RefCounted

static var _root := ""


static func path() -> String:
	if _root != "":
		return _root
	if OS.has_feature("android"):  # the folders are inside the app; a relative path would miss them there
		_root = "res://"
		return _root
	var tries := []
	var g := ProjectSettings.globalize_path("res://")
	if g != "" and not g.begins_with("res://"):
		tries.append(g.path_join(".."))
	tries.append(OS.get_executable_path().get_base_dir())
	tries.append(".")
	tries.append("res://")  # the Android app: the folders are inside it (addons/outside_files)
	for t: String in tries:
		if FileAccess.file_exists(t.path_join("data/text/en.json")):
			_root = t.simplify_path()
			return _root
	_root = tries[0].simplify_path()
	return _root
