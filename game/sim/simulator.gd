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
var hive_destroyed_update := -1
## Camera+0x38. The camera belongs to the drawing side, but its shake draws from the shared randomizer
## (two NextFp(-shake, shake) per frame while shaking), so the simulation must model it.
var camera_shake := 0.0
var current_dt := 0.0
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
	# Hive fields as the oracle shows them for level 11: radius 60, 1500 hp, GameObjectType 1, goal 0
	# (its index in the path finder's goals).
	hive = {"id": new_id(), "pos": level.markers.get(level.hive_marker, Vector2.ZERO), "radius": 60.0,
		"hp": 1500.0, "maxhp": 1500.0, "type": 1, "goal": 0, "alive": true}


func update() -> void:
	var dt := 0.0 if update_count < HOLD_UPDATES else DT
	# The lost screen: from the second update after the hive's destruction the game passes dt = 0, the
	# same hold as at the start (oracle: every creep, timer and the randomizer stand still from row 4539).
	if hive_destroyed_update >= 0 and update_count >= hive_destroyed_update + 2:
		dt = 0.0
	current_dt = dt
	_update_camera_shake()
	_update_spawn_system(dt)
	if update_count == 0:
		trails.append({"id": new_id()})  # the hive's first trail (imf::Trail is an Entity too)
	creep_sim.update(dt)
	update_count += 1


## The shake part of Camera::Update, which runs before Simulator::Update in Ingame::Update (oracle: its
## draws come first in the frame after a hive hit).
func _update_camera_shake() -> void:
	if camera_shake <= 0.0:
		return
	camera_shake = F32.mul(camera_shake, 0.8999999761581421)
	if camera_shake < 1.0:
		camera_shake = 0.0
	var _sx := rng.next_fp_range(-camera_shake, camera_shake)
	var _sy := rng.next_fp_range(-camera_shake, camera_shake)


## Simulator::UpdateSpawnSystem
func _update_spawn_system(dt: float) -> void:
	spawns.update(dt)
	while not spawns.due.is_empty():
		var e: Dictionary = spawns.due[0]
		if e.res:
			var variant := rng.next_int(0, 6)
			var rd: Dictionary = game.resources[e.type]
			var hp := GameData.num(rd, "Health", 0.0)
			# ResourceDefinition+0: 0 = a pool (aphids, larvae, earth), 2 = an artifact (emerald, ruby: Value 0),
			# 1 = a carried piece (read from the oracle for level 11's pool and emerald; the rest inferred).
			var cat := 0 if rd.has("PoolAmount") else (2 if String(rd.get("Value", "")) == "0" else 1)
			resources.append({"id": new_id(), "kind": e.type, "pos": Vector2(e.x, e.y), "variant": variant,
				"radius": GameData.num(rd, "BaseRadius", 0.0), "type": 2, "cat": cat, "hp": hp, "maxhp": hp,
				"attached": 0, "alive": true})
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
	# One draw per creep, also with a single sprite (Next(1); oracle: the ladybug made at row 960).
	var sprites: Variant = d.get("Sprites", null)
	var n := (sprites as Array).size() if sprites is Array and (sprites as Array).size() > 0 else 1
	c.sprite = rng.next_n(n)
	return c


## Simulator::HitTarget for hives and resources (creep targets: not ported yet). Attack and defence
## types are 0 for the bugs and resources ported so far and 3 for the hive, so the damage is not halved.
func hit_target(attacker: Dictionary, t: Dictionary, damage: float) -> void:
	if not t.get("alive", true) or damage <= 0.0:
		return
	var hp := F32.sub(t.hp, damage)
	if hp <= 0.0:
		kill_target(attacker, t)
		return
	t.hp = hp
	if t == hive:
		# Camera::SetShake(1.25 + 3.75 * clamp((damage - 2.5) / (100 - 2.5), 0, 1)), in hit points of the
		# hive's maximum; the shake keeps the larger value.
		var f := F32.div(1.0, t.maxhp)
		var a := F32.mul(f, 2.5)
		var ratio := F32.div(F32.sub(F32.mul(damage, f), a), F32.sub(F32.mul(f, 100.0), a))
		ratio = clampf(ratio, 0.0, 1.0)
		var v := F32.mla(1.25, ratio, 3.75)
		if camera_shake < v:
			camera_shake = v
	attacker.seeking = true  # +0x7c


## Simulator::KillTarget (hive and resources only, so far): the hive's destruction ends the level.
func kill_target(_attacker: Dictionary, t: Dictionary) -> void:
	t.hp = 0.0
	t.alive = false
	if t == hive:
		hive_destroyed_update = update_count
	else:
		resources.erase(t)


## A snapshot in tools/oracle/record.py's format.
func snapshot(frame: int) -> Dictionary:
	var cs: Array = []
	for c in creeps:
		cs.append([c.id, c.type, c.pos.x, c.pos.y, c.rot, c.maxhp, c.hp, c.radius])  # +0x48 max, +0x4c hp
	var res: Array = []
	for r in resources:
		res.append([r.id, r.pos.x, r.pos.y])
	return {"frame": frame, "t": snappedf(frame / 60.0, 0.0001), "creeps": cs, "draws": rng.draws, "rng": [rng.z, rng.w],
		"other": {"0x64": [[hive.id, hive.pos.x, hive.pos.y]] if hive.alive else [], "0x70": res}}
