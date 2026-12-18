## The unit and resource tables: data/xml/GameData/creeps.json and resources.json (the original XML,
## converted as-is). Each entry is a Dictionary of the element's child texts; list children (Sprites,
## SpawnDefinitions, ...) become Arrays of their items' texts.
class_name GameData
extends RefCounted

var creeps: Dictionary = {}
var resources: Dictionary = {}
## Dead bugs' body resources (data/bodies.json, measured in the original by tools/oracle/export_bodies.py):
## type -> {"updates": n, "parts": [[resource type, x, y, angle], ...]} in the body's own frame.
var bodies: Dictionary = {}


static func load_all() -> GameData:
	var G := GameData.new()
	G.creeps = _table("xml/GameData/creeps.json")
	G.resources = _table("xml/GameData/resources.json")
	var bf := FileAccess.open(LevelData.data_dir().path_join("bodies.json"), FileAccess.READ)
	if bf:
		G.bodies = JSON.parse_string(bf.get_as_text())
	return G


static func _table(rel: String) -> Dictionary:
	var out := {}
	var root := XmlNode.load_json(LevelData.data_dir().path_join(rel))
	for e in root.children:
		var d := {}
		for c in e.children:
			if c.children.is_empty():
				d[c.tag] = c.text
			else:
				var items: Array = []
				for it in c.children:
					items.append(it.text if it.children.is_empty() else it)
				d[c.tag] = items
		out[d.get("Type", "")] = d
	return out


static func num(d: Dictionary, key: String, default: float = 0.0) -> float:
	return F32.r(float(d[key])) if d.has(key) and String(d[key]) != "" else default
