## The folder that holds the game's data (data/, assets_original/, assets_hd/): the project's root while developing
## (the folder above game/, res://..), the program's own folder in the Windows build (build/release: Anthill.exe with
## the data next to it, tools/build_release.py), or the working folder. Found once, by data/text/en.json.
class_name GameRoot
extends RefCounted

static var _root := ""


static func path() -> String:
	if _root != "":
		return _root
	var tries := []
	var g := ProjectSettings.globalize_path("res://")
	if g != "" and not g.begins_with("res://"):
		tries.append(g.path_join(".."))
	tries.append(OS.get_executable_path().get_base_dir())
	tries.append(".")
	for t: String in tries:
		if FileAccess.file_exists(t.path_join("data/text/en.json")):
			_root = t.simplify_path()
			return _root
	_root = tries[0].simplify_path()
	return _root
