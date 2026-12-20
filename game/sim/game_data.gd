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
## "search_radius": def+0x60, "raw": the definition's first 0x110 bytes (read by offset: CreepSim.def_u8/_i32/_f32)}.
var creep_defs: Dictionary = {}
## The upgrades bought (Upgrades.apply has rewritten the unit table for them; Courage is read where it acts).
var upgrades: Array = []
## The behaviour machines (data/machines.json, tools/oracle/dump_machines.py): name -> {"start", "states": {name ->
## {"kind": "instruction" | "machine", "order": [[input, next state], ...] in the original's hash order}}}.
var machines: Dictionary = {}
## The ProjectileDefinitionTable, built in the original's code (data/projectile_defs.json,
## tools/oracle/export_projectile_defs.py): name -> {"type", "sprite", "hit_effect", "cue", "effect_scale", "kind"
## (0 mortar arc, 1 straight / homing, 2 timed explosion, 3 bomb, 4 burner, 5 anti-air), "speed", "shake", "follow_up"}.
var projectile_defs: Dictionary = {}


static func load_all() -> GameData:
	var G := GameData.new()
	G.creeps = _table("xml/GameData/creeps.json")
	G.resources = _table("xml/GameData/resources.json")
	var cf := FileAccess.open(LevelData.data_dir().path_join("creep_defs.json"), FileAccess.READ)
	if cf:
		G.creep_defs = JSON.parse_string(cf.get_as_text())
	var pf := FileAccess.open(LevelData.data_dir().path_join("projectile_defs.json"), FileAccess.READ)
	if pf:
		G.projectile_defs = JSON.parse_string(pf.get_as_text())
	var bf := FileAccess.open(LevelData.data_dir().path_join("bodies.json"), FileAccess.READ)
	if bf:
		G.bodies = JSON.parse_string(bf.get_as_text())
	var mf := FileAccess.open(LevelData.data_dir().path_join("machines.json"), FileAccess.READ)
	if mf:
		var raw: Dictionary = JSON.parse_string(mf.get_as_text()).machines
		for n in raw:
			var states := {}
			for s in raw[n].states:
				var ways := {}
				var keys: Array = []
				for w in s.transitions:
					ways[w[0]] = w[1]
					keys.append(w[0])
				# BehaviorMachine::Update tries a state's ways in its unordered map's order (11 buckets)
				var order: Array = []
				for k in Simulator.boost_order(keys, 11):
					order.append([k, ways[k]])
				states[s.name] = {"kind": s.kind, "order": order}
			G.machines[n] = {"start": raw[n].start, "states": states}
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
					if it.children.is_empty() and not it.attrs.is_empty():
						items.append(it.attrs.duplicate())  # attribute-only items (SpawnDefinitions' SpawnObject)
					else:
						items.append(it.text if it.children.is_empty() else it)
				d[c.tag] = items
		out[d.get("Type", "")] = d
	return out


static func num(d: Dictionary, key: String, default: float = 0.0) -> float:
	if not d.has(key):
		return F32.r(default)  # a default too is a float32 in the original (0.4 for MoveRotationSpeed: level 17)
	var v: Variant = d[key]
	if v is String:
		return F32.r(float(v)) if v != "" else F32.r(default)
	return F32.r(float(v))  # a number Upgrades.apply wrote
