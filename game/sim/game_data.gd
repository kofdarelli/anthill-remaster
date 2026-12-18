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
## What CreepDefinition::Load computes (data/creep_defs.json, tools/oracle/export_creep_defs.py): type ->
## {"owner": def+8 (1 = gatherer), "group": def+0x1c bits, "target_mask": def+0x20, "preferred": [types],
## "search_radius": def+0x60}.
var creep_defs: Dictionary = {}
## The upgrades bought (Upgrades.apply has rewritten the unit table for them; Courage is read where it acts).
var upgrades: Array = []


static func load_all() -> GameData:
	var G := GameData.new()
	G.creeps = _table("xml/GameData/creeps.json")
	G.resources = _table("xml/GameData/resources.json")
	var cf := FileAccess.open(LevelData.data_dir().path_join("creep_defs.json"), FileAccess.READ)
	if cf:
		G.creep_defs = JSON.parse_string(cf.get_as_text())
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
	if not d.has(key):
		return default
	var v: Variant = d[key]
	if v is String:
		return F32.r(float(v)) if v != "" else default
	return F32.r(float(v))  # a number Upgrades.apply wrote
