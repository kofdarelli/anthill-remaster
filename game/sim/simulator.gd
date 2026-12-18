## The fixed-step game simulation (imf::Simulator and the systems it drives), kept apart from drawing.
## One call of update() is one imf::Simulator::Update; the original runs one per frame at 60 fps.
##
## Port status (see docs/PLAN.md): spawn schedule, spawn timing, entity ids, hive and resources follow the
## original; creep behaviour is being ported (CreepSimulator), player ants and trails are not yet.
class_name Simulator
extends RefCounted

const DT := 0.01666666753590107  # 1/60 as float32, the GameTime step the original passes
## The first Simulator::Update calls of a level get dt = 0 while imf::Ingame still holds a menu overlay
## (Ingame+0x50, the loading screen fading out): 55 calls (the load-frame update and 54 more) in the
## oracle for level11 (evidence B, measured; tools/oracle notes in docs/RECON.md).
const HOLD_UPDATES := 55

var level: LevelData
var game: GameData
var rng: Randomizer
var spawns := SpawnSystem.new()
var update_count: int = 0
## imf::Entity's global id counter. Ids 0-3 are taken before the level (by the menus); a level
## started from the main menu after boot begins at 4 (evidence B).
var next_id: int = 4

var hive: Dictionary = {}
var resources: Array = []  # Simulator+0x70
var creeps: Array = []  # Simulator+0x58
var trails: Array = []
var creep_sim: CreepSim


func _init(level_data: LevelData, randomizer: Randomizer) -> void:
	level = level_data
	game = level_data.game
	rng = randomizer
	creep_sim = CreepSim.new(self)


func new_id() -> int:
	next_id += 1
	return next_id - 1


## Level load: the spawn schedule is rolled here, then the hive is built.
func load_level() -> void:
	spawns.build(level, rng)
	hive = {"id": new_id(), "pos": level.markers.get(level.hive_marker, Vector2.ZERO)}


func update() -> void:
	var dt := 0.0 if update_count < HOLD_UPDATES else DT
	_update_spawn_system(dt)
	if update_count == 0:
		trails.append({"id": new_id()})  # the hive's first trail (imf::Trail is an Entity too)
	creep_sim.update(dt)
	update_count += 1


## Simulator::UpdateSpawnSystem
func _update_spawn_system(dt: float) -> void:
	spawns.update(dt)
	while not spawns.due.is_empty():
		var e: Dictionary = spawns.due[0]
		if e.res:
			var variant := rng.next_int(0, 6)
			resources.append({"id": new_id(), "type": e.type, "pos": Vector2(e.x, e.y), "variant": variant})
		else:
			create_creep(e.type, Vector2(e.x, e.y), e.name)
		SpawnSystem.heap_pop(spawns.due)


## Simulator::CreateCreep
func create_creep(type: String, pos: Vector2, cname: String) -> Dictionary:
	var d: Dictionary = game.creeps[type]
	var hp := GameData.num(d, "Health", 1.0)
	var c := {
		"id": new_id(), "type": type, "def": d, "name": cname, "pos": pos, "rot": 0.0,
		"hp": hp, "maxhp": hp, "radius": GameData.num(d, "BaseRadius", 0.0),
	}
	creeps.append(c)
	creep_sim.on_creep_created(c)
	# Visualizer::EntityAdded (drawing side) picks a sprite variant from the shared randomizer.
	var sprites: Variant = d.get("Sprites", null)
	if sprites is Array and (sprites as Array).size() > 0:
		c.sprite = rng.next_n((sprites as Array).size())
	return c


## A snapshot in tools/oracle/record.py's format.
func snapshot(frame: int) -> Dictionary:
	var cs: Array = []
	for c in creeps:
		cs.append([c.id, c.type, c.pos.x, c.pos.y, c.rot, c.hp, c.maxhp, c.radius])
	var res: Array = []
	for r in resources:
		res.append([r.id, r.pos.x, r.pos.y])
	return {"frame": frame, "t": snappedf(frame / 60.0, 0.0001), "creeps": cs,
		"other": {"0x64": [[hive.id, hive.pos.x, hive.pos.y]], "0x70": res}}
