## One level's definition: data/xml/LevelData/<level>.json (the original XML, converted as-is) plus
## data/levels/<level>.json, the geometry that tools/oracle/export_level.py read from the original after it
## loaded the level (point markers, rectangle areas, the path finder's obstacles; evidence B).
class_name LevelData
extends RefCounted

var name: String = ""
var xml: XmlNode
var geo: Dictionary = {}
var markers: Dictionary = {}  # name -> Vector2
var areas: Dictionary = {}  # name -> Rect2
var prespawns: Array = []  # [{attr: value}]
var waves: Array = []  # [{time, objects: [{attr: value}]}]
var decks: Dictionary = {}  # id -> {cards: [[bool, weight]], cur: [...], total}
var start_resources: int = 0
var hive_marker: String = "hive"
var game: GameData


static func data_dir() -> String:
	return GameRoot.path().path_join("data")


static func load_level(level_name: String, game_data: GameData) -> LevelData:
	var L := LevelData.new()
	L.name = level_name
	L.game = game_data
	L.xml = XmlNode.load_json(data_dir().path_join("xml/LevelData/%s.json" % level_name))
	var f := FileAccess.open(data_dir().path_join("levels/%s.json" % level_name), FileAccess.READ)
	if f == null:
		push_error("missing data/levels/%s.json: run tools/oracle/export_level.py %s" % [level_name, level_name])
		return null
	L.geo = JSON.parse_string(f.get_as_text())
	for k in L.geo.markers:
		var p: Array = L.geo.markers[k]
		L.markers[k] = Vector2(p[0], p[1])
	for k in L.geo.areas:
		var r: Array = L.geo.areas[k]
		L.areas[k] = Rect2(r[0], r[1], r[2], r[3])
	L.start_resources = int(L.xml.value("StartResources", "0"))
	L.hive_marker = L.xml.value("HivePosition", "hive")
	var decks_node := L.xml.child("Decks")
	if decks_node != null:
		for d in decks_node.all("Deck"):
			var cards: Array = []
			for i in int(d.attr("Positives", "0")):
				cards.append([true, 1.0])
			for i in int(d.attr("Negatives", "0")):
				cards.append([false, 1.0])
			L.decks[d.attr("Id")] = {"cards": cards, "cur": [], "total": 0.0}
	var pre := L.xml.child("PreSpawns")
	if pre != null:
		for so in pre.all("SpawnObject"):
			L.prespawns.append(so.attrs)
	var wv := L.xml.child("Waves")
	if wv != null:
		# every child is a wave, whatever its name: level20.xml's "<<Wave" (an element named "<Wave") is read as one
		# (oracle: level 20 has 13 waves, the second 40 s long)
		for w in wv.children:
			var objs: Array = []
			for so in w.all("SpawnObject"):
				objs.append(so.attrs)
			L.waves.append({"time": w.attr("Time", "0"), "objects": objs})
	return L


func is_creep(type: String) -> bool:
	return game.creeps.has(type)


func is_resource(type: String) -> bool:
	return game.resources.has(type)


## Level::RollDeck: an unknown id always passes without a draw. A deck is a bag of weighted cards, drawn
## without replacement and refilled (in file order: positives, then negatives) when empty.
func roll_deck(id: String, rng: Randomizer) -> bool:
	if not decks.has(id):
		return true
	var d: Dictionary = decks[id]
	if d.cur.is_empty():
		d.cur = d.cards.duplicate(true)
		var total := 0.0
		for c in d.cur:
			total = F32.add(total, c[1])
		d.total = total
	var r := rng.next_fp_range(0.0, d.total)
	var pick := 0
	var acc := 0.0
	var found := false
	for i in d.cur.size():
		acc = F32.add(acc, d.cur[i][1])
		if r <= acc:
			pick = i
			found = true
			break
	if not found:
		pick = 0
	var card: Array = d.cur[pick]
	d.total = F32.sub(d.total, card[1])
	d.cur.remove_at(pick)
	return card[0]


## Level::GetPosition: a point marker as it is; a rectangle area gives a random point inside it
## (x first, then y); otherwise the text is parsed as "x;y" / "x y".
func get_position(where: String, rng: Randomizer) -> Vector2:
	if markers.has(where):
		return markers[where]
	if areas.has(where):
		var r: Rect2 = areas[where]
		var x := rng.next_fp_range(r.position.x, F32.add(r.position.x, r.size.x))
		var y := rng.next_fp_range(r.position.y, F32.add(r.position.y, r.size.y))
		return Vector2(x, y)
	var p := where.replace(";", " ").split(" ", false)
	return Vector2(F32.r(float(p[0])), F32.r(float(p[1])))
