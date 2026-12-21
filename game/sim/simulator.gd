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
const HIVE_REMOVED_UPDATES := 0  # the hive goes into the zombie list and is removed (DestroyEntity) in the update it dies
## Camera+0x38. The camera belongs to the drawing side, but its shake draws from the shared randomizer
## (two NextFp(-shake, shake) per frame while shaking), so the simulation must model it.
var camera_shake := 0.0
var current_dt := 0.0
var frame_time := 0.0  # the World's frame time (the drawing's clocks run on it)
var creeps: Array = []  # Simulator+0x58
## The creeps and the resources by id (kept with the two lists: an id is never used twice, so a lookup here finds what
## the walk over the list found, without the walk).
var creep_by_id: Dictionary = {}
var res_by_id: Dictionary = {}
## Drawing-side entities the simulation makes but never reads (their ids and random draws are the simulation's):
## effect objects (Simulator+0x7c: fight clouds, death drops, splat marks) and floaters (score numbers).
var effects: Array = []
var tutorial_effects: Dictionary = {}  # Simulator+0xc4: the tutorial's ShowEffect effects, name -> id
var floaters: Array = []
## Projectiles (Simulator+0x88); the ones made during an update wait in +0x94 and join after the update's
## projectile pass, so they first move in the next update.
var projectiles: Array = []
var new_projectiles: Array = []
## Set once this update's resource pass is over: a body made after it (by a projectile) has already been drawn
## once when the next update's pass looks at it.
var resources_done := false
## The cues of the projectiles that arrived in this update (ProjectileDefinition+0x14, AudioHandler::PlayCue in
## UpdateProjectile), for the sound side (game/audio/level_sounds.gd); the simulation never reads it.
var projectile_cues: Array = []
var trails: Array = []
var creep_sim: CreepSim
## Machine instructions reached that are not ported yet (warned once each).
var missing_instructions: Dictionary = {}
var trail_sim: TrailSim
var tutorial := Tutorial.new()
## imf::Player: food (+0x00) and score.
var food: int = 0
var max_owned := {}  # Level+0xc0: kind -> the most the player may own, -1 = any
## The milk larvae brought home: Player+0x18 (food per second, a float) and +0x1c (how many: the toolbar's larva
## icons); Simulator+0xfc gathers the frame time, and every whole second adds int(food per second + 0.5) to the food.
var food_per_second := 0.0
var food_generators := 0
var food_clock := 0.0
## Frames on which the larvae's food came (Toolbar::ResourceGeneratorTick: the icons flash), for the drawing.
var generator_ticks := 0
var score: int = 0
## Player+0x08 + type x 4: the score by AddScore type (drawing only: the won screen's parts).
var score_parts: Array = [0, 0, 0, 0]
## Simulator+0x100: the level is won (an update ran with all waves done); World::Update then makes the won screen.
var won := false
## Player+0x20: ants of each kind the player owns (bought, or given by the level); Player+0x3c: how many of
## them are out of the hive now. The hive sends one out when fewer are out than owned.
var owned: Dictionary = {}
var out: Dictionary = {}
## The tutorial's CenterCamera trigger, for the camera ({"Position": marker, "Zoom": z}); {} = none.
var center_camera_request: Dictionary = {}
## The shake offset Camera::Update drew this frame (null when none); GameWorld hands it to the camera.
var camera_shake_offset = null
## GameWorld.update_camera, called by update() where World::Update runs Camera::Update.
var camera_update: Callable
var enabled_types: Dictionary = {}  # EnableUnitType triggers taken
var disabled_types: Dictionary = {}  # the kinds whose Start<Kind>s count is below 0
## The tutorial step the level is in ("" without a tutorial), fed by the tutorial system or the replay.
## Simulator-level events of the current update, for the replay logs (same names as the oracle's log).
var events: Array = []
## Toolbar::ShowHiveWarning calls of this update (HitTarget on the hive: the damage as a share of the hive's maximum
## health); the Visualizer's toolbar takes them (its red flash) and empties the list.
var hive_warnings: Array = []
## The camera (GameWorld's), for the input: World::ToWorldPosition / ToScreenPosition and the edge scroll.
var camera: GameCamera = null
## Simulator+0xac: the interfaces that take the input before the trail simulator (the trail menu, the
## selected trail's delete button), in creation order: {"id", "kind", ...}.
var interfaces: Array = []
## The interfaces take their entity ids here (touches mode); the command layer feeds them as "ids" instead.
var make_interfaces := false


func _init(level_data: LevelData, randomizer: Randomizer) -> void:
	level = level_data
	game = level_data.game
	rng = randomizer
	creep_sim = CreepSim.new(self)
	trail_sim = TrailSim.new(self)


func new_id() -> int:
	next_id += 1
	return next_id - 1


## Level load: the spawn schedule is rolled here, then the hive is built.
func load_level() -> void:
	spawns.build(level, rng)
	food = int(level.start_resources)
	# Hive fields as the oracle shows them for level 11: radius 60, 1500 hp, GameObjectType 1, goal 0
	# (its index in the path finder's goals).
	hive = {"id": new_id(), "pos": level.markers.get(level.hive_marker, Vector2.ZERO), "radius": 60.0,
		"hp": 1500.0, "maxhp": 1500.0, "type": 1, "goal": 0, "alive": true,
		"trails": {},  # Hive+0x9c kind -> CreepTrail ids
		"timers": {},  # Hive+0x74 kind -> time since the last ant left
		"next": {}}  # Hive+0x58 kind -> which of the kind's trails gets the next ant
	for k in [["worker", "StartWorkers"], ["soldier", "StartSoldiers"], ["spitter", "StartSpitters"], ["bomber", "StartBombers"]]:
		var n := int(level.xml.value(k[1], "0"))
		if n > 0:
			owned[k[0]] = n
		# Simulator::Simulator (0x39963c): a kind whose start count is below 0 has its toolbar button disabled
		# (Toolbar::SetButtonEnabled(kind, false)) until the tutorial's EnableUnitType names it
		if n < 0:
			disabled_types[k[0]] = true
	# LevelDefinition::Load: Level+0xc0, the most of each kind the player may own (Level.MaxWorkers / MaxSoldiers /
	# MaxSpitters / MaxBombers, -1 = no limit; only levels 26 and 99 set them)
	for k in [["worker", "MaxWorkers"], ["soldier", "MaxSoldiers"], ["spitter", "MaxSpitters"], ["bomber", "MaxBombers"]]:
		max_owned[k[0]] = int(level.xml.value(k[1], "-1"))
	tutorial.load(level.xml.child("Tutorial"), Simulator.load_text("en"))
	tutorial.start()


## data/text/<lang>.json (tools/convert_text.py): text key -> text.
static func load_text(lang: String) -> Dictionary:
	var f := FileAccess.open(LevelData.data_dir().path_join("text/%s.json" % lang), FileAccess.READ)
	if f == null:
		push_error("no text table data/text/%s.json (run tools/convert_text.py)" % lang)
		return {}
	return JSON.parse_string(f.get_as_text())


func update() -> void:
	resources_done = false
	projectile_cues.clear()
	var dt := 0.0 if update_count < HOLD_UPDATES else DT
	# The lost screen: from the second update after the hive's destruction the game passes dt = 0, the
	# same hold as at the start (oracle: every creep, timer and the randomizer stand still from row 4539).
	if hive_destroyed_update >= 0 and update_count >= hive_destroyed_update + 2:
		dt = 0.0
	# Simulator::AllWavesDone (SpawnSystem::GetTotalTimeLeft <= 0, not in Infinity mode), checked at the start
	# of the update: from then on the update runs with dt = 0 and ends with the tutorial signal "wavesDone"
	# (oracle, level 0: every creep stands still from row 10477 on). The won screen follows from it.
	# World::Update runs the tutorial first, with the frame's time (0 while the start overlay holds the game)
	tutorial.update(0.0 if update_count < HOLD_UPDATES else DT)
	# Trigger flags are used up in the same frame, each taken in a loop until none is left: CenterCamera by
	# World::Update (the camera; the last one wins), SetHiveHealth, EnableUnitType and DisableUnitType by
	# Simulator::Update (0x394a60: the living hives' health +0x4c = Value; Toolbar::SetButtonEnabled(Type, 1 / 0))
	while true:
		var cc := tutorial.take_flag("CenterCamera")
		if cc.is_empty():
			break
		center_camera_request = cc.data
	while true:
		var hh := tutorial.take_flag("SetHiveHealth")
		if hh.is_empty():
			break
		if not hive.is_empty() and hive.get("alive", true):
			hive.hp = F32.r(float(hh.data.get("Value", "0")))
	# Simulator+0xfc: the frame time (the GameTime's, also while the waves are done) gathered; each whole second
	# the larvae's food (Simulator::Update 0x394a60, after SetHiveHealth)
	food_clock = F32.add(dt, food_clock)
	if 1.0 <= food_clock:
		food_clock = F32.sub(food_clock, 1.0)
		food += int(F32.add(food_per_second, 0.5))  # float32 add, truncated (vcvt.s32.f32)
		generator_ticks += 1
	while true:
		var eu := tutorial.take_flag("EnableUnitType")
		if eu.is_empty():
			break
		set_button_enabled(String(eu.data.get("Type", "")), true)
	while true:
		var du := tutorial.take_flag("DisableUnitType")
		if du.is_empty():
			break
		set_button_enabled(String(du.data.get("Type", "")), false)
	var frame_dt := dt
	frame_time = dt
	var waves_done := all_waves_done()
	if waves_done:
		dt = 0.0
	current_dt = dt
	_update_camera_shake()
	# World::Update runs Camera::Update here, between the tutorial and the simulator, with the frame's time
	if camera_update.is_valid():
		camera_update.call(frame_dt)
	# The level's pre-spawns come out on the load-frame update even under the tutorial's FreezeSpawnSystem
	# (oracle, level 0: they exist at frame 0 while the flag is on and no build trail was made, so the flags
	# were already set) - probably because the original places them while loading.
	if update_count == 0 or not tutorial.has_flag("FreezeSpawnSystem"):
		_update_spawn_system(dt)
	_update_hive_spawning(dt)
	creep_sim.update(dt)
	trail_sim.update(dt)
	_update_resources(dt)
	resources_done = true
	_update_effects(dt)
	for p in projectiles:
		_update_projectile(p, dt)
	projectiles.append_array(new_projectiles)
	new_projectiles.clear()
	_update_tutorial_effects()
	destroy_zombies()
	# Simulator::DestroyEntity(hive) -> TrailSimulator::OnHiveRemoved: the build trail waiting at the hive is
	# cancelled (oracle, level 11: its handle is drawn up to frame 4536 and not from 4537, the update the hive dies in)
	if hive_destroyed_update >= 0 and update_count == hive_destroyed_update + HIVE_REMOVED_UPDATES:
		trail_sim.cancel_build_trail()
	trail_sim.post_update()
	if waves_done:
		signal_tutorial("wavesDone")
		won = true
	update_count += 1


## Simulator::Update's effect loop: an effect that plays once goes when the Visualizer says its sprite has played
## (EffectObject+0x30, behaviour 0); a timed one (behaviour 1, the remains) when its time (+0x38) runs out.
func _update_effects(dt: float) -> void:
	for e in effects.duplicate():
		if e.finished and e.behavior == 0:
			e.alive = false
		if e.alive and 0.0 < e.left:
			var l := F32.sub(e.left, dt)
			if 0.0 < l:
				e.left = l
			else:
				e.alive = false
		if not e.alive:
			effects.erase(e)
	# Floaters (drawing only): 1.5 s (Simulator::CreateFloater: +0x30 = +0x34 = 1.5), rising 5 units a second
	# (oracle: y 522.3 -> 522.2167 after one update, the time left 1.4833), gone when the time runs out
	for f in floaters.duplicate():
		var l := F32.sub(f.left, dt)
		f.pos = Vector2(f.pos.x, F32.sub(f.pos.y, F32.mul(5.0, dt)))
		if 0.0 < l:
			f.left = l
		else:
			floaters.erase(f)


## Simulator::Update after the projectile pass (0x394a60, PeekFlag "ShowEffect"): while the tutorial shows the flag
## and no effect of it is up, a looping effect (CreateLoopingEffectObject: an entity, it takes an id) of its Effect at
## its Position, kept in Simulator+0xc4 by name; once the flag is gone every such effect goes (zombie list).
## Level 1's do_bombing: tutorial_tap at 800;680 (oracle: entity made in the update of frame 213, before StartTrail).
func _update_tutorial_effects() -> void:
	var fl: Dictionary = {}
	for w in tutorial.flags:
		if w.name == "ShowEffect":
			fl = w
			break
	if fl.is_empty():
		for id in tutorial_effects.values():
			for e in effects:
				if e.id == id:
					e.alive = false
					effects.erase(e)
					break
		tutorial_effects.clear()
	elif tutorial_effects.is_empty():
		var name := String(fl.data.get("Effect", ""))
		var e := create_effect(name, flag_position(level, String(fl.data.get("Position", ""))), 0.0, 2, 1, -1.0)
		tutorial_effects[name] = e.id


## A tutorial flag's position (Variant::AsFpVector2): a marker of the level, else "x;y".
static func flag_position(lv: LevelData, where: String) -> Vector2:
	if lv.markers.has(where):
		return lv.markers[where]
	var p := where.replace(";", " ").split(" ", false)
	if p.size() < 2:
		return Vector2.ZERO
	return Vector2(F32.r(float(p[0])), F32.r(float(p[1])))


## Simulator::CreateEffectObject (behaviour 0: plays once, time -1) / CreateTempEffectObject (behaviour 1: lasts
## `time` seconds, fading). EffectObject: +0x1c angle, +0x24 draw group, +0x38/+0x3c time left / total, +0x40
## scale.
func create_effect(name: String, pos: Vector2, rot: float, group: int, behavior: int, time: float, scale := 1.0) -> Dictionary:
	var e := {"id": new_id(), "name": name, "pos": pos, "rot": rot, "group": group, "behavior": behavior,
		"left": time, "time": time, "scale": scale, "finished": false, "alive": true}
	effects.append(e)
	return e


## Simulator::CreateFloater(text key or number, position): a rising text (drawing only).
## Floater: +0x2c scale (2 from AddScore's), +0x30 / +0x34 time left / total (1.5 s).
func create_floater(text: String, pos: Vector2, scale := 2.0) -> void:
	floaters.append({"id": new_id(), "text": text, "pos": pos, "scale": scale, "left": 1.5, "time": 1.5})


func all_waves_done() -> bool:
	if spawns.waves.is_empty():
		return false
	return F32.sub(spawns.waves[-1].end, spawns.time) <= 0.0


## The hive part of Simulator::Update: per trail kind (in the hive map's bucket order), an ant leaves along the
## kind's trails in turn, at an interval that spreads the owned ants over the round trip (at least
## MinSpawnTime, at most 5 s, both divided among the trails).
func _update_hive_spawning(dt: float) -> void:
	if hive.is_empty() or not hive.alive:
		return
	for kind in Simulator.boost_order(hive.trails.keys(), 11):
		var ids: Array = hive.trails[kind]
		if ids.is_empty():
			continue
		var length := trail_sim.total_trail_length(kind)
		var timer: float = F32.add(hive.timers.get(kind, 0.0), dt)
		var d: Dictionary = game.creeps[kind]
		var speed := GameData.num(d, "MoveSpeed", 0.0)
		var min_spawn := GameData.num(d, "MinSpawnTime", 0.0)
		var owned_n: int = owned.get(kind, 0)
		var interval := F32.div(F32.div(length, speed), float(owned_n))
		var n := float(ids.size())
		var lo := F32.div(min_spawn, n)
		if interval < lo:
			interval = lo
		var hi := F32.div(5.0, n)
		if hi < interval:
			interval = hi
		if interval <= timer:
			if out.get(kind, 0) < owned_n:
				var i: int = hive.next.get(kind, 0)
				if i < ids.size():
					var t := trail_sim.get_trail(ids[i])
					if not t.is_empty() and not t.retracting:
						var c := create_creep(kind, hive.pos, "")
						c.trail = t.id
						c.on_path = true
						c.rot = t.heading
						c.heading = t.heading
				hive.next[kind] = (i + 1) % ids.size()
				timer = F32.sub(timer, interval)
			else:
				timer = interval
		hive.timers[kind] = timer


## boost::unordered_map iteration order for string keys: bucket by bucket (hash % buckets), newest first in a
## bucket (boost::hash<std::string>: seed ^= c + 0x9e3779b9 + (seed << 6) + (seed >> 2)).
static func boost_order(keys: Array, buckets: int) -> Array:
	# (the same keys give the same order: kept, the hive asks for it every update)
	var memo := str(buckets) + "\u0001" + "\u0001".join(PackedStringArray(keys))
	var known: Variant = _boost_memo.get(memo)
	if known != null:
		return (known as Array).duplicate()
	var tagged: Array = []
	for i in keys.size():
		var seed := 0
		for c in String(keys[i]).to_utf8_buffer():
			seed = (seed ^ ((c + 0x9e3779b9 + ((seed << 6) & 0xffffffff) + (seed >> 2)) & 0xffffffff)) & 0xffffffff
		tagged.append([seed % buckets, -i, keys[i]])
	tagged.sort()
	var order := tagged.map(func(t): return t[2])
	_boost_memo[memo] = order
	return order.duplicate()


static var _boost_memo := {}


## The shake part of Camera::Update, which runs before Simulator::Update in Ingame::Update (oracle: its
## draws come first in the frame after a hive hit).
func _update_camera_shake() -> void:
	if camera_shake <= 0.0:
		return
	camera_shake = F32.mul(camera_shake, 0.8999999761581421)
	if camera_shake < 1.0:
		camera_shake = 0.0
	var sx := rng.next_fp_range(-camera_shake, camera_shake)
	var sy := rng.next_fp_range(-camera_shake, camera_shake)
	camera_shake_offset = Vector2(sx, sy)  # Camera+0x3c; the camera (GameWorld) takes it


## Simulator::UpdateSpawnSystem
func _update_spawn_system(dt: float) -> void:
	spawns.update(dt)
	while not spawns.due.is_empty():
		var e: Dictionary = spawns.due[0]
		if e.res:
			# the rotation is a whole number of radians: float(Next(0, 6)) (UpdateSpawnSystem, evidence C)
			var rot := float(rng.next_int(0, 6))
			create_resource(e.type, Vector2(e.x, e.y), rot, e.name)
		else:
			var c := create_creep(e.type, Vector2(e.x, e.y), e.name)
			# a bunker creep (CreepDefinition+0x8 = 3) gets a "bunker" (DoNothing) made under it, linked both ways:
			# creep +0x124 = the bunker's id, bunker +0x120 = the creep's id (UpdateSpawnSystem 0x392068, evidence C;
			# oracle level 5: spitterbug_bunker 6 and bunker 7 at the same point)
			if int(c.cd.owner) == 3:
				var b := create_creep("bunker", Vector2(e.x, e.y), "")
				c.bunker = b.id
				b.bunker_of = c.id
		SpawnSystem.heap_pop(spawns.due)


## Simulator::CreateResource
func create_resource(type: String, pos: Vector2, rot: float, rname: String) -> Dictionary:
	var rd: Dictionary = game.resources[type]
	var hp := GameData.num(rd, "Health", 0.0)
	# ResourceDefinition+0 (ResourceDefinition::Load): 0 = a pool (aphids, larvae, earth); 1 = nothing to
	# look for (Score +0x20 < 1 and ValuePerSecond +0x1c <= 0: a dead bug's body before it falls apart,
	# earth); 2 = a piece to carry (aphid, body part) or an artifact (emerald, ruby: Value 0).
	var cat := 0
	if not rd.has("PoolAmount"):
		cat = 1 if GameData.num(rd, "Score", 0.0) < 1.0 and GameData.num(rd, "ValuePerSecond", 0.0) <= 0.0 else 2
	var r := {"id": new_id(), "kind": type, "name": rname, "pos": pos, "rot": rot,
		"radius": GameData.num(rd, "BaseRadius", 0.0), "type": 2, "cat": cat, "hp": hp, "maxhp": hp,
		"attached": 0, "alive": true}
	if game.bodies.has(type):
		# dt > 0 updates lived; the parts come on the body's "updates"-th (the Visualizer plays the body's sprite
		# after the simulator's update, also in the update the body was made in: one made after the resource pass,
		# by a projectile, has one more behind it at the next pass; oracle level 14, termite 25's body 34)
		r.body_age = 1 if resources_done and current_dt > 0.0 else 0
	resources.append(r)
	res_by_id[r.id] = r
	update_cell(r)
	return r


## Simulator::UpdateResource for every resource, then the sub-parts the bodies left are made (in that order,
## after CreepSimulator and TrailSimulator in Simulator::Update). A body's sprite plays once; when it ends,
## the Visualizer hands its child sprites back (Resource+0x58) and the body goes away.
func _update_resources(dt: float) -> void:
	var parts: Array = []
	for r in resources.duplicate():
		if not r.has("body_age") or dt <= 0.0:
			continue
		r.body_age += 1
		var b: Dictionary = game.bodies[r.kind]
		if r.body_age < int(b.updates):
			continue
		var c := F32.cosf(r.rot)
		var s := F32.sinf(r.rot)
		for p in b.parts:
			var lx: float = p[1]
			var ly: float = p[2]
			var x := F32.add(r.pos.x, F32.sub(F32.mul(c, lx), F32.mul(s, ly)))
			var y := F32.add(r.pos.y, F32.add(F32.mul(s, lx), F32.mul(c, ly)))
			# the part's angle comes back wrapped into [0, 2 pi) (oracle row 10129: the worker_group made on
			# a firebeetle part at 0.1992, the body's 6.0 + the part's 0.48 less 2 pi)
			var pr := F32.fmodf(F32.add(r.rot, float(p[3])), F32.TWO_PI)
			if pr < 0.0:
				pr = F32.add(pr, F32.TWO_PI)
			parts.append([String(p[0]), Vector2(x, y), pr, r.name])
		_remove_resource(r)
	for p in parts:
		if game.resources.has(p[0]):
			create_resource(p[0], p[1], p[2], p[3])
			events.append(["CreateResource", [p[1].x, p[1].y]])


func _remove_resource(r: Dictionary) -> void:
	r.alive = false
	resources.erase(r)
	res_by_id.erase(r.id)
	if String(r.get("name", "")) != "":
		signal_tutorial(r.name + "_dead")


func signal_tutorial(s: String) -> void:
	events.append(["Signal", s])
	tutorial.signal_event(s)


## The cell grid (Simulator+0x28, CellSystem): 256 x 256 cells from (0, 0), 5 x 4 of them on level 0 (read in
## the oracle). Queries visit the cells row by row, and in a cell the creeps in the order they came into it,
## so each creep keeps its cell and when it entered it.
const CELL := 256.0
var cell_counter := 0


func update_cell(c: Dictionary) -> void:
	var cx := clampi(int(floorf(c.pos.x / CELL)), 0, 4)
	var cy := clampi(int(floorf(c.pos.y / CELL)), 0, 3)
	var cell := Vector2i(cx, cy)
	if c.get("cell", Vector2i(-1, -1)) != cell:
		c.cell = cell
		cell_counter += 1
		c.cell_seq = cell_counter


## Simulator::AttachCreep(ant, resource): the ant joins the piece's worker_group (made on the first one,
## standing on the piece, going back the way the first ant came).
func attach_creep(c: Dictionary, r: Dictionary) -> void:
	events.append(["AttachCreep", c.id, r.id])
	var g := entity(r.get("group", 0))
	var weight := int(GameData.num(game.resources[r.kind], "Weight", 0.0))
	if g.is_empty():
		g = create_creep("worker_group", r.pos, "")
		events.append(["CreateCreep", "worker_group", [r.pos.x, r.pos.y], ""])
		r.group = g.id
		g.weight = weight
		g.resume_skip = true
		g.rot = r.rot
		g.outline = game.bodies.get("_outlines", {}).get(r.kind, null)
		g.outline_rot = 0.0
	if g.strength < weight:
		c.in_group = true
		c.group = g.id
		g.attached_creeps.append(c.id)
		if g.strength == 0:
			g.trail = c.trail
			g.path_pos = c.path_pos
		g.strength = maxi(g.strength + worker_strength(), 0)  # GetWorkerStrength: 1, 2 with worker_upgrade1
		g.target = 0
		g.carrying = r.id
		creep_sim._input(c, "subGatherResource")


## Simulator::AddScore(type, amount, pos, show)
func add_score(type: int, amount: int, show := false, score_pos := Vector2.ZERO) -> void:
	score += amount
	score_parts[type] += amount
	events.append(["AddScore", type, amount])
	if show:
		create_floater(str(amount), score_pos)  # the Floater is an entity; its text is the number (oracle: "5")


## CreepSimulator::ReturnAnt: an ant back home. What it carries is delivered (food and score, or the
## hive's health for a healing resource) and the ant goes back into the hive's pool (Player+0x20 + 1, which
## the destruction of the creep takes off again), with the ants attached to it.
func return_ant(c: Dictionary) -> void:
	var home := entity(c.get("home", 0))
	var carried := entity(c.get("carrying", 0))
	if not carried.is_empty():
		signal_tutorial(String(carried.kind) + "_collected")
		var rd: Dictionary = game.resources[carried.kind]
		var value := int(GameData.num(rd, "Value", 0.0))
		var sc := int(GameData.num(rd, "Score", 0.0))
		# the floater stands at the hive's position (ReturnAnt: AddScore(..., creep+0x13c's entity +0x14, ...); a
		# carrying group has no home of its own in the port, the oracle's floaters stand at the hive: 578.6, 522.3)
		var h: Dictionary = home if not home.is_empty() else hive
		var at: Vector2 = h.pos if not h.is_empty() else c.pos
		var vps := GameData.num(rd, "ValuePerSecond", 0.0)
		if String(rd.get("GivesHealth", "false")) == "true":
			# healing food (earth): no food, no score; a hurt home gets Value hit points, not past its maximum
			# (ReturnAnt 0x3d7f00: only when |hp - max| >= 0.001; below 0 would be 0)
			if not h.is_empty() and absf(F32.sub(h.hp, h.maxhp)) >= 0.0010000000474974513:
				var hp := F32.add(float(value), h.hp)
				if hp < 0.0:
					hp = 0.0
				h.hp = hp if hp <= h.maxhp else h.maxhp
		elif vps > 0.0:
			# a milk larva: the Player's food per second (+0x18) grows by ValuePerSecond, its generators (+0x1c) by
			# one (the toolbar's larva icons), and its Score is shown (AddScore type 1, always with a floater)
			food_per_second = F32.add(food_per_second, vps)
			food_generators += 1
			add_score(1, sc, true, at)
		else:
			food += value
			add_score(1 if value > 0 else 3, sc, sc > 1, at)
		carried.zombie = true
	if not home.is_empty():
		owned[c.type] = owned.get(c.type, 0) + 1
	for a in c.get("attached_creeps", []):
		var ac := entity(a)
		if not ac.is_empty():
			return_ant(ac)
	c.zombie = true


func entity(id: int) -> Dictionary:
	if id == 0:
		return {}
	if not hive.is_empty() and hive.id == id:
		return hive
	var e: Variant = creep_by_id.get(id)
	if e == null:
		e = res_by_id.get(id)
	return {} if e == null else e


## Simulator::DestroyEntity for what went into the zombie list this update: a named entity signals
## "<name>_dead"; an ant leaves the counts (Player+0x3c - 1, Player+0x20 - 1 but not below 0).
func destroy_zombies() -> void:
	for c in creeps.duplicate():
		if c.get("zombie", false):
			creeps.erase(c)
			creep_by_id.erase(c.id)
			c.alive = false
			if String(c.get("name", "")) != "":
				signal_tutorial(c.name + "_dead")
			if c.has("home"):
				out[c.type] = out.get(c.type, 0) - 1
				owned[c.type] = maxi(owned.get(c.type, 0) - 1, 0)
	for r in resources.duplicate():
		if r.get("zombie", false):
			_remove_resource(r)
	projectiles = projectiles.filter(func(p): return not p.zombie)


## TryBuyAnt's first test: the level's limit for the kind (>= 0) reached by the Player's count of it (+0x20).
func at_max(kind: String) -> bool:
	var m := int(max_owned.get(kind, -1))
	return m >= 0 and int(owned.get(kind, 0)) >= m


## Simulator::TryBuyAnt(kind)
func try_buy_ant(kind: String) -> bool:
	if at_max(kind):
		# the "game_ui_maxcount" simple banner and "menu_error" (drawing and sound side); no food taken
		events.append(["MaxCount", kind])
		return false
	var d: Dictionary = game.creeps[kind]
	var cost := int(GameData.num(d, "Cost", 0.0))
	if food < cost:
		return false
	food -= cost
	owned[kind] = owned.get(kind, 0) + 1
	if owned[kind] > 4:
		signal_tutorial(kind + "_bought")
	return true


## Simulator::GetWorkerStrength: the worker definition's Strength (def+0x70; Backbone doubles it, Upgrades.apply).
func worker_strength() -> int:
	return Upgrades.worker_strength_of(game.creeps.get("worker", {}))


## Simulator::CreateCreep
func create_creep(type: String, pos: Vector2, cname: String) -> Dictionary:
	var d: Dictionary = game.creeps[type]
	var hp := GameData.num(d, "Health", 1.0)
	var c := {
		"id": new_id(), "type": type, "def": d, "name": cname, "pos": pos, "rot": 0.0,
		"hp": hp, "maxhp": hp, "radius": GameData.num(d, "BaseRadius", 0.0),
	}
	if String(d.get("Owner", "")) == "ants" and not d.has("IsGroup"):
		# an ant (def+0x18 == 1): its home is the closest hive, and it counts as out of the hive
		c.home = hive.id if not hive.is_empty() else 0
		out[type] = out.get(type, 0) + 1
	creeps.append(c)
	creep_by_id[c.id] = c
	update_cell(c)
	creep_sim.on_creep_created(c)
	# Visualizer::EntityAdded (drawing side) picks a sprite variant from the shared randomizer.
	# One draw per creep, also with a single sprite (Next(1); oracle: the ladybug made at row 960).
	var sprites: Variant = d.get("Sprites", null)
	var n := (sprites as Array).size() if sprites is Array and (sprites as Array).size() > 0 else 1
	c.sprite = rng.next_n(n)
	return c


## Simulator::GetCreep: a living creep by id, or {}.
func get_creep(id: int, ex := false) -> Dictionary:
	# Simulator::GetCreep looks in the creep list (alive, +0xc); GetCreepEx also among the creeps made this update
	var c: Variant = creep_by_id.get(id)
	if c == null or c.get("zombie", false) or not c.get("alive", true) or (c.fresh and not ex):
		return {}
	return c


## Simulator::DisbandGroup(group) (0x38a68c): every living ant of the group (+0x104) is let go (+0xb1, +0xb2 cleared;
## "doneSubGatherResource"; no waypoint, +0x188) and the group goes into the zombie list. Its piece stays where it is;
## the piece's group (+0x70) is no longer found (GetCreep / GetEntity skip the dead), so the next ant starts a new one.
func disband_group(g: Dictionary) -> void:
	events.append(["DisbandGroup", g.id])
	for a in g.attached_creeps:
		var ac := get_creep(int(a))
		if ac.is_empty():
			continue
		ac.in_group = false
		creep_sim._input(ac, "doneSubGatherResource")
		ac.has_wp = false
	g.alive = false
	g.zombie = true
	var r := entity(int(g.get("carrying", 0)))
	if not r.is_empty() and int(r.get("group", 0)) == int(g.id):
		r.group = 0


## Simulator::HitTarget for hives and resources (creep targets: not ported yet). Attack and defence
## types are 0 for the bugs and resources ported so far and 3 for the hive, so the damage is not halved.
func hit_target(attacker: Dictionary, t: Dictionary, damage: float, adef := {}) -> void:
	if t.has("cd"):
		if t.get("alive", true):
			_hit_creep(attacker, t, damage, attacker.def if adef.is_empty() and not attacker.is_empty() else adef)
		return
	if not t.get("alive", true):
		return
	if t.has("kind") and not attacker.is_empty() and attacker.get("alive", true) and int(attacker.cd.owner) != 1:
		# anything but a gatherer biting a piece that a group carries breaks the group up instead (DisbandGroup,
		# no damage); else it is marked as seeking (+0x7c) and bites (HitTarget 0x3939a0)
		var cg := get_creep(int(t.get("group", 0)))
		if not cg.is_empty():
			disband_group(cg)
			return
		attacker.seeking = true
	if damage <= 0.0:
		return
	if t.has("kind") and attacker.has("home") and t.cat != 1:
		# an ant on a resource: a bite of a pool is a piece to carry (while the pool lasts); an artifact
		# is taken whole
		if t.cat == 2:
			attach_creep(attacker, t)
			return
		var left := F32.sub(t.hp, damage)
		if left > 0.0:
			var pr := create_resource(String(game.resources[t.kind].get("PoolResourceType", "")), attacker.pos, 0.0, "")
			events.append(["CreateResource", [pr.pos.x, pr.pos.y]])
			attach_creep(attacker, pr)
			t.hp = left
		else:
			t.zombie = true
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
		hive_warnings.append(F32.mul(damage, f))  # Toolbar::ShowHiveWarning(hp share, damage share)
	if not attacker.is_empty():
		attacker.seeking = true  # +0x7c


## Simulator::KillTarget (hive and resources only, so far): the hive's destruction ends the level.
func kill_target(attacker: Dictionary, t: Dictionary) -> void:
	events.append(["KillTarget", t.id])
	t.hp = 0.0
	if t == hive:
		t.alive = false
		hive_destroyed_update = update_count
	elif t.has("cd"):
		# a creep: the ants score its ScoreOnKill (x Creep+0x12c, 1), its body (DeathResource) is left at
		# its place and angle, its death and remains effects are entities with a random angle each
		t.killed = true  # +0x91
		t.alive = false  # (AddToZombieList: no longer found)
		var td: Dictionary = t.def
		if not attacker.is_empty() and String(attacker.def.get("Owner", "")) == "ants":
			var sc := int(F32.add(F32.mul(float(int(GameData.num(td, "ScoreOnKill", 0.0))), t.get("score_mul", 1.0)), 0.5))
			add_score(0, sc, sc > 0, t.pos)
		# DeathExplosionType (def+0xcc) when DeathExplosionDamage (def+0xd0) > 0: a projectile at its place, angle 0,
		# that goes off after 0.07 s (+0x4c), full damage (no falloff) within DeathExplosionRadius (def+0xd4) on
		# DeathExplosionDamageGroup (def+0xdc); DeathExplosionShake (def+0xd8) shakes the camera.
		var xd := GameData.num(td, "DeathExplosionDamage", 0.0)
		if xd > 0.0:
			var xm: Variant = td.get("DeathExplosionDamageGroup", null)
			var mask: int = int(xm) if (xm is int or xm is float) else CreepSim.def_i32(t.cd, 0xdc)
			var xp := create_projectile(String(td.get("DeathExplosionType", "")), {"def": td, "attacker": t.id, "target": 0,
				"aim": t.pos}, {"damage": xd, "splash": GameData.num(td, "DeathExplosionRadius", 0.0), "falloff": 0,
				"mask": mask, "floater": false}, t.pos, 0.0)
			if not xp.is_empty():
				xp.timer = 0.07000000029802322
		var xs := GameData.num(td, "DeathExplosionShake", 0.0)
		if xs > 0.0 and camera_shake < xs:
			camera_shake = xs
		var body := String(td.get("DeathResource", ""))
		if body != "" and game.resources.has(body):
			var b := create_resource(body, t.pos, t.rot, "")
			events.append(["CreateResource", [b.pos.x, b.pos.y]])
		# DeathEffect: group 2 (air), plays once, DeathEffectScale; RemainsEffect: group 0 (dirt), 90 s
		for k in ["DeathEffect", "RemainsEffect"]:
			if String(td.get(k, "")) != "":
				var a := rng.next_fp_scale(6.2831854820251465)
				if k == "DeathEffect":
					create_effect(String(td[k]), t.pos, a, 2, 0, -1.0, GameData.num(td, "DeathEffectScale", 1.0))
				else:
					create_effect(String(td[k]), t.pos, a, 0, 1, 90.0)
		t.zombie = true
	else:
		# a resource (GameObject+0x40 == 2): a "deathsplat" effect with a random angle, group 2 (KillTarget 0x37f660;
		# oracle level 3, ladybug 28 finishing pool 80 at row 2199)
		if t.has("kind"):
			create_effect("deathsplat", t.pos, rng.next_fp_scale(6.2831854820251465), 2, 0, -1.0)
		t.alive = false
		_remove_resource(t)


const DEFENSE := {"normal": 0, "armored": 1, "shell": 2, "base": 3}
const ATTACK := {"normal": 0, "acid": 1, "bomb": 2, "bite": 3}


## Simulator::HitTarget on a creep: it may evade (EvasionChance: a draw, the "game_evasion" floater and no
## damage); acid on armour, bombs on shells and bites on bases do half. The creep hears "wasAttacked", and
## "hasAttacker" when it can fight back (+0x88 = the attacker; BackupRadius > 0 calls for backup). A hit
## that does not kill shows a "fightsplat" effect (an entity, with a random angle).
func _hit_creep(attacker: Dictionary, t: Dictionary, damage: float, adef: Dictionary) -> void:
	var td: Dictionary = t.def
	var ev := GameData.num(td, "EvasionChance", 0.0)
	if ev > 0.0:
		if rng.next_fp() <= ev:
			create_floater("game_evasion", t.pos)
			damage = 0.0
	if t.get("no_damage", false):
		return  # TakesNoDamage (def+5): the bunker
	# the attack's kind is the attack profile's definition's (the shooter's, also when it is dead by now)
	var atk: int = ATTACK.get(String(adef.get("AttackType", "normal")), 0)
	var dfn: int = DEFENSE.get(String(td.get("DefenseType", "normal")), 0)
	var mult := 0.5 if (atk == dfn and atk != 0) else 1.0
	var left := F32.sub(t.hp, F32.mul(mult, damage))
	creep_sim._input(t, "wasAttacked")
	# Simulator::IsAttackable(t, attacker): it can turn on a living attacker whose group it attacks, unless it
	# ignores attackers (def+0xc) or the attacker draws no aggression (def+0xf)
	if not attacker.is_empty() and attacker.get("alive", true) and (int(t.cd.target_mask) & int(attacker.cd.group)) != 0:
		if not t.get("ignore_attackers", false) and not attacker.get("no_aggro", false):
			creep_sim._input(t, "hasAttacker")
			t.attacker = attacker.id
			if GameData.num(td, "BackupRadius", 0.0) > 0.0:
				_call_for_backup(t)
		# an attacker that is not a gatherer breaks up the group the creep carries in (+0xc0: DisbandGroup)
		if int(attacker.cd.owner) != 1:
			var cg := get_creep(int(t.get("group", 0)))
			if not cg.is_empty():
				disband_group(cg)
	if damage > 0.0:
		if left <= 0.0:
			kill_target(attacker, t)
		else:
			t.hp = left
			if int(t.cd.owner) != 2:
				create_effect("fightsplat", t.pos, rng.next_fp_scale(6.2831854820251465), 2, 0, -1.0)
			if not attacker.is_empty():
				# the attacker's SlowEffect (def+0xbc) slows it, no lower than its SlowResistance (def+0x104)
				var s := F32.sub(t.speedmul, float(attacker.get("slow_effect", 0.0)))
				t.speedmul = minf(maxf(s, float(t.get("slow_min", 0.2))), 1.0)


## CellSystem::GetCellObjects(circle, mask): the creeps, resources (group 0x20) and the hive (0x40) whose group meets
## the mask and whose centre is closer than the circle's radius plus their own, in the cell system's order (cell row,
## cell column, group bit, arrival in the cell). Creeps made this update and the dead are not in it.
func cell_objects(at: Vector2, R: float, mask: int) -> Array:
	var found: Array = []
	var near := func(o: Dictionary) -> bool:
		var dx := F32.sub(o.pos.x, at.x)
		var dy := F32.sub(o.pos.y, at.y)
		var rr := F32.add(R, float(o.get("radius", 0.0)))
		return F32.add(F32.mul(dx, dx), F32.mul(dy, dy)) < F32.mul(rr, rr)
	if (mask & 0x40) != 0 and not hive.is_empty() and hive.alive and near.call(hive):
		var hc := Vector2i(clampi(int(floorf(hive.pos.x / CELL)), 0, 4), clampi(int(floorf(hive.pos.y / CELL)), 0, 3))
		found.append([[hc.y, hc.x, 6, -1], hive])
	if (mask & 0x20) != 0:
		for r in resources:
			if r.alive and not r.get("zombie", false) and near.call(r):
				found.append([[r.cell.y, r.cell.x, 5, r.cell_seq], r])
	for c in creeps:
		if c.fresh or not c.get("alive", true) or c.get("zombie", false):
			continue
		var g := int(c.cd.group) & mask
		if g == 0 or not near.call(c):
			continue
		var bit := 0
		while g > 1 and (g & 1) == 0:
			g >>= 1
			bit += 1
		found.append([[c.cell.y, c.cell.x, bit, c.cell_seq], c])
	found.sort_custom(func(a, b): return a[0] < b[0])
	return found.map(func(e): return e[1])


## Simulator::DamageSplash (0x383f00, evidence C): everything in the circle on the mask but the attacker is hit
## (HitTarget) with GetFalloffFactor(damage, 1 - max(0, distance - 0.2 x its radius) / radius): falloff 0 = the full
## damage, 1 = scaled by the share clamped to [0, 1].
## Direct hits (0x394058..0x394110, the profile's bool, set on the ant bomber's last bomb): a creep within 6.5 of the
## centre that has never had one (Creep+0xb0) takes 3 x the damage and gets the "game_bullseye" floater (an entity)
## before the hit (oracle, level 1 frame 1803: the ladybug at 223.9 of 300 dies to one 100 bomb).
func damage_splash(profile: Dictionary, at: Vector2, R: float, damage: float, mask: int, falloff: int, direct := false) -> void:
	var attacker := get_creep(int(profile.attacker))
	for o in cell_objects(at, R, mask):
		if o.id == int(profile.attacker):
			continue
		var dx := F32.sub(o.pos.x, at.x)
		var dy := F32.sub(o.pos.y, at.y)
		var dist := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
		var e := F32.mla(dist, float(o.get("radius", 0.0)), -0.20000000298023224)
		if e < 0.0:
			e = 0.0
		var share := F32.sub(1.0, F32.div(e, R))
		var f := 0.0
		if falloff == 0:
			f = damage
		elif falloff == 1:
			f = F32.mul(damage, minf(maxf(share, 0.0), 1.0))
		if direct and dist <= 6.5 and o.has("cd") and not o.get("bullseye", false):
			o.bullseye = true
			f = F32.mul(f, 3.0)
			create_floater("game_bullseye", o.pos)
		hit_target(attacker, o, f, profile.def)


## Simulator::CreateProjectile (0x37d378) / Projectile::Projectile (0x3b5670), evidence C: an entity (it takes an id)
## at the shooter's position and the given angle, flying to the profile's aim point (+0x40) or, homing, to the
## target (+0x3c). It waits in +0x94 until the update's projectile pass is over.
func create_projectile(pname: String, profile: Dictionary, data: Dictionary, pos: Vector2, angle: float) -> Dictionary:
	if not game.projectile_defs.has(pname):
		push_warning("unknown projectile %s" % pname)
		return {}
	var p := {"id": new_id(), "pd": game.projectile_defs[pname], "pos": pos, "rot": angle,
		"profile": profile, "target": int(profile.target), "aim": profile.aim, "at": Vector2.ZERO,
		"damage": data.damage, "splash": data.splash, "falloff": data.falloff, "mask": data.mask,
		"timer": 0.0, "t50": 0.0, "t54": 0, "zombie": false, "direct": bool(data.get("floater", false))}
	new_projectiles.append(p)
	return p


## Simulator::UpdateProjectile (0x3844a0, evidence C). It flies to +0x2c: a homing one (kind 1) to its target while
## that exists, an anti-air one (kind 5) wobbles towards it (every 0.2 s Next(0, 6) picks: 0 turn left, 1 right at
## dt x 2.5 / 6, else straight at it; within 100 straight at it), the others to the aim point. It arrives when the
## step (speed x dt) reaches it (kind 5: within max(10, 1.2 x step); kind 2: when its timer +0x4c runs out); then the
## splash (DamageSplash) or a hit on the target, the camera shake, and it goes, leaving its hit effect (random angle,
## draw group 1, the definition's scale). Otherwise it moves the step and faces its way.
func _update_projectile(p: Dictionary, dt: float) -> void:
	if p.zombie:
		return
	var pd: Dictionary = p.pd
	var kind := int(pd.kind)
	var tgt := entity(int(p.target))
	if kind == 1 and not tgt.is_empty():
		p.at = tgt.pos
	elif kind == 5:
		if not tgt.is_empty():
			var vx := F32.sub(tgt.pos.x, p.pos.x)
			var vy := F32.sub(tgt.pos.y, p.pos.y)
			p.t50 = F32.sub(p.t50, dt)
			var d := F32.sqrt32(F32.mla(F32.mul(vx, vx), vy, vy))
			if p.t50 <= 0.0:
				p.t50 = 0.20000000298023224
				p.t54 = rng.next_int(0, 6)
			var lim := F32.mul(dt, 2.5)
			var turn: float
			if d < 100.0:
				p.t54 = 10
				turn = F32.smallest_angle_delta(p.rot, F32.get_angle(vx, vy))
			elif p.t54 == 0:
				turn = F32.mul(lim, -0.1666666716337204)
			elif p.t54 == 1:
				turn = F32.mul(lim, 0.1666666716337204)
			else:
				turn = F32.smallest_angle_delta(p.rot, F32.get_angle(vx, vy))
			turn = minf(maxf(turn, -lim), lim)
			var a := F32.add(turn, p.rot)
			p.at = Vector2(F32.mla(p.pos.x, d, F32.cosf(a)), F32.mla(p.pos.y, d, F32.sinf(a)))
	else:
		p.at = p.aim
	var step := F32.mul(dt, float(pd.speed))
	var vx := F32.sub(p.at.x, p.pos.x)
	var vy := F32.sub(p.at.y, p.pos.y)
	var dist := F32.sqrt32(F32.mla(F32.mul(vx, vx), vy, vy))
	var dx := 0.0
	var dy := 0.0
	if dist > 0.0:
		dx = F32.div(vx, dist)
		dy = F32.div(vy, dist)
	if dx == 0.0 and dy == 0.0:
		dx = 1.0
	var arrived := false
	match kind:
		2:
			p.timer = F32.sub(p.timer, dt)
			arrived = not (p.timer > 0.0)
		4:
			# the burner (0x3844a0 kind 4): it burns where it lies for its time (+0x4c, set by its maker); every
			# 0.4 s (+0x50, first in its first update) a splash on its circle, and the hit effect each time. No
			# hit, no shake and no cue (PlayCue is only on the arrival path; the burners' cue is empty anyway).
			# When its time is out it goes, without a last splash. Otherwise it "moves" its step (speed 0).
			p.timer = F32.sub(p.timer, dt)
			p.t50 = F32.sub(p.t50, dt)
			var fired: bool = p.t50 <= 0.0
			if fired:
				p.t50 = 0.4000000059604645
				damage_splash(p.profile, p.at, float(p.splash), float(p.damage), int(p.mask), int(p.falloff), p.direct)
			if p.timer <= 0.0:
				p.zombie = true
			else:
				p.pos = Vector2(F32.mla(p.pos.x, step, dx), F32.mla(p.pos.y, step, dy))
				p.rot = F32.get_angle(dx, dy)
			if fired and String(pd.hit_effect) != "":
				create_effect(String(pd.hit_effect), p.at, rng.next_fp_scale(6.2831854820251465), 1, 0, -1.0, float(pd.effect_scale))
			return
		5:
			arrived = dist <= maxf(10.0, F32.mul(step, 1.2000000476837158))
		_:
			arrived = step >= dist
	if not arrived:
		p.pos = Vector2(F32.mla(p.pos.x, step, dx), F32.mla(p.pos.y, step, dy))
		p.rot = F32.get_angle(dx, dy)
		return
	if float(p.splash) > 0.0:
		damage_splash(p.profile, p.at, float(p.splash), float(p.damage), int(p.mask), int(p.falloff), p.direct)
	elif not tgt.is_empty():
		hit_target(get_creep(int(p.profile.attacker)), tgt, float(p.damage), p.profile.def)
	if float(pd.shake) > 0.0 and camera_shake < float(pd.shake):
		camera_shake = float(pd.shake)
	if String(pd.cue) != "":
		projectile_cues.append(String(pd.cue))
	# the definition's follow-up (0x394954: bomber_bomb / bomber_bomb_small have their burners with the Burn upgrade,
	# Upgrades.apply): a projectile of it at the arrival point, angle 0, with the same profile: damage 4, the splash
	# radius and mask of this one, no falloff, no direct hits; it burns for 2.5 s (+0x4c)
	if String(pd.get("follow_up", "")) != "":
		var fu := create_projectile(String(pd.follow_up), p.profile,
			{"damage": 4.0, "splash": p.splash, "falloff": 0, "mask": p.mask, "floater": false}, p.at, 0.0)
		if not fu.is_empty():
			fu.timer = 2.5
	p.zombie = true
	if String(pd.hit_effect) != "":
		create_effect(String(pd.hit_effect), p.at, rng.next_fp_scale(6.2831854820251465), 1, 0, -1.0, float(pd.effect_scale))


## Simulator::CallForBackup: the creep's kind within its BackupRadius that are not busy with something they
## can attack take on its target.
func _call_for_backup(t: Dictionary) -> void:
	var R := GameData.num(t.def, "BackupRadius", 0.0)
	for o in creeps:
		if not o.get("alive", true) or o.get("zombie", false) or (int(o.cd.group) & int(t.cd.group)) == 0:
			continue
		if GameData.num(o.def, "BackupRadius", 0.0) <= 0.0:
			continue
		var dx := F32.sub(o.pos.x, t.pos.x)
		var dy := F32.sub(o.pos.y, t.pos.y)
		var rr := F32.add(R, o.radius)
		if not (F32.add(F32.mul(dx, dx), F32.mul(dy, dy)) < F32.mul(rr, rr)):
			continue
		var cur: int = o.get("target", 0)
		if not hive.is_empty() and cur == hive.id and not creep_sim._can_attack_object(t, hive):
			o.target = t.get("target", 0)
			cur = o.target
		if cur == 0:
			o.target = t.get("target", 0)


## Simulator::Input(gi): the interfaces first, then TrailSimulator::Input. True = consumed (no camera pan).
## The GameInput's points go through the camera (CustomGameInput: World::ToWorldPosition).
func input(gi: Dictionary) -> bool:
	var cgi := {"down": gi.down, "began": gi.began, "down_pos": Vector2.ZERO, "up": gi.up, "up_pos": Vector2.ZERO,
		"tap": gi.tap, "tap_pos": Vector2.ZERO, "hold": gi.hold, "hold_pos": Vector2.ZERO}
	for k in ["down", "up", "tap", "hold"]:
		if cgi[k]:
			cgi[k + "_pos"] = camera.to_world(gi[k + "_pos"])
	if all_waves_done():
		return false
	for itf in interfaces.duplicate():
		if _interface_input(itf, cgi):
			return true
	if trail_sim.input(cgi):
		return true
	if not cgi.tap:
		return false
	# a tap nothing else took orders an airstrike 10 above it (and the input counts as taken either way)
	try_order_airstrike(Vector2(cgi.tap_pos.x, F32.sub(cgi.tap_pos.y, 10.0)))
	return true


## Simulator::TryOrderAirstrike(target) (0x391cac, evidence C): when a bomber the player owns is not out
## (Player+0x3c["bomber"] < Player+0x20["bomber"]): "sent_bomber" to the tutorial, a bomber made at the hive with
## the target as its waypoint (+0x188 / +0x18c), facing the target when it is closer than 100, else a random way
## (NextFp(0, 2 pi)); a looping "bombcursor" effect at the target (draw group 2), its id in the bomber's +0x84.
func try_order_airstrike(target: Vector2) -> void:
	if hive.is_empty() or not hive.get("alive", true):
		return
	if not (out.get("bomber", 0) < owned.get("bomber", 0)):
		return
	signal_tutorial("sent_bomber")
	var c := create_creep("bomber", hive.pos, "")
	c.has_wp = true
	c.wp = target
	var vx := F32.sub(target.x, c.pos.x)
	var vy := F32.sub(target.y, c.pos.y)
	var a: float
	if F32.sqrt32(F32.mla(F32.mul(vx, vx), vy, vy)) < 100.0:
		a = F32.get_angle(vx, vy)
	else:
		a = rng.next_fp_range(0.0, 6.2831854820251465)
	c.heading = a
	c.rot = a
	var e := create_effect("bombcursor", target, 0.0, 2, 1, -1.0)
	c.cursor = e.id


## Simulator::CreateTrailMenu(pos): the TrailMenu interface and its four buttons (five entities). A button of a
## kind the toolbar has disabled is disabled (it takes a touch but does not fire).
func create_trail_menu(pos: Vector2) -> int:
	if not make_interfaces:
		return -1
	var itf := {"id": new_id(), "kind": "trail_menu", "pos": pos, "buttons": []}
	for d in UiButtons.data().get("trail_menu", []):
		var name := String(d.name)
		itf.buttons.append({"id": new_id(), "name": name, "offset": Vector2(d.offset[0], d.offset[1]),
			"points": d.points, "pressed": false, "disabled": name != "cancel" and not unit_enabled(name)})
	interfaces.append(itf)
	return itf.id


## Simulator::CreateButton for the selected trail's delete button (one entity).
func create_delete_button(trail: int, pos: Vector2) -> int:
	if not make_interfaces:
		return -1
	var d: Dictionary = UiButtons.data().get("delete_button", {})
	var itf := {"id": new_id(), "kind": "delete", "pos": pos, "trail": trail, "points": d.get("points", []),
		"scale": float(d.get("scale", 1.0)), "pressed": false}
	interfaces.append(itf)
	return itf.id


func get_interface(id: int) -> Dictionary:
	for itf in interfaces:
		if itf.id == id:
			return itf
	return {}


## Toolbar::IsDisabled(kind), inverted: the worker from the start, the other kinds once the tutorial's
## EnableUnitType trigger named them (level 0).
func unit_enabled(kind: String) -> bool:
	return not disabled_types.has(kind)


## Toolbar::SetButtonEnabled(kind, on).
func set_button_enabled(kind: String, on: bool) -> void:
	if on:
		disabled_types.erase(kind)
		enabled_types[kind] = true
	else:
		disabled_types[kind] = true
		enabled_types.erase(kind)


## Simulator::DestroyInterface.
func destroy_interface(id: int) -> void:
	for itf in interfaces:
		if itf.id == id:
			interfaces.erase(itf)
			return


## The interface's Input (TrailMenu::Input asks its buttons in order; the delete button is one Button).
func _interface_input(itf: Dictionary, cgi: Dictionary) -> bool:
	if itf.kind == "trail_menu":
		var scale := trail_sim.inv_cam_zoom()  # the menu keeps its size on screen
		for b in itf.buttons:
			var r := UiButtons.button_input(b, itf.pos + b.offset, scale, cgi)
			if r[1]:
				trail_sim.trail_menu_result(String(b.name))
			if r[0]:
				return true
		return false
	var r := UiButtons.button_input(itf, itf.pos, itf.scale, cgi)
	if r[1]:
		trail_sim.cancel_creep_trail(int(itf.trail))
	return r[0]


## A snapshot in tools/oracle/record.py's format.
func snapshot(frame: int) -> Dictionary:
	var cs: Array = []
	for c in creeps:
		cs.append([c.id, c.type, c.pos.x, c.pos.y, c.rot, c.maxhp, c.hp, c.radius])  # +0x48 max, +0x4c hp
	var res: Array = []
	for r in resources:
		res.append([r.id, r.pos.x, r.pos.y])
	return {"frame": frame, "t": snappedf(frame / 60.0, 0.0001), "creeps": cs, "draws": rng.draws, "rng": [rng.z, rng.w],
		"other": {"0x64": [[hive.id, hive.pos.x, hive.pos.y]] if hive.alive else [], "0x70": res,
			"0x94": new_projectiles.map(func(p): return [p.id, p.pos.x, p.pos.y])},
		"res": food, "score": score, "tut": tutorial.step}


## A simulator-level command from the replay's command layer (see tests/replay_play.gd).
func command(c: Array) -> void:
	match String(c[0]):
		"input":
			tutorial.input(String(c[1]))  # a signal the input layer sends (scrolled, zoomed, trail_menu_shown, ...)
		"next":
			if tutorial.next_enabled():
				tutorial.on_next_pressed()
		"ConstructTrail":
			if c[3] == null:
				trail_sim.construct_trail_from_build(String(c[1]))
				return
			var pts: Array = []
			for p in c[3]:
				pts.append(Vector2(F32.r(p[0]), F32.r(p[1])))
			trail_sim.construct_trail(String(c[1]), int(c[2]), pts)
		"TryBuyAnt":
			try_buy_ant(String(c[1]))
		"TryOrderAirstrike":
			try_order_airstrike(Vector2(F32.r(c[1]), F32.r(c[2])))
		"CancelBuildTrail":
			trail_sim.cancel_build_trail(-1.0 if c.size() < 2 or c[1] == null else float(c[1]))
		"CancelCreepTrail":
			trail_sim.cancel_creep_trail(int(c[1]))
		"ClearSelectedTrail":
			trail_sim.clear_selected_trail()
		"SelectTrail":
			trail_sim.select_trail(int(c[2]))  # the trail menu's buttons' ids come as "ids"
		"ids":
			for i in int(c[1]):
				new_id()  # entities of the interface (trail menu buttons, markers) take ids too
		_:
			push_warning("command not ported: %s" % str(c))
