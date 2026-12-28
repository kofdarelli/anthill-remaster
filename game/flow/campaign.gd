## The campaign's territories and levels: GameData/territories.xml (TerritoryDefinitionTable), converted to
## data/xml/GameData/territories.json. Per territory: Name (map0..), Title, LongTitle; per level: Name, Title (a text
## key), IntroducedUnitTypes, StarTiers (score thresholds, LevelDefinition+0x20) and Connections (the levels it
## unlocks). A territory also has UnlockedByLevel (the level whose win opens it), Type ("OneLevel": Infinity, whose
## minimap starts its level at once) and NewSignal (the setting behind its New! badge).
class_name Campaign
extends RefCounted

var territories: Array = []  # [{name, title, long_title, levels: [level names], unlocked_by, one_level, new_signal, version}]
var levels := {}  # level name -> {name, title, territory, tiers: [float], connections: [names], units: [types], win_stars}

static var _cache: Campaign = null


## Every level in the territories' order (GameData/territories.xml).
func order() -> Array:
	var out := []
	for t in territories:
		out.append_array(t.levels)
	return out


static func get_campaign() -> Campaign:
	if _cache == null:
		_cache = Campaign.new()
		_cache._load()
	return _cache


func _load() -> void:
	var x := XmlNode.load_json(LevelData.data_dir().path_join("xml/GameData/territories.json"))
	if x == null:
		return
	for t in x.children:
		if t.tag != "Territory":
			continue
		var ter := {"name": t.attr("Name"), "title": t.attr("Title"), "long_title": t.attr("LongTitle"), "levels": [],
			"unlocked_by": t.attr("UnlockedByLevel"), "one_level": t.attr("Type") == "OneLevel",
			"new_signal": t.attr("NewSignal"), "version": t.attr("AvailableInVersion")}
		for l in t.children:
			if l.tag != "Level":
				continue
			var lv := {"name": "", "title": "", "territory": ter.name, "tiers": [], "connections": [], "units": [], "win_stars": 1}
			for c in l.children:
				match c.tag:
					"Name": lv.name = c.text.strip_edges()
					"Title": lv.title = c.text.strip_edges()
					"StarsFromVictory": lv.win_stars = int(c.text)
					"StarTiers":
						for k in c.children:
							lv.tiers.append(float(k.text))
					"Connections":
						for k in c.children:
							lv.connections.append(k.text.strip_edges())
					"IntroducedUnitTypes":
						for k in c.children:
							lv.units.append(k.text.strip_edges())
			ter.levels.append(lv.name)
			levels[lv.name] = lv
		territories.append(ter)


## The territory of this name, {} when there is none.
func territory(ter: String) -> Dictionary:
	for t in territories:
		if t.name == ter:
			return t
	return {}


## World::Update's GameWonMenu::MenuData: the level's localised title, the score parts (Simulator+0x104..+0x110: the
## sums by AddScore type 0..3, shown as food, kills, -, bonus; level 0: 170 and 76, as the oracle's labels) and the
## star tiers ({0, best > 0}, then {int(threshold), threshold <= best}) against the best score kept before this game
## (SessionSystem::GetScore).
func won_data(level_name: String, sim: Simulator, text: Dictionary, best: int) -> Dictionary:
	var lv: Dictionary = levels.get(level_name, {})
	var tiers := [[0, best > 0]]
	for th in lv.get("tiers", []):
		tiers.append([int(th), float(th) <= float(best)])
	return {"title": String(text.get(String(lv.get("title", "")), level_name)),
		"parts": sim.score_parts.duplicate(), "tiers": tiers}
