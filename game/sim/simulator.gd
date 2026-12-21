## The fixed-step game simulation (imf::Simulator and the systems it drives), kept apart from drawing.
## One call of update() is one imf::Simulator::Update; the original runs one per frame at 60 fps.
##
## Port status (see docs/PLAN.md): spawn schedule, spawn timing, entity ids, hive and resources follow the
## original; creep behaviour is being ported (CreepSimulator), player ants and trails are not yet.
##
## The hot part of the update (the hive's ants, the creeps, the creep trails' retraction, resources, effects and
## projectiles) runs in C++ (SimCore, native/src/sim_*.cpp; native/SIM_API.md). It owns the entities; the
## Dictionaries in creeps, resources, effects, floaters, projectiles and hive are its mirrors, kept up to date after
## each of its calls, with the same keys as before.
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
## The native simulation (native/SIM_API.md); the scalars below that it changes during an update live in it.
var core := SimCore.new()
## imf::Entity's global id counter. Ids 0-3 are taken before the level (by the menus); a level
## started from the main menu after boot begins at 4 (evidence B).
var next_id: int:
	get: return core.next_id
	set(v): core.next_id = v

var hive: Dictionary = {}
var resources: Array = []  # Simulator+0x70
var hive_destroyed_update: int:
	get: return core.hive_destroyed_update
	set(v): core.hive_destroyed_update = v
const HIVE_REMOVED_UPDATES := 0  # the hive goes into the zombie list and is removed (DestroyEntity) in the update it dies
## Camera+0x38. The camera belongs to the drawing side, but its shake draws from the shared randomizer
## (two NextFp(-shake, shake) per frame while shaking), so the simulation must model it.
var camera_shake: float:
	get: return core.camera_shake
	set(v): core.camera_shake = v
var current_dt: float:
	get: return core.current_dt
	set(v): core.current_dt = v
var frame_time := 0.0  # the World's frame time (the drawing's clocks run on it)
var creeps: Array = []  # Simulator+0x58
## The creeps and the resources by id (kept with the two lists: an id is never used twice, so a lookup here finds what
## the walk over the list found, without the walk).
var creep_by_id: Dictionary = {}
var res_by_id: Dictionary = {}
## Drawing-side entities the simulation makes but never reads (their ids and random draws are the simulation's):
## effect objects (Simulator+0x7c: fight clouds, death drops, splat marks) and floaters (score numbers).
var effects: Array = []
var _tutorial_effect_on := false  # Simulator+0xc4 holds the tutorial's ShowEffect effect (kept in the core)
var floaters: Array = []
## Projectiles (Simulator+0x88); the ones made during an update wait in +0x94 and join after the update's
## projectile pass, so they first move in the next update.
var projectiles: Array = []
var new_projectiles: Array = []
## Set once this update's resource pass is over: a body made after it (by a projectile) has already been drawn
## once when the next update's pass looks at it.
var resources_done: bool:
	get: return core.resources_done
	set(v): core.resources_done = v
## The cues of the projectiles that arrived in this update (ProjectileDefinition+0x14, AudioHandler::PlayCue in
## UpdateProjectile), for the sound side (game/audio/level_sounds.gd); the simulation never reads it.
var projectile_cues: Array = []
var trails: Array = []
## Machine instructions reached that are not ported yet (warned once each).
var missing_instructions: Dictionary = {}
var trail_sim: TrailSim
var tutorial := Tutorial.new()
## imf::Player: food (+0x00) and score.
var food: int:
	get: return core.food
	set(v): core.food = v
var max_owned := {}  # Level+0xc0: kind -> the most the player may own, -1 = any
## The milk larvae brought home: Player+0x18 (food per second, a float) and +0x1c (how many: the toolbar's larva
## icons); Simulator+0xfc gathers the frame time, and every whole second adds int(food per second + 0.5) to the food.
var food_per_second: float:
	get: return core.food_per_second
	set(v): core.food_per_second = v
var food_generators: int:
	get: return core.food_generators
	set(v): core.food_generators = v
var food_clock := 0.0
## Frames on which the larvae's food came (Toolbar::ResourceGeneratorTick: the icons flash), for the drawing.
var generator_ticks := 0
var score: int:
	get: return core.score
	set(v): core.score = v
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
	trail_sim = TrailSim.new(self)


func new_id() -> int:
	return core.new_id()


## Level load: the spawn schedule is rolled here, then the hive is built.
func load_level() -> void:
	spawns.build(level, rng)
	food = int(level.start_resources)
	# the core reads the definitions now (after Upgrades.apply) and shares these lists and maps with this object
	core.setup(self, level, game, rng, {"creeps": creeps, "resources": resources, "effects": effects,
		"floaters": floaters, "projectiles": projectiles, "new_projectiles": new_projectiles, "events": events,
		"hive_warnings": hive_warnings, "projectile_cues": projectile_cues, "score_parts": score_parts,
		"creep_by_id": creep_by_id, "res_by_id": res_by_id, "owned": owned, "out": out,
		"missing_instructions": missing_instructions}, signal_tutorial)
	# Hive fields as the oracle shows them for level 11: radius 60, 1500 hp, GameObjectType 1, goal 0
	# (its index in the path finder's goals); "trails": Hive+0x9c kind -> CreepTrail ids (TrailSim keeps it)
	hive = core.create_hive(level.markers.get(level.hive_marker, Vector2.ZERO))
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
	var freeze := tutorial.has_flag("FreezeSpawnSystem")
	if update_count == 0 or not freeze:
		_update_spawn_system(dt)
	# the hive's ants, CreepSimulator::Update, TrailSimulator::Update's creep-trail part (native)
	core.update_a(dt, update_count, freeze)
	trail_sim.update(dt)
	# the resources, the effects, the projectiles (native)
	core.update_b(dt)
	_update_tutorial_effects()
	core.destroy_zombies()
	# Simulator::DestroyEntity(hive) -> TrailSimulator::OnHiveRemoved: the build trail waiting at the hive is
	# cancelled (oracle, level 11: its handle is drawn up to frame 4536 and not from 4537, the update the hive dies in)
	if hive_destroyed_update >= 0 and update_count == hive_destroyed_update + HIVE_REMOVED_UPDATES:
		trail_sim.cancel_build_trail()
	trail_sim.post_update()
	if waves_done:
		signal_tutorial("wavesDone")
		won = true
	update_count += 1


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
		if _tutorial_effect_on:
			core.update_tutorial_effects(false, "", Vector2.ZERO)
			_tutorial_effect_on = false
	elif not _tutorial_effect_on:
		core.update_tutorial_effects(true, String(fl.data.get("Effect", "")),
			flag_position(level, String(fl.data.get("Position", ""))))
		_tutorial_effect_on = true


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
	return core.create_effect(name, pos, rot, group, behavior, time, scale)


## Simulator::CreateFloater(text key or number, position): a rising text (drawing only).
## Floater: +0x2c scale (2 from AddScore's), +0x30 / +0x34 time left / total (1.5 s).
func create_floater(text: String, pos: Vector2, scale := 2.0) -> void:
	core.create_floater(text, pos, scale)


func all_waves_done() -> bool:
	if spawns.waves.is_empty():
		return false
	return F32.sub(spawns.waves[-1].end, spawns.time) <= 0.0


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
		# a resource turned a whole number of radians (float(Next(0, 6)), UpdateSpawnSystem, evidence C), or a creep;
		# a bunker creep (CreepDefinition+0x8 = 3) gets a "bunker" (DoNothing) made under it, linked both ways
		# (oracle level 5: spitterbug_bunker 6 and bunker 7 at the same point)
		core.spawn_entry(bool(e.res), String(e.type), float(e.x), float(e.y), String(e.name))
		SpawnSystem.heap_pop(spawns.due)


## Simulator::CreateResource
func create_resource(type: String, pos: Vector2, rot: float, rname: String) -> Dictionary:
	return core.create_resource(type, pos, rot, rname)


func signal_tutorial(s: String) -> void:
	events.append(["Signal", s])
	tutorial.signal_event(s)


func entity(id: int) -> Dictionary:
	if id == 0:
		return {}
	if not hive.is_empty() and hive.id == id:
		return hive
	var e: Variant = creep_by_id.get(id)
	if e == null:
		e = res_by_id.get(id)
	return {} if e == null else e


## Simulator::DestroyEntity for what went into the zombie list this update (native).
func destroy_zombies() -> void:
	core.destroy_zombies()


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
	return core.create_creep(type, pos, cname)


## Simulator::GetCreep: a living creep by id, or {}.
func get_creep(id: int, ex := false) -> Dictionary:
	# Simulator::GetCreep looks in the creep list (alive, +0xc); GetCreepEx also among the creeps made this update
	var c: Variant = creep_by_id.get(id)
	if c == null or c.get("zombie", false) or not c.get("alive", true) or (c.fresh and not ex):
		return {}
	return c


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


## Simulator::TryOrderAirstrike(target) (0x391cac, evidence C; native): when a bomber the player owns is not out,
## "sent_bomber", a bomber from the hive to the target and its "bombcursor" effect.
func try_order_airstrike(target: Vector2) -> void:
	core.try_order_airstrike(target)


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
