## imf::CreepSimulator: creep behaviour and movement (evidence C from the machine code, compared frame by
## frame with the oracle; see tests/replay.gd and tools/diff_oracle.py).
##
## The original drives each creep with a behaviour machine (BehaviorMachine): named states whose
## instruction functions run once per update, and string events ("foundHive", "movebeat", ...) that
## switch states. An instruction returns 1 to have the machine run the (new) current state again in the
## same update, 0 to stop. The machines are assembled in CreepSimulator's constructor (tools/machines.py
## lists it); only the states that level 11's creeps use are ported so far.
class_name CreepSim
extends RefCounted

const FAR := 1000.0  # how far ahead the steering functions place their target point
const TWO_PI := F32.TWO_PI
const PI_F := F32.PI_F
## Read-only stand-ins for "none" in lookups (a `{}` or `[]` default would be made anew on every call).
const _NO_DICT := {}
const _NO_ARR := []

var sim: Simulator
var pf: PathFinder
## The creeps that may push others (group & 0x15), in the creep list's order, gathered at the start of update() and
## joined by the creeps made during it (on_creep_created), as sim.creeps would be walked.
var _pushers: Array[Dictionary] = []
var _in_update := false
var _ppos := PackedVector2Array()  # their positions, kept by _set_position
var _prad := PackedFloat64Array()  # their radii
var _pmax_rad := 0.0  # the largest of them
var _fired := false  # an input was taken in this _machine_update
## Float32 rounding written out in the hot paths: `_f[0] = a op b` then reading `_f[0]` is F32.op(a, b), operation by
## operation, without the cost of a call.
var _f := PackedFloat32Array([0.0])
static var _sf := PackedFloat32Array([0.0])


func _init(simulator: Simulator) -> void:
	sim = simulator


func _add_pusher(c: Dictionary) -> void:
	if (int(c.cd.group) & 0x15) != 0:
		c._pi = _pushers.size()
		_pushers.append(c)
		_ppos.append(c.pos)
		_prad.append(c.radius)
		_pmax_rad = maxf(_pmax_rad, c.radius)

	else:
		c._pi = -1


## Creep fields named after the original's offsets (Creep, +0x..).
func on_creep_created(c: Dictionary) -> void:
	var d: Dictionary = c.def
	c.merge({
		"heading": 0.0,  # +0x30 the direction it moves in; the sprite turns towards it (+0x1c rot)
		"target": 0,  # +0x78 attack target id
		"beat": 0.0, "statebeat": 0.0, "movebeat": 0.0,  # +0x60 +0x98 +0x94
		"cool68": 0.0, "cool70": 0.0, "cool6c": 0.0,  # +0x6c: warm-up so far
		"warmup": GameData.num(d, "AttackWarmupTime", 0.0),  # def+0x9c
		"inside": false,  # +0xa4 has entered the playable area
		"angvel": 0.0,  # +0xac turning speed of a flyer (FlyLeft / FlyRight / UpdateFlyingMovement)
		"speedmul": 1.0,  # +0x130
		"move_speed": GameData.num(d, "MoveSpeed", 0.0),  # def+0x7c
		"turn_speed": GameData.num(d, "MoveRotationSpeed", 0.4),  # def+0x80 (TurnLeft/TurnRight; 0.4 when not given, read in the oracle)
		"rot_speed": GameData.num(d, "RotationSpeed", 3.0),  # def+0x84
		# def+0x88, used when more than 45 degrees off; RotationSpeed x 2.2 when not given (3 -> 6.6 for the
		# bugs of level 11, 5 -> 11 for the worker in level 0's oracle)
		"rot_speed_fast": GameData.num(d, "RotationSpeedFast", F32.mul(GameData.num(d, "RotationSpeed", 3.0), 2.200000047683716)),
		"attack_radius": GameData.num(d, "AttackRadius", 0.0),  # def+0x90
		"attack_damage": GameData.num(d, "AttackDamage", 0.0),  # def+0x94
		"attack_delay": GameData.num(d, "AttackDelayTime", 0.5),  # def+0x98 (firebeetle: 0.5 read in the oracle)
		"resource_damage": GameData.num(d, "ResourceDamage", 0.0),  # def+0xb0
		"inaccuracy": GameData.num(d, "AttackInaccuracy", 0.0),  # def+0xb4
		"mass": GameData.num(d, "Mass", 0.0),  # def+0x6c
		"machine": String(d.get("AIMachine", "")),
		"state": "",
		# the animation state (Creep+0x148 machine, its label +0x164) and speed (+0x134): drawing only
		"anim": "idle", "anim_speed": 1.0,
		"fresh": true,
		"seeking": false,
		# trail walkers (ants): +0x8c trail id, +0x90 on the way out, +0x64 how far along the trail's side
		# path, +0x188/+0x18c the waypoint it walks to, +0x80 the resource it carries
		"trail": 0, "on_path": false, "path_pos": 0.0, "has_wp": false, "wp": Vector2.ZERO, "carrying": 0,
		"resume_skip": false,  # +0x92
		# the ant bomber's run (BombRun): +0x20 a value kept between 1 and 13 (Entity+0x20, 0 at first), +0xa8 its
		# speed, +0xac its turn rate, +0x9c the bombs dropped, +0x84 its bombcursor effect's id
		"f20": 0.0, "fly_speed": 0.0, "fly_turn": 0.0, "bombs": 0, "cursor": 0,
		# carrying in groups: a worker_group's ants (+0x104), how many it needs (+0xb8, the resource's
		# Weight) and has (+0xbc); an ant's group (+0xc0) and whether it is in one (+0xb1)
		"attached_creeps": [], "weight": 0, "strength": 0, "group": 0, "in_group": false,
		# CreepDefinition+0x11, AvoidHive (default true): hives push the creep away; ants have it off
		"pushed_by_hives": String(d.get("AvoidHive", "true")) != "false",
		"cd": sim.game.creep_defs.get(c.type, {"owner": 0, "group": 0, "target_mask": 0, "preferred": [], "search_radius": 0.0}),
	})
	# the behaviour machine: pending inputs and each (sub-)machine's current state by path (see _machine_update)
	if _in_update:
		_add_pusher(c)
	c.pending = {}
	c.mstate = {}
	c.settled = false  # see _run
	c.vstate = ""
	c.state = ""
	c.score_mul = 1.0  # Creep+0x12c: ScoreOnKill is multiplied by it (0 for a termite hive's creeps)
	# fights, from the loaded definition (data/creep_defs.json "raw"; the XML value where an upgrade can change it)
	var cd: Dictionary = c.cd
	c.no_damage = def_u8(cd, 0x5) != 0  # TakesNoDamage (the bunker)
	c.ignore_attackers = def_u8(cd, 0xc) != 0  # IgnoreAttackers
	c.hold_in_range = def_u8(cd, 0xd) != 0  # ranged: stands still once in range (CreepSimulator::Attack)
	c.indirect = def_u8(cd, 0xe) != 0  # IndirectionalAttack: needs not face its target
	c.no_aggro = def_u8(cd, 0xf) != 0  # NoAggro: its victims do not turn on it
	c.attack_kind = def_i32(cd, 0x14)  # 2: fires a projectile (Projectile), else hits at once
	c.damage_mask = def_i32(cd, 0x24)  # DamageGroup: what its splash hurts
	c.angle_segments = GameData.num(d, "AttackAngleSegments", def_f32(cd, 0xf0, 8.0))  # def+0xf0
	c.ammo_max = int(GameData.num(d, "Ammo", 0.0))  # def+0xa8
	c.ammo = c.ammo_max  # Creep+0x74
	c.reload = GameData.num(d, "ReloadTime", 0.0)  # def+0xac, into +0x70 when the ammunition runs out
	c.splash = GameData.num(d, "DamageSplashRadius", 0.0)  # def+0xf8
	c.projectile = String(d.get("Projectile", ""))  # def+0xf4
	c.slow_effect = GameData.num(d, "SlowEffect", 0.0)  # def+0xbc (spitter upgrade Goo)
	c.slow_min = def_f32(cd, 0x104, 0.2)  # SlowResistance: Creep+0x130 goes no lower
	if c.machine == "HiveSpawner":
		# Creep+0x110: one entry per SpawnObject of the definition (0x30 bytes: type, Count min|max, MaxCount,
		# SpawnInterval, StartTime, EndTime (-1), the countdown and the time so far, the ids it made). Read in the oracle
		# (level 22, termite_hive_easy): countdown and time start at 0.
		c.spawn_defs = []
		var sd: Variant = d.get("SpawnDefinitions", [])
		for so in (sd if sd is Array else []):
			if not so is Dictionary:
				continue
			var cnt := String(so.get("Count", "1")).split("|")
			c.spawn_defs.append({"type": String(so.get("Type", "")), "min": int(cnt[0]), "max": int(cnt[-1]),
				"max_alive": int(so.get("MaxCount", "1")), "interval": F32.r(float(so.get("SpawnInterval", "0"))),
				"start": F32.r(float(so.get("StartTime", "-1"))), "end": F32.r(float(so.get("EndTime", "-1"))),
				"timer": 0.0, "time": 0.0, "ids": []})
	if c.machine == "TerritorialCreep":
		# Creep+0x140/+0x144: the territory's centre is where it was made; CreepDefinition+0x64 its radius
		# (TerritoryRadius). Oracle level 9, spitterbug_guard 6: RandomTerritoryDirector from its first update.
		c.territory = Vector2(c.pos)
		c.territory_r = GameData.num(d, "TerritoryRadius", 0.0)


## The loaded CreepDefinition's bytes (data/creep_defs.json "raw", tools/oracle/export_creep_defs.py).
static func def_u8(cd: Dictionary, off: int) -> int:
	var raw: Array = cd.get("raw", [])
	return int(raw[off]) if off < raw.size() else 0


static func _def_bytes(cd: Dictionary, off: int) -> PackedByteArray:
	var raw: Array = cd.get("raw", [])
	var b := PackedByteArray()
	if off + 4 <= raw.size():
		for i in 4:
			b.append(int(raw[off + i]))
	return b


static func def_i32(cd: Dictionary, off: int) -> int:
	var b := _def_bytes(cd, off)
	return b.decode_s32(0) if b.size() == 4 else 0


static func def_f32(cd: Dictionary, off: int, fallback := 0.0) -> float:
	var b := _def_bytes(cd, off)
	return b.decode_float(0) if b.size() == 4 else fallback


func update(dt: float) -> void:
	if pf == null:
		pf = PathFinder.new(sim.level.geo.get("pathfinder_tree", {}))
	# The spawn pass runs first; a creep made in it is skipped by the AI this update (oracle: creep 10 is
	# made in the update that recording row 384 follows, still stands on its spawn point there, and already
	# pushes creep 9 in that same update).
	_pushers.clear()
	_ppos.clear()
	_prad.clear()
	_pmax_rad = 0.0
	for c in sim.creeps:
		_add_pusher(c)
	_in_update = true
	for c in sim.creeps:
		# UpdateCreeps skips the dead (+0xc cleared by AddToZombieList): one killed earlier in this pass does nothing
		# more (oracle level 17: foodbug 24 killed by termite_guard 12 at frame 3147)
		if c.fresh or not c.get("alive", true):
			continue
		_timers(c, dt)
		_run(c, dt)
		if c.mass != 0.0 and not c.in_group:
			var push := _find_creep_pushing_creep(c)
			if push.x != 0.0 or push.y != 0.0:
				_set_position(c, Vector2(F32.mla(c.pos.x, dt, push.x), F32.mla(c.pos.y, dt, push.y)))
		sim.update_cell(c)
		for a in c.attached_creeps:
			var sc := _entity(a)
			if not sc.is_empty():
				sim.update_cell(sc)
	# A carried piece takes its group's position only after every creep has moved (GameObject::SetPosition
	# does not move it): an ant walking to a carried piece during the update sees it where it was at the
	# start (oracle row 7378, worker 714 and group 713).
	if true:
		for c in sim.creeps:
			# (Simulator::UpdateResource finds the group by GetEntity, which skips a dead one: a disbanded group's
			# piece stays)
			if c.carrying != 0 and c.def.has("IsGroup") and c.get("alive", true):
				var r := _entity(c.carrying)
				if not r.is_empty():
					_set_position(r, c.pos)
					sim.update_cell(r)
	for c in sim.creeps:
		c.fresh = false
	_in_update = false


## The start of CreepSimulator::UpdateCreeps for one creep.
func _timers(c: Dictionary, dt: float) -> void:
	_f[0] = dt + c.beat
	var beat := _f[0]
	if beat > 0.25:
		c.beat = 0.0
		_input(c, "heartbeat")
	else:
		c.beat = beat
	var sb: float = c.statebeat
	if sb > 0.0:
		_f[0] = sb - dt
		sb = _f[0]
		if sb <= 0.0:
			c.statebeat = 0.0
			_input(c, "statebeat")
		else:
			c.statebeat = sb
	var mb: float = c.movebeat
	if mb > 0.0:
		_f[0] = mb - dt
		mb = _f[0]
		if mb <= 0.0:
			c.movebeat = 0.0
			_input(c, "movebeat")
		else:
			c.movebeat = mb
	var cool: float = c.cool68
	if cool > 0.0:
		_f[0] = cool - dt
		c.cool68 = maxf(_f[0], 0.0)
	cool = c.cool70
	if cool > 0.0:
		_f[0] = cool - dt
		c.cool70 = maxf(_f[0], 0.0)
	# a slowed creep (+0x130 < 1, Goo) recovers by (0.15 / speed + 0.25) x dt each frame (1 x dt at 0 or below);
	# nothing caps it at 1, so the last step may pass it (UpdateCreeps 0x3ddab0)
	if c.speedmul < 1.0:
		var inc := 1.0
		if 0.0 < c.speedmul:
			inc = F32.add(F32.div(0.15000000596046448, c.speedmul), 0.25)
		c.speedmul = F32.add(c.speedmul, F32.mul(inc, dt))
	# a gatherer (def+8 = 1) re-arms its statebeat at 0.25 s whenever it has run out
	if int(c.cd.owner) == 1 and c.statebeat == 0.0:
		c.statebeat = 0.25


# --- the behaviour machines ---------------------------------------------------------------------------------
#
# imf::BehaviorMachine, as the original runs it (evidence C from BehaviorMachine::Input / TakeInput / Update / SetState,
# the graphs evidence B: data/machines.json, dumped from CreepSimulator's constructor by tools/oracle/dump_machines.py).
# - Input(event) puts the event into the creep's top machine's set of pending inputs (a set: a second heartbeat while one
#   is pending changes nothing). Events no state takes stay pending until a state that has a way for them is reached
#   (oracle level 3, ladybug 28 at row 2201: heartbeats taken in Attack wait, and send it from MoveTarget on to
#   FindResource at once).
# - Update(): while any input is pending (TreeHasInput: this machine's set or an outer one's), the current state's ways are
#   tried in their hash order; every way whose input is pending takes it (TakeInput, from the innermost set outwards) and
#   sets the state (SetState; a later way of the same old state may fire too). When no way fires (or the state has none),
#   the state's own Update runs: for a sub-machine state that is the sub-machine's Update. With nothing pending it returns
#   at once. A sub-machine keeps its state while the machine is elsewhere (SetState does not reset it).
# - CreepSimulator::UpdateCreeps: Update(), then the instruction named by the innermost current state (GetVirtualState)
#   runs; an instruction returning 1 repeats both, at most 9 instructions per creep and update.

func _machine_def(name: String) -> Dictionary:
	return sim.game.machines.get(name, _NO_DICT)


func _input(c: Dictionary, ev: String) -> void:
	if sim.rng.trace != null:
		sim.rng.trace.append([c.id, "in", ev])
	c.pending[ev] = true
	c.settled = false


## BehaviorMachine::Update for the machine at `path` (the creep's machine name, then the sub-machine states down to it).
func _machine_update(c: Dictionary, path: String, m: Dictionary) -> void:
	var cur: Dictionary = c.mstate
	while not (c.pending as Dictionary).is_empty():
		var st: String = cur.get(path, m.start)
		var sd: Dictionary = m.states.get(st, _NO_DICT)
		var ways: Array = sd.get("order", _NO_ARR)
		var fired := false
		for w in ways:
			if c.pending.has(w[0]):
				c.pending.erase(w[0])
				cur[path] = w[1]
				fired = true
				_fired = true
		if not fired:
			if sd.get("kind", "") == "machine":
				_machine_update(c, path + "/" + st, _machine_def(st))
			return


## BehaviorMachine::GetVirtualState: the innermost current state's name.
func virtual_state(c: Dictionary) -> String:
	var path: String = c.machine
	var m := _machine_def(path)
	if m.is_empty():
		return ""
	var st: String = c.mstate.get(path, m.start)
	while true:
		var sd: Dictionary = m.states.get(st, _NO_DICT)
		if sd.get("kind", "") != "machine":
			return st
		path = path + "/" + st
		m = _machine_def(st)
		st = c.mstate.get(path, m.start)
	return st


func _run(c: Dictionary, dt: float) -> void:
	var m := _machine_def(c.machine)
	if m.is_empty():
		return
	for i in 9:
		# (an Update that took no input leaves nothing that another would take, until an input comes: settled; and the
		# innermost state changes only when an input is taken: vstate keeps it)
		if not c.settled:
			_fired = false
			_machine_update(c, c.machine, m)
			c.settled = true
			if _fired or c.vstate == "":
				c.vstate = virtual_state(c)
		var s: String = c.vstate
		c.state = s
		if sim.rng.trace != null:
			sim.rng.trace.append([c.id, "fn", s])
		var r := 0
		# (the most frequent first: a match tries its patterns in turn; the names are all different)
		match s:
			"FollowPath": r = _follow_path(c, dt)
			"MoveTarget": r = _move_target(c, dt)
			"TurnLeft": r = _turn(c, dt, -1.0)
			"TurnRight": r = _turn(c, dt, 1.0)
			"Attack": r = _attack(c, dt)
			"SubGatherResource": r = _sub_gather_resource(c)
			"WobblyDirector": r = _wobbly_director(c, dt)
			"FlyHome": r = _fly_home(c, dt)
			"FlyBomb": r = _fly_bomb(c, dt)
			"GatherResource": r = _gather_resource(c, dt)
			"FindResource": r = _find_resource(c, c.home != 0 if c.has("home") else false)
			"FindClosestHive": r = _find_closest_hive(c)
			"FindClosestResource": r = _find_closest_resource(c)
			"RandomDirector": r = _random_director(c)
			"FindAttacker": r = _find_attacker(c)
			"FindEnemyToFleeFrom": r = _find_enemy_to_flee_from(c)
			"Flee": r = _flee(c)
			"FindPreferredEnemy": r = _find_preferred_enemy(c)
			# CreepSimulator::FindNewPreferredEnemy (0x3c8690): the same search, its own events
			"FindNewPreferredEnemy": r = _find_preferred_enemy(c, null, -1.0, "foundNewEnemy", "notFoundNewEnemy")
			"FindPreferredEnemyInTerritory": r = _find_preferred_enemy(c, c.territory, c.territory_r)
			"RandomTerritoryDirector": r = _random_territory_director(c, dt)
			"HoldTerritory": r = _hold_territory(c, dt)
			"Idle": r = _idle(c)
			"SpawnCreeps": r = _spawn_creeps(c, dt)
			"StraightenDirector": r = _straighten_director(c, dt)
			"MoveForwardTarget": r = _move_forward_target(c, dt)
			"AttackedSwitchToCreep": r = _attacked_switch_to_creep(c)
			"ShieldAttack": r = _shield_attack(c)
			"ShieldDone": r = _shield_done(c)
			"Suicide": r = _suicide(c)
			"FaceTarget": r = _face_target(c, dt)
			"AttackSimultaneous": r = _attack_simultaneous(c, dt)
			"FlyWobblyDirector": r = _fly_wobbly_director(c)
			"FlyLeft": r = _fly_turn(c, dt, -1.0)
			"FlyRight": r = _fly_turn(c, dt, 1.0)
			"FlyTarget": r = _fly_target(c, dt)
			"FlyAttack": r = _fly_attack(c, dt)
			_:
				if not sim.missing_instructions.has(s):
					sim.missing_instructions[s] = true
					push_warning("CreepSim: instruction %s not ported (%s)" % [s, c.type])
				r = 0
		if r == 0 or not c.get("alive", true):
			return


# --- instructions -------------------------------------------------------------------------------------------

func _hive_for(_x: float, _y: float) -> Dictionary:
	return sim.hive if not sim.hive.is_empty() and sim.hive.get("alive", true) else {}


func _find_closest_hive(c: Dictionary) -> int:
	var h := _hive_for(c.pos.x, c.pos.y)
	if not h.is_empty():
		c.target = h.id  # SetAttackTarget
		_input(c, "foundHive")
	else:
		_input(c, "notFoundHive")
	return 1


## CreepSimulator::FindClosestResource (Simulator::FindClosestResource: the nearest living pool that no
## creep holds, strictly closer than any before it in the resource list).
func _find_closest_resource(c: Dictionary) -> int:
	var best := {}
	var bd := 3.4028234663852886e+38
	var cp: Vector2 = c.pos
	for r in sim.resources:
		if r.attached != 0 or r.cat != 0 or not r.alive:
			continue
		var rp: Vector2 = r.pos
		_f[0] = rp.x - cp.x
		var dx := _f[0]
		_f[0] = rp.y - cp.y
		var dy := _f[0]
		_f[0] = dx * dx
		var dxx := _f[0]
		_f[0] = dy * dy
		_f[0] = dxx + _f[0]
		_f[0] = sqrt(_f[0])
		var d := _f[0]
		if d < bd:
			best = r
			bd = d
	if best.is_empty():
		c.seeking = false  # +0x7c
		_input(c, "notFoundResource")
	else:
		c.target = best.id
		_input(c, "foundResource")
	return 1


## CreepSimulator::FindResource: a resource within BaseRadius + 60 (Simulator::FindResource over the cell
## grid; with one candidate the grid order does not matter).
func _find_resource(c: Dictionary, ant := false) -> int:
	var reach := F32.add(c.radius, 60.0)
	var found := {}
	# not while carrying, going home with a piece or in a group
	var free: bool = c.carrying == 0 and not c.resume_skip and not c.in_group
	# Simulator::FindResource walks CellSystem::GetCellObjects(circle, 0x20): resources in cell order
	# (row, column, arrival in the cell), not creation order (oracle row 7242, worker 699)
	# (the first in that order that passes = the one with the smallest cell_key among those that pass: the keys are
	# all different, so no sort is needed)
	var best_key := -1
	for r in (sim.resources if free else _NO_ARR):
		if not r.alive or r.cat == 1:
			continue
		var key := cell_key(r)
		if best_key >= 0 and key > best_key:
			continue
		if r.cat == 2 and not ant and GameData.num(sim.game.resources[r.kind], "Value", 0.0) < 1.0:
			continue  # bugs skip artifacts (the bool argument: definition type != 1)
		var rp: Vector2 = r.pos
		var cp: Vector2 = c.pos
		_f[0] = rp.x - cp.x
		var dx := _f[0]
		_f[0] = rp.y - cp.y
		var dy := _f[0]
		_f[0] = dx * dx
		var dxx := _f[0]
		_f[0] = dy * dy
		_f[0] = dxx + _f[0]
		var d2 := _f[0]
		_f[0] = reach * reach
		if not (d2 < _f[0]):
			continue
		var g := _entity(r.get("group", 0))
		if not g.is_empty() and int(GameData.num(sim.game.resources[r.kind], "Weight", 0.0)) <= g.strength:
			continue  # already carried by enough ants
		found = r
		best_key = key
	if found.is_empty():
		c.seeking = false
		_input(c, "notFoundResource")
	else:
		# healing food (ResourceDefinition+0x34, GivesHealth: earth) is never taken by bugs, and by an ant only while
		# its home is hurt (|hp - max| >= 0.001); an ant without a home does nothing (CreepSimulator::FindResource
		# 0x3d8a40). Neither answer clears +0x7c (only the not-found one below does).
		var heals := String(sim.game.resources[found.kind].get("GivesHealth", "false")) == "true"
		if not ant:
			if heals:
				_input(c, "notFoundResource")
				return 1
		else:
			var home := _entity(c.get("home", 0))
			if home.is_empty():
				return 1
			if heals and absf(F32.sub(home.hp, home.maxhp)) < 0.0010000000474974513:
				_input(c, "notFoundResource")
				return 1
		c.target = found.id
		c.cool6c = 0.0  # SetAttackTarget
		c.has_wp = false
		_input(c, "foundResource")
	return 1


## The cell system's visiting order as one number: cell row, cell column, then when the object came into the cell
## (cell_seq: a counter shared by every object, so no two keys are the same).
static func cell_key(o: Dictionary) -> int:
	var cell: Vector2i = o.cell
	return ((cell.y * 8 + cell.x) << 40) | int(o.cell_seq)


## CreepSimulator::FindEnemyToFleeFrom -> Simulator::FindCreepToFleeFrom: a worker turns home from any
## living enemy creep within its EnemySearchRadius; with "worker_upgrade2" (Courage) only from Scary ones
## (def+0x10). First in the cell system's order.
func _find_enemy_to_flee_from(c: Dictionary) -> int:
	var R: float = c.cd.search_radius
	var mask := int(c.cd.target_mask)
	# the flag FindCreepToFleeFrom gets: any enemy, unless a gatherer (def+8 == 1) has the Courage upgrade
	var any := int(c.cd.owner) != 1 or not "worker_upgrade2" in sim.game.upgrades
	# (the first in the cell order = the smallest cell_key; the keys are all different)
	var first := {}
	var first_key := -1
	var cp: Vector2 = c.pos
	for o in sim.creeps:
		if (int(o.cd.group) & mask) == 0 or is_same(o, c) or o.fresh or not o.get("alive", true) or o.get("zombie", false):
			continue
		if not any and String(o.def.get("Scary", "false")) != "true":
			continue
		var op: Vector2 = o.pos
		_f[0] = op.x - cp.x
		var dx := _f[0]
		_f[0] = op.y - cp.y
		var dy := _f[0]
		_f[0] = R + o.radius
		var rr := _f[0]
		_f[0] = dx * dx
		var dxx := _f[0]
		_f[0] = dy * dy
		_f[0] = dxx + _f[0]
		var d2 := _f[0]
		_f[0] = rr * rr
		if d2 < _f[0]:
			var key := cell_key(o)
			if first_key < 0 or key < first_key:
				first = o
				first_key = key
	if first.is_empty():
		_input(c, "notFoundEnemy")
		return 1
	c.target = first.id
	c.cool6c = 0.0
	_input(c, "foundEnemy")
	return 1


## CreepSimulator::Flee: onto the way home (SkipPath), once.
func _flee(c: Dictionary) -> int:
	if not c.resume_skip:
		var t := sim.trail_sim.get_trail(c.trail)
		if not t.is_empty():
			_skip_path(c, t)
		c.has_wp = false
		c.resume_skip = true
	_input(c, "doneFleeing")
	return 1


## CreepSimulator::FindAttacker: back at whoever hit it (+0x88), unless it is busy with a hive (+0x7c).
func _find_attacker(c: Dictionary) -> int:
	if not c.seeking and not _entity(c.get("attacker", 0)).is_empty():
		c.target = c.attacker
		c.cool6c = 0.0
		_input(c, "foundAttacker")
	else:
		_input(c, "notFoundAttacker")
	return 1


## CreepSimulator::FindPreferredEnemy -> Simulator::FindPreferredTargetCreep: among the creeps in the
## groups it attacks within max(80, EnemySearchRadius) (CellSystem::GetCellObjects: centre distance < query
## radius + their radius), in the order of its preferred types, the first living creep (not a worker_group,
## def+8 = 2) that attacks a hive or is within EnemySearchRadius + its radius.
## (The cell system's visiting order only matters for ties; here it is the creep list's order.)
## FindPreferredEnemyInTerritory passes the territory (Creep::GetTerritory: its centre +0x140, radius def+0x64) as the
## circle instead of the creep's position and EnemySearchRadius.
func _find_preferred_enemy(c: Dictionary, centre = null, radius := -1.0, found := "foundEnemy", not_found := "notFoundEnemy") -> int:
	var R: float = c.cd.search_radius if radius < 0.0 else radius
	var at: Vector2 = c.pos if centre == null else centre
	var q := maxf(R, 80.0)
	var mask := int(c.cd.target_mask)
	var cands: Array = []
	for o in sim.creeps:
		if o == c or o.fresh or not o.get("alive", true) or (int(o.cd.group) & mask) == 0:
			continue
		var dx := F32.sub(o.pos.x, at.x)
		var dy := F32.sub(o.pos.y, at.y)
		var d2 := F32.add(F32.mul(dx, dx), F32.mul(dy, dy))
		var qr := F32.add(q, o.radius)
		if d2 < F32.mul(qr, qr):
			cands.append(o)
	# the cell system's order: cell row, cell column, group bit, then when the creep came into the cell
	var key := func(o: Dictionary) -> Array:
		var g := int(o.cd.group) & mask
		var bit := 0
		while g > 1 and (g & 1) == 0:
			g >>= 1
			bit += 1
		return [o.cell.y, o.cell.x, bit, o.cell_seq]
	cands.sort_custom(func(a, b): return key.call(a) < key.call(b))
	var pref: Array = c.cd.preferred
	if not pref.is_empty():
		var rank := func(o: Dictionary) -> int:
			var i := pref.find(o.type)
			return i if i >= 0 else pref.size()
		cands.sort_custom(func(a, b): return rank.call(a) < rank.call(b))
	for o in cands:
		if int(o.cd.owner) == 2:
			continue
		# a bunker someone (still living, Simulator::GetCreepEx) has taken is no target; a dead occupant frees it
		if int(o.cd.group) == 0x80 and int(o.get("bunker_of", 0)) != 0:
			if not sim.get_creep(int(o.bunker_of), true).is_empty():
				continue
			o.bunker_of = 0
		var tgt := _entity(o.get("target", 0))
		var ok: bool = not tgt.is_empty() and tgt == sim.hive
		if not ok:
			var dx := F32.sub(at.x, o.pos.x)
			var dy := F32.sub(at.y, o.pos.y)
			var rr := F32.add(o.radius, R)
			ok = F32.add(F32.mul(dx, dx), F32.mul(dy, dy)) < F32.mul(rr, rr)
		if ok:
			c.target = o.id
			c.cool6c = 0.0
			_input(c, found)
			return 1
	_input(c, not_found)
	return 1


## CreepSimulator::FollowPath: walk the trail's side path in 16-unit waypoints; past its end the ant is
## home (ReturnAnt). A retracting trail or a carried load sends it onto the way back (SkipPath).
func _follow_path(c: Dictionary, dt: float) -> int:
	var t := sim.trail_sim.get_trail(c.trail)
	if t.is_empty():
		return 0
	if not c.on_path:
		if not c.has_wp:
			_resume_path(c, t)
	else:
		if t.retracting:
			_skip_path(c, t)
		var need := true
		if c.has_wp:
			var cp: Vector2 = c.pos
			var wp: Vector2 = c.wp
			_f[0] = cp.x - wp.x
			var dx := _f[0]
			_f[0] = cp.y - wp.y
			var dy := _f[0]
			_f[0] = dx * dx
			var dxx := _f[0]
			_f[0] = dy * dy
			_f[0] = dxx + _f[0]
			_f[0] = sqrt(_f[0])
			if _f[0] >= 4.0:
				need = false
			else:
				var side: Spline2D = t.side
				var tot := side.total_length() if not side.table.is_empty() else 4.0
				if c.path_pos > tot:
					sim.return_ant(c)
		if need:
			var s := F32.add(c.path_pos, 16.0)
			c.wp = (t.side as Spline2D).get_point(s)
			c.has_wp = true
			c.path_pos = s
	if c.has_wp:
		var step := F32.mul(_move_speed(c), dt)
		var r := _update_position_and_rotation(c, dt, c.wp.x, c.wp.y, step, 0.0)
		if r != 0 and not c.on_path:
			c.has_wp = false
			c.on_path = true
			if c.carrying != 0:
				_skip_path(c, t)
	return 0


## CreepSimulator::GatherResource: a pool is bitten (AttackTarget; HitTarget makes the piece and attaches
## the ant to it), a loose piece is walked to (its group's next free place) and joined (AttachCreep).
func _gather_resource(c: Dictionary, dt: float) -> int:
	var r := _entity(c.target)
	c.on_path = false
	if r.is_empty() or not r.has("kind"):
		return _done_gather(c)  # (Simulator::GetResource finds no resource: e.g. the enemy it fled from)
	if r.cat != 0:
		var speed := _move_speed(c)
		var g := _entity(r.get("group", 0))
		var p: Vector2 = r.pos
		if not g.is_empty():
			if g.strength >= int(GameData.num(sim.game.resources[r.kind], "Weight", 0.0)):
				return _done_gather(c)
			p = sub_creep_position(g, (g.attached_creeps as Array).size())
		if _update_position_and_rotation(c, dt, p.x, p.y, F32.mul(speed, dt), 0.0) != 0:
			sim.attach_creep(c, r)
		return 0
	if c.carrying != 0 or c.resume_skip:
		return _done_gather(c)
	if c.has_wp:
		if _can_attack_object(c, r):
			c.has_wp = false
			return 0
		var step := F32.mul(_move_speed(c), dt)
		if _update_position_and_rotation(c, dt, c.wp.x, c.wp.y, step, 0.0) != 0:
			c.has_wp = false
		return 0
	if _attack_target(c, r, dt):
		return 0
	c.has_wp = true
	c.wp = r.pos
	return 0


func _done_gather(c: Dictionary) -> int:
	c.group = 0
	_input(c, "doneGatherResource")
	return 1


## CreepSimulator::SubGatherResource: an ant in a group waits; the group moves it.
func _sub_gather_resource(c: Dictionary) -> int:
	if not _entity(c.group).is_empty() and c.in_group:
		return 0
	c.has_wp = false
	_input(c, "doneSubGatherResource")
	return 1


## CreepSimulator::GetSubCreepPositionInGroup(i, group): the i-th place around the carried piece, at
## i / (Weight / strength per ant) of the piece's outline (Resource+0x64, copied to the group at +0xc4).
## The outlines come from data/bodies.json "_outlines" (tools/oracle/export_bodies.py); the aphid's is one
## point at its centre.
func sub_creep_position(g: Dictionary, i: int) -> Vector2:
	var ws := float(sim.worker_strength())  # Simulator::GetWorkerStrength
	var places := int(F32.div(F32.add(F32.add(float(g.weight), -1.0), ws), ws))
	var t := F32.div(float(i), float(places)) if places > 0 else 0.0
	var ol: Variant = g.get("outline", null)
	var off := Vector2.ZERO
	if ol != null and (ol.points as Array).size() >= 1:
		off = polygon_point_at_length(ol, g.get("outline_rot", 0.0), F32.mul(t, float(ol.length)))
	return Vector2(F32.add(off.x, g.pos.x), F32.add(off.y, g.pos.y))


## Polygon::GetPointAtLength: along the outline's points (turned by its angle) from the first one.
static func polygon_point_at_length(ol: Dictionary, ang: float, l: float) -> Vector2:
	var per: float = ol.length
	if l > 0.0:
		l = F32.fmodf(l, per)
	elif l < 0.0:
		l = F32.sub(per, F32.fmodf(l, per))
	var pts: Array = ol.points
	var c := F32.cosf(ang)
	var s := F32.sinf(ang)
	var prev := _turned(pts[0], c, s, ang)
	for k in range(1, pts.size()):
		var cur := _turned(pts[k], c, s, ang)
		var dx := F32.sub(cur.x, prev.x)
		var dy := F32.sub(cur.y, prev.y)
		var seg := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
		if l <= seg and seg > 0.0:
			var f := F32.div(l, seg)
			return Vector2(F32.mla(prev.x, dx, f), F32.mla(prev.y, dy, f))
		l = F32.sub(l, seg)
		prev = cur
	return prev


static func _turned(p: Array, c: float, s: float, ang: float) -> Vector2:
	var x := F32.r(p[0])
	var y := F32.r(p[1])
	if ang == 0.0:
		return Vector2(x, y)
	return Vector2(F32.sub(F32.mul(x, c), F32.mul(y, s)), F32.add(F32.mul(x, s), F32.mul(y, c)))


## CreepSimulator::SkipPath: onto the way back, at the closest point of it.
func _skip_path(c: Dictionary, t: Dictionary) -> void:
	if c.path_pos < t.turn:
		c.path_pos = TrailSim.closest_point_on_path(t, c.pos, 0.5, 1.0)


## CreepSimulator::ResumePath: back onto the side path (the half it was on) at the closest point.
func _resume_path(c: Dictionary, t: Dictionary) -> void:
	if c.resume_skip:
		_skip_path(c, t)
	else:
		var back: bool = c.path_pos >= t.turn
		c.path_pos = TrailSim.closest_point_on_path(t, c.pos, 0.5 if back else 0.0, 1.0 if back else 0.5)
	c.wp = (t.side as Spline2D).get_point(c.path_pos)
	c.has_wp = true


func _wobbly_director(c: Dictionary, dt: float) -> int:
	if _move_inside_world(c, dt) != 0 or _move_away_from_obstacle(c, dt) != 0:
		return 0
	c.movebeat = sim.rng.next_fp_range(0.699999988079071, 1.2000000476837158)
	match sim.rng.next_int(0, 5):
		0: _input(c, "turnLeft")
		1: _input(c, "turnRight")
		_: _input(c, "moveTarget")
	return 1


## CreepSimulator::FlyWobblyDirector (0x3d816c, evidence C): movebeat NextFp(0.3, 0.5), then Next(0, 5): 0 "flyLeft",
## 1 "flyRight", else "flyTarget". Unlike WobblyDirector it does not check the world's edge or obstacles first.
func _fly_wobbly_director(c: Dictionary) -> int:
	c.movebeat = sim.rng.next_fp_range(0.30000001192092896, 0.5)
	match sim.rng.next_int(0, 5):
		0: _input(c, "flyLeft")
		1: _input(c, "flyRight")
		_: _input(c, "flyTarget")
	return 1


## CreepSimulator::FlyLeft / FlyRight (0x3e0cdc / 0x3e0cb4, evidence C): the turning speed (+0xac) changes by
## dt x MoveRotationSpeed (def+0x80), then UpdateFlyingMovement.
func _fly_turn(c: Dictionary, dt: float, sign: float) -> int:
	var d := F32.mul(dt, c.turn_speed)
	c.angvel = F32.add(c.angvel, d) if sign > 0.0 else F32.sub(c.angvel, d)
	_update_flying_movement(c, dt)
	return 0


## CreepSimulator::UpdateFlyingMovement (0x3e0bc4, evidence C): +0x20 (the radius) becomes 15; back into the world
## first (MoveInsideWorld); else the turning speed is damped by clamp(1 - dt x 0.4, 0, 1), the angle is rot + turning
## speed x dt, and it flies at MoveSpeed towards a point 1000 ahead at that angle (UpdatePositionAndRotation).
func _update_flying_movement(c: Dictionary, dt: float) -> void:
	c.f20 = 15.0  # Creep +0x20 (not the radius, +0x44: the oracle keeps 18); not read anywhere ported yet
	if _move_inside_world(c, dt) != 0:
		return
	var speed := _move_speed(c)
	var k := F32.sub(1.0, F32.mul(dt, 0.4000000059604645))
	if k < 0.0:
		k = 0.0
	if k > 1.0:
		k = 1.0
	c.angvel = F32.mul(k, c.angvel)
	var a := F32.mla(c.rot, c.angvel, dt)
	var tx := F32.mla(c.pos.x, F32.cosf(a), 1000.0)
	var ty := F32.mla(c.pos.y, F32.sinf(a), 1000.0)
	_update_position_and_rotation(c, dt, tx, ty, F32.mul(speed, dt), 0.0)


## CreepSimulator::FlyTarget (0x3e0d04, evidence C): turn the way the target lies (SmallestAngleDelta(rot, its angle)
## < 0: FlyLeft, else FlyRight); without a target "targetLost" and straight on.
func _fly_target(c: Dictionary, dt: float) -> int:
	var t := _entity(c.target)
	if t.is_empty():
		_input(c, "targetLost")
		_update_flying_movement(c, dt)
		return 0
	var v := _safe_normalized(F32.sub(t.pos.x, c.pos.x), F32.sub(t.pos.y, c.pos.y))
	if v.x == 0.0 and v.y == 0.0:
		v = Vector2(1.0, 0.0)
	var delta := F32.smallest_angle_delta(c.rot, F32.get_angle(v.x, v.y))
	return _fly_turn(c, dt, -1.0 if delta < 0.0 else 1.0)


## CreepSimulator::FlyAttack (0x3d8df8, evidence C): Simulator::AttackTargetBomb at the point 60 ahead, then
## "attackDone".
func _fly_attack(c: Dictionary, dt: float) -> int:
	var at := Vector2(F32.mla(c.pos.x, F32.cosf(c.rot), 60.0), F32.mla(c.pos.y, F32.sinf(c.rot), 60.0))
	_attack_target_bomb(c, at)
	_input(c, "attackDone")
	return 1


## Simulator::AttackTargetBomb (0x38d4b8, evidence C): with a full magazine (Ammo <= +0x74) it only drops when something
## alive and attackable (its AttackTargetGroup) is in the circle of DamageSplashRadius around the point. It drops when
## neither cooldown runs and it has ammunition: +0x74 - 1, +0x6c = 0, +0x68 AttackDelayTime, the reload (+0x70
## ReloadTime, the magazine refilled) once empty; the Projectile (def+0xf4) from its position at its angle to the point,
## AttackDamage, DamageSplashRadius, linear falloff on DamageGroup. (The drop cue, def+0xec, is sound only.)
func _attack_target_bomb(c: Dictionary, at: Vector2) -> void:
	if c.ammo_max <= c.ammo:
		var any := false
		for o in sim.cell_objects(at, c.splash, int(c.cd.target_mask)):
			if o.get("alive", true) and (not o.has("cd") or (int(o.cd.group) & int(c.cd.target_mask)) != 0):
				any = true
		if not any:
			return
	if c.cool68 <= 0.0 and c.cool70 <= 0.0 and c.ammo > 0:
		c.ammo -= 1
		c.cool6c = 0.0
		c.cool68 = c.attack_delay
		if c.ammo < 1:
			c.ammo = c.ammo_max
			c.cool70 = c.reload
		sim.create_projectile(c.projectile, {"def": c.def, "attacker": c.id, "target": 0, "aim": at},
			{"damage": c.attack_damage, "splash": c.splash, "falloff": 1, "mask": c.damage_mask, "floater": false},
			c.pos, c.rot)


## CreepSimulator::RandomTerritoryDirector (0x3d1a5c, evidence C; oracle level 9): pick a point in the territory (up to 20
## tries: NextNormal = FromAngle(NextFp(2 pi)), then NextFp(radius x 0.5) along it from the centre, until the path finder
## says the point is free), walk to it at MoveSpeed (arrived within twice the step); there the statebeat is NextFp(1.2, 5),
## or 0.01 when Next(2) is 0, and "atTarget".
func _random_territory_director(c: Dictionary, dt: float) -> int:
	if _move_inside_world(c, dt) != 0:
		return 0
	if not c.has_wp:
		var p := Vector2.ZERO
		for i in 20:
			var a := sim.rng.next_fp_scale(F32.TWO_PI)
			var nx := F32.cosf(a)
			var ny := F32.sinf(a)
			var f := sim.rng.next_fp_scale(F32.mul(c.territory_r, 0.5))
			p = Vector2(F32.mla(c.territory.x, f, nx), F32.mla(c.territory.y, f, ny))
			if not pf.is_overlapped(p.x, p.y):
				break
		c.has_wp = true
		c.wp = p
		return 0
	var step := F32.mul(_move_speed(c), dt)
	if _update_position_and_rotation(c, dt, c.wp.x, c.wp.y, step, F32.add(step, step)) == 0:
		return 0
	c.has_wp = false
	c.statebeat = sim.rng.next_fp_range(1.2000000476837158, 5.0)
	if sim.rng.next_n(2) == 0:
		c.statebeat = 0.009999999776482582
	_input(c, "atTarget")
	return 1


## CreepSimulator::SpawnCreeps (0x3d2374, evidence C; the entries read in the oracle): the time stands still while the
## tutorial flag FreezeSpawnSystem is on. Per entry: time += dt, countdown -= dt; at <= 0, inside [StartTime, EndTime]
## (each when >= 0), the countdown restarts at SpawnInterval, dead creeps leave its list, Next(min, max + 1) more are
## made at the spawner (no more than MaxCount alive), each worth no score (+0x12c = 0).
func _spawn_creeps(c: Dictionary, dt: float) -> int:
	var step := 0.0 if sim.tutorial.has_flag("FreezeSpawnSystem") else dt
	for e in c.spawn_defs:
		e.time = F32.add(step, e.time)
		e.timer = F32.sub(e.timer, step)
		if e.timer > 0.0:
			continue
		if e.start >= 0.0 and e.time < e.start:
			continue
		if e.end >= 0.0 and e.time > e.end:
			continue
		e.timer = e.interval
		var alive: Array = []
		for id in e.ids:
			if not sim.get_creep(id).is_empty():
				alive.append(id)
		e.ids = alive
		var n := alive.size()
		var k := sim.rng.next_int(e.min, e.max + 1)
		var count: int = k if n + k <= int(e.max_alive) else int(e.max_alive) - n
		for i in count:
			var nc: Dictionary = sim.create_creep(e.type, c.pos, "")
			nc.score_mul = 0.0
			e.ids.append(nc.id)
	return 0


## CreepSimulator::AttackedSwitchToCreep (0x3c5334, evidence C): the shield bug, hit, turns into its
## AttackedSwitchToCreep (def+0x100) at its place with its angle and hit points, that one's statebeat at 3 s; while its
## own statebeat runs (the cool-down it came back with) it only hears "inCooldown".
func _attacked_switch_to_creep(c: Dictionary) -> int:
	if c.statebeat > 0.0:
		_input(c, "inCooldown")
		return 1
	var nc: Dictionary = sim.create_creep(String(c.def.get("AttackedSwitchToCreep", "")), c.pos, "")
	nc.rot = c.rot
	nc.statebeat = 3.0
	nc.hp = c.hp
	c.zombie = true
	c.alive = false
	return 0


## CreepSimulator::ShieldAttack (0x3c2eb0, evidence C): whenever its cooldown (+0x68) is over, splash damage around
## itself (DamageSplashRadius, AttackDamage on DamageGroup, no falloff), cooldown AttackDelayTime.
func _shield_attack(c: Dictionary) -> int:
	if c.cool68 > 0.0:
		return 0
	sim.damage_splash({"def": c.def, "attacker": c.id, "target": 0, "aim": c.pos}, c.pos, c.splash, c.attack_damage,
		c.damage_mask, 0)
	c.cool68 = c.attack_delay
	trigger_animation(c, String(c.def.get("AttackAnimation", "attack")))
	return 0


## CreepSimulator::ShieldDone (0x3d1d58, evidence C): back into its AttackedSwitchToCreep (the shield bug) with its
## angle and hit points, that one's statebeat at SwitchToCreepCoolDown (def+0xfc); "idle" animation.
func _shield_done(c: Dictionary) -> int:
	var nc: Dictionary = sim.create_creep(String(c.def.get("AttackedSwitchToCreep", "")), c.pos, "")
	nc.rot = c.rot
	nc.hp = c.hp
	nc.statebeat = GameData.num(c.def, "SwitchToCreepCoolDown", 0.0)
	trigger_animation(nc, "idle")
	c.zombie = true
	c.alive = false
	return 0


## CreepSimulator::StraightenDirector (0x3d0864, evidence C): once inside the world, movebeat NextFp(0.7, 1.2) and a
## waypoint 100 ahead along the path finder's way to goal 0 (PathFinder::GetDirection), then "moveForwardTarget".
## CreepSimulator::Suicide (0x3c3360): Simulator::KillTarget on itself, the attack profile its own (definition, id,
## position): its DeathExplosion goes off where it stands (the terror bug).
func _suicide(c: Dictionary) -> int:
	sim.kill_target(c, c)
	return 0


## CreepSimulator::FaceTarget (0x3c4bb8): no target -> "targetLost"; else heads (+0x30) at it and turns
## (UpdateTargetRotation); once facing it, "facingTarget". 1 when an event was sent, 0 while turning.
func _face_target(c: Dictionary, dt: float) -> int:
	var t := _entity(c.target)
	if t.is_empty():
		_input(c, "targetLost")
		return 1
	c.heading = F32.get_angle(F32.sub(t.pos.x, c.pos.x), F32.sub(t.pos.y, c.pos.y))
	if _update_target_rotation(c, dt) == 0:
		_input(c, "facingTarget")
		return 1
	return 0


## CreepSimulator::AttackSimultaneous (0x3d2078): Simulator::AttackTarget on every living creep (GameObject+0x40 == 0)
## in the cell objects of the circle (its position, SearchRadius def+0x60) on its AttackTargetGroup (def+0x20), in the
## cell system's order; then "attackDone" (the AA bug).
func _attack_simultaneous(c: Dictionary, dt: float) -> int:
	for o in sim.cell_objects(c.pos, float(c.cd.search_radius), int(c.cd.target_mask)):
		if o.has("cd") and o.get("alive", true):
			_attack_target(c, o, dt)
	_input(c, "attackDone")
	return 1


func _straighten_director(c: Dictionary, dt: float) -> int:
	if _move_inside_world(c, dt) != 0:
		return 0
	c.movebeat = sim.rng.next_fp_range(0.699999988079071, 1.2000000476837158)
	var d := pf.direction_internal(c.pos.x, c.pos.y, pf.lookup(c.pos.x, c.pos.y), 0)
	c.has_wp = true
	c.wp = Vector2(F32.mla(c.pos.x, d.x, 100.0), F32.mla(c.pos.y, d.y, 100.0))
	_input(c, "moveForwardTarget")
	return 1


## CreepSimulator::MoveForwardTarget (0x3d1194, evidence C): turn towards the waypoint at 0.75 rad/s, faster near it
## (7 - distance / 20.8 below 130), and walk ahead; "atTarget" once the target is within AttackRadius (centre distance,
## Simulator::ObjectWithinRange), "targetLost" without a waypoint or a target.
func _move_forward_target(c: Dictionary, dt: float) -> int:
	if not c.has_wp:
		_update_position_and_rotation(c, dt, c.pos.x, c.pos.y, 0.0, 0.0)
		_input(c, "targetLost")
		return 0
	var vx := F32.sub(c.wp.x, c.pos.x)
	var vy := F32.sub(c.wp.y, c.pos.y)
	var dist := F32.sqrt32(F32.mla(F32.mul(vx, vx), vy, vy))
	var n := _safe_normalized(vx, vy)
	if n.x == 0.0 and n.y == 0.0:
		n = Vector2(1.0, 0.0)
	var goal := F32.get_angle(n.x, n.y)
	var k := F32.mla(7.0, dist, -0.048076923936605453) if dist < 130.0 else 0.75
	var max_turn := F32.mul(k, dt)
	var delta := F32.smallest_angle_delta(c.rot, goal)
	var a := goal
	if not (max_turn > absf(delta)):
		var s := max_turn if delta > 0.0 else (-max_turn if delta < 0.0 else 0.0)
		a = F32.add(s, c.rot)
	var tx := F32.mla(c.pos.x, F32.cosf(a), 1000.0)
	var ty := F32.mla(c.pos.y, F32.sinf(a), 1000.0)
	_update_position_and_rotation(c, dt, tx, ty, F32.mul(_move_speed(c), dt), 0.0)
	var t := _entity(c.target)
	if t.is_empty():
		_input(c, "targetLost")
		return 0
	if _object_within_range(c, t):
		_input(c, "atTarget")
	return 0


## Simulator::ObjectWithinRange: centre distance <= the target's radius + AttackRadius.
## CreepSimulator::UpdateBomberMovement (0x3df8e8, evidence C): the bomber flies to its waypoint (+0x188 / +0x18c).
## Its speed (+0xa8) grows by 40 a second while bombing, else falls by 40 a second (both kept between MoveSpeed and
## 1.25 x MoveSpeed); +0x20 does the same, falling only within 150 of the waypoint, kept between 1 and 13. Within 16
## of the waypoint (or with none) it returns 1. Otherwise it turns towards the waypoint: closer than 100 at most
## (1 - 0.009 x distance) a step by dt x 20 x the angle off; further, a turn rate (+0xac) that gathers dt x 20 x the
## angle off and loses dt x 3 of itself each update, rot + rate x dt; and steps along the new angle.
func _update_bomber_movement(c: Dictionary, dt: float, bombing: bool) -> int:
	if not c.has_wp:
		return 1
	var vx := F32.sub(c.wp.x, c.pos.x)
	var vy := F32.sub(c.wp.y, c.pos.y)
	var l := F32.sqrt32(F32.mla(F32.mul(vx, vx), vy, vy))
	var f20: float = c.f20
	var sp: float
	if bombing:
		var acc := F32.mul(dt, 40.0)
		sp = F32.add(acc, c.fly_speed)
		f20 = F32.add(f20, acc)
	else:
		var dec := F32.mul(dt, -40.0)
		if l < 150.0:
			f20 = F32.add(f20, dec)
		sp = F32.add(dec, c.fly_speed)
	if f20 < 1.0:
		f20 = 1.0
	if f20 > 13.0:
		f20 = 13.0
	c.f20 = f20
	var ms := _move_speed(c)
	var v := ms
	if v < sp:
		v = sp
	var cap := F32.mul(ms, 1.25)
	if v > cap:
		v = cap
	c.fly_speed = v
	if not (l > 16.0):
		return 1
	var delta := F32.smallest_angle_delta(c.rot, F32.get_angle(vx, vy))
	var ang: float
	if l < 100.0:
		var lim := F32.mla(1.0, l, -0.008999999612569809)
		var t := F32.mul(F32.mul(dt, 20.0), delta)
		t = maxf(t, -lim)
		if t <= lim:
			lim = t
		ang = F32.add(lim, c.rot)
	else:
		var turn := F32.mla(c.fly_turn, F32.mul(dt, 20.0), delta)
		var keep := F32.mls(1.0, dt, 3.0)
		if keep < 0.0:
			keep = 0.0
		turn = F32.mul(turn, minf(keep, 1.0))
		c.fly_turn = turn
		ang = F32.mla(c.rot, turn, dt)
	var dx := F32.cosf(ang)
	var dy := F32.sinf(ang)
	_update_position_and_rotation(c, dt, F32.mla(c.pos.x, dx, 1000.0), F32.mla(c.pos.y, dy, 1000.0), F32.mul(v, dt), 0.0)
	return 0


## CreepSimulator::FlyBomb (0x3dfc14, evidence C): one bomb (three with Carpet, bomber_upgrade1) dropped 50 ahead of
## the bomber when it is within 50 + 25 x (bombs still to drop after this one) of the target; the last bomb is
## bomber_bomb (AttackDamage, DamageSplashRadius), the others bomber_bomb_small (x 0.65, x 0.8). When the last is
## dropped, or the bomber reached the waypoint: it flies 0.5 s (+0x98) towards a point 500 ahead, its bombcursor
## goes, "doneBombing".
func _fly_bomb(c: Dictionary, dt: float) -> int:
	var n := 3 if "bomber_upgrade1" in sim.game.upgrades else 1
	var done := false
	var dropped := false
	if c.bombs < n:
		var dist := 0.0
		if c.has_wp:
			dist = F32.sqrt32(F32.mla(F32.mul(F32.sub(c.wp.x, c.pos.x), F32.sub(c.wp.x, c.pos.x)),
				F32.sub(c.wp.y, c.pos.y), F32.sub(c.wp.y, c.pos.y)))
		if dist < F32.mla(50.0, float(n - 1 - c.bombs), 25.0):
			dropped = true
			var last: bool = c.bombs == n - 1
			var aim := Vector2(F32.mla(c.pos.x, F32.cosf(c.rot), 50.0), F32.mla(c.pos.y, F32.sinf(c.rot), 50.0))
			var dmg := c.attack_damage as float
			var spl := c.splash as float
			if not last:
				dmg = F32.mul(dmg, 0.6499999761581421)
				spl = F32.mul(spl, 0.800000011920929)
			sim.create_projectile("bomber_bomb" if last else "bomber_bomb_small",
				{"def": c.def, "attacker": c.id, "target": 0, "aim": aim},
				{"damage": dmg, "splash": spl, "falloff": 1, "mask": c.damage_mask, "floater": last}, c.pos, c.rot)
			c.bombs += 1
			done = c.bombs >= n
	if not done:
		if _update_bomber_movement(c, dt, true) == 0:
			return 0
	c.statebeat = 0.5
	c.has_wp = true
	c.wp = Vector2(F32.mla(c.pos.x, F32.cosf(c.rot), 500.0), F32.mla(c.pos.y, F32.sinf(c.rot), 500.0))
	for e in sim.effects:
		if e.id == c.cursor and e.alive:
			c.cursor = 0
			e.alive = false
	_input(c, "doneBombing")
	return 1


## CreepSimulator::FlyHome (0x3dfb88): once its statebeat has run out the waypoint is its home (the hive; its own
## place when that is gone); back there it is returned to the hive (ReturnAnt).
func _fly_home(c: Dictionary, dt: float) -> int:
	if c.statebeat <= 0.0:
		var h := _entity(c.get("home", 0))
		c.has_wp = true
		c.wp = Vector2(h.pos) if not h.is_empty() else Vector2(c.pos)
	if _update_bomber_movement(c, dt, false) != 0:
		sim.return_ant(c)
	return 0


func _object_within_range(c: Dictionary, t: Dictionary) -> bool:
	var dx := F32.sub(t.pos.x, c.pos.x)
	var dy := F32.sub(t.pos.y, c.pos.y)
	var dist := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
	return F32.add(float(t.get("radius", 0.0)), c.attack_radius) >= dist


## CreepSimulator::HoldTerritory: stand (UpdatePositionAndRotation to its own place, step 0).
func _hold_territory(c: Dictionary, dt: float) -> int:
	_update_position_and_rotation(c, dt, c.pos.x, c.pos.y, 0.0, 0.0)
	return 0


## CreepSimulator::Idle: TriggerAnimation("idle") only.
func _idle(c: Dictionary) -> int:
	trigger_animation(c, "idle")
	return 0


## CreepSimulator::RandomDirector: like WobblyDirector, but only turns (Next(0, 2): 0 left, 1 right).
func _random_director(c: Dictionary) -> int:
	var dt := sim.current_dt
	if _move_inside_world(c, dt) != 0 or _move_away_from_obstacle(c, dt) != 0:
		return 0
	c.movebeat = sim.rng.next_fp_range(0.699999988079071, 1.2000000476837158)
	if sim.rng.next_int(0, 2) == 0:
		_input(c, "turnLeft")
	else:
		_input(c, "turnRight")
	return 1


func _turn(c: Dictionary, dt: float, sign: float) -> int:
	_f[0] = dt * c.turn_speed
	var d := _f[0]
	var rot: float = c.rot
	if sign > 0.0:
		_f[0] = rot + d
	else:
		_f[0] = rot - d
	var a := _f[0]
	var cp: Vector2 = c.pos
	_f[0] = cos(a)
	_f[0] = _f[0] * FAR
	_f[0] = cp.x + _f[0]
	var tx := _f[0]
	_f[0] = sin(a)
	_f[0] = _f[0] * FAR
	_f[0] = cp.y + _f[0]
	var ty := _f[0]
	_f[0] = _move_speed(c) * dt
	_update_position_and_rotation(c, dt, tx, ty, _f[0], 0.0)
	return 0


func _move_target(c: Dictionary, dt: float) -> int:
	var t := _entity(c.target)
	if t.is_empty():
		_input(c, "targetLost")
		return 1
	var goal: float
	if t.get("goal", -1) >= 0 and t.get("type", 0) == 1:  # a hive: follow the path finder
		var d := pf.direction_internal(c.pos.x, c.pos.y, pf.lookup(c.pos.x, c.pos.y), t.goal)
		goal = F32.get_angle(d.x, d.y)
	else:
		var nx := 1.0
		var ny := 0.0
		var v := _safe_normalized(F32.sub(t.pos.x, c.pos.x), F32.sub(t.pos.y, c.pos.y))
		if v.x != 0.0 or v.y != 0.0:
			nx = v.x
			ny = v.y
		goal = F32.get_angle(nx, ny)
	var max_turn := F32.mul(c.rot_speed, dt)
	var delta := F32.smallest_angle_delta(c.rot, goal)
	var dx: float
	var dy: float
	var a := goal
	if not (max_turn > absf(delta)):
		var s := max_turn if delta > 0.0 else (-max_turn if delta < 0.0 else 0.0)
		_f[0] = s + c.rot
		a = _f[0]
	_f[0] = cos(a)
	dx = _f[0]
	_f[0] = sin(a)
	dy = _f[0]
	if _can_attack_object(c, t):
		_input(c, "atTarget")
		return 0
	if _move_away_from_obstacle(c, dt) != 0 or _move_inside_world(c, dt) != 0:
		return 0
	var cp: Vector2 = c.pos
	_f[0] = dx * FAR
	_f[0] = cp.x + _f[0]
	var tx := _f[0]
	_f[0] = dy * FAR
	_f[0] = cp.y + _f[0]
	var ty := _f[0]
	_f[0] = _move_speed(c) * dt
	_update_position_and_rotation(c, dt, tx, ty, _f[0], 0.0)
	return 0


func _move_inside_world(c: Dictionary, dt: float) -> int:
	if c.inside:
		return 0
	var w: Rect2 = sim.level.areas.get("worldarea", Rect2(0, 0, 0, 0))
	var x0 := w.position.x
	var y0 := w.position.y
	var x: float = c.pos.x
	var y: float = c.pos.y
	if x >= x0 and x < F32.add(w.size.x, x0) and y >= y0 and y < F32.add(w.size.y, y0):
		if not pf.is_overlapped(x, y):
			c.inside = true
			return 0
	var tx: float
	var ty: float
	var h := _hive_for(x, y)
	if not h.is_empty():
		tx = h.pos.x
		ty = h.pos.y
	else:
		tx = F32.mla(x0, w.size.x, 0.5)
		ty = F32.mla(y0, w.size.y, 0.5)
	var n := _safe_normalized(F32.sub(tx, x), F32.sub(ty, y))
	_update_position_and_rotation(c, dt, F32.mla(x, n.x, FAR), F32.mla(y, n.y, FAR), F32.mul(_move_speed(c), dt), 0.0)
	return 0 if c.inside else 1


func _move_away_from_obstacle(c: Dictionary, dt: float) -> int:
	var d: Variant = pf.direction_if_overlapped(c.pos.x, c.pos.y, 0)
	if d == null:
		return 0
	var v: Vector2 = d
	_update_position_and_rotation(c, dt, F32.mla(c.pos.x, v.x, FAR), F32.mla(c.pos.y, v.y, FAR), F32.mul(_move_speed(c), dt), 0.0)
	return 1


## CreepSimulator::Attack (0x3d0e64, evidence C): hit the target when Simulator::AttackTarget allows it, otherwise
## close in on it. A bunker (group 0x80) is taken by the first creep that comes for it (Creep+0x124 / bunker+0x120);
## when it reaches it, it is replaced by its BunkerType made there with its angle. A ranged creep (def+0xd) without a
## territory loses a target out of its range, and turns on the spot towards one in range.
func _attack(c: Dictionary, dt: float) -> int:
	var t := _entity(c.target)
	c.on_path = false
	var step := F32.mul(_move_speed(c), dt)
	if t.is_empty():
		_input(c, "targetLost")
		return 0
	if t.has("cd") and int(t.cd.group) == 0x80:
		var dx := F32.sub(t.pos.x, c.pos.x)
		var dy := F32.sub(t.pos.y, c.pos.y)
		var dist := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
		if int(t.get("bunker_of", 0)) == 0:
			c.bunker = t.id
			t.bunker_of = c.id
		elif int(c.get("bunker", 0)) == t.id:
			if step >= dist:
				var nc := sim.create_creep(String(c.def.get("BunkerType", "")), t.pos, "")
				nc.rot = c.rot
				nc.bunker = t.id
				t.bunker_of = nc.id
				c.bunker = 0
				c.zombie = true
				c.alive = false
		else:
			_input(c, "targetLost")
			return 0
	elif _attack_target(c, t, dt):
		return 0
	elif def_f32(c.cd, 0x64) <= 0.0 and c.hold_in_range:
		if not _object_within_range(c, t):
			_input(c, "targetLost")
			return 0
		step = 0.0
	_update_position_and_rotation(c, dt, t.pos.x, t.pos.y, step, 0.0)
	return 0


## Simulator::AttackTarget (0x384230, evidence C): in range and facing it, no cooldown (+0x68 AttackDelayTime, +0x70
## ReloadTime) and ammunition left (+0x74, when the definition has Ammo): after the warm-up (+0x6c up to
## AttackWarmupTime) aim (two draws from a copy of the randomizer) and either fire a projectile (def+0x14 = 2: from
## its position, at its angle or, indirectional, at the aim point's; damage AttackDamage, splash DamageSplashRadius
## with linear falloff on DamageGroup) or hit at once (Simulator::HitTarget). True while it is busy attacking.
func _attack_target(c: Dictionary, t: Dictionary, dt: float) -> bool:
	if not _can_attack_object(c, t):
		return false
	c.has_wp = false
	if c.cool68 > 0.0 or c.cool70 > 0.0 or (c.ammo_max != 0 and c.ammo < 1):
		return true
	if c.cool6c < c.warmup:
		trigger_animation(c, String(c.def.get("AttackAnimation", "attack")))
		c.cool6c = F32.add(c.cool6c, dt)
		return true
	trigger_animation(c, String(c.def.get("AttackAnimation", "attack")))
	c.cool6c = 0.0
	c.cool68 = c.attack_delay
	if c.ammo_max != 0:
		c.ammo -= 1
		if c.ammo < 1:
			c.ammo = c.ammo_max
			c.cool70 = c.reload
	var dmg: float = c.resource_damage if t.has("kind") else c.attack_damage
	# Simulator::Aim copies the shared randomizer onto the stack and draws from the copy, so the shared
	# state does not advance (oracle: the global (z, w) is unchanged across the two NextFp calls).
	var half := F32.mul(c.inaccuracy, -0.5)
	var aim := Randomizer.new()
	aim.set_state(sim.rng.z, sim.rng.w)
	var ax := F32.add(F32.add(half, t.pos.x), aim.next_fp_scale(c.inaccuracy))
	var ay := F32.add(F32.add(half, t.pos.y), aim.next_fp_scale(c.inaccuracy))
	if c.attack_kind == 2:
		var ang: float = c.rot
		if c.indirect:
			ang = F32.get_angle(F32.sub(ax, c.pos.x), F32.sub(ay, c.pos.y))
		sim.create_projectile(c.projectile, {"def": c.def, "attacker": c.id, "target": t.id, "aim": Vector2(ax, ay)},
			{"damage": c.attack_damage, "splash": c.splash, "falloff": 1, "mask": c.damage_mask, "floater": false},
			c.pos, ang)
	else:
		sim.hit_target(c, t, dmg)
	return true


# --- shared movement ----------------------------------------------------------------------------------------

func _move_speed(c: Dictionary) -> float:
	var k := 1.0
	if c.carrying != 0:
		var r := _entity(c.carrying)
		if not r.is_empty():
			k = GameData.num(sim.game.resources[r.kind], "CarrySpeedMultiplier", 1.0)  # ResourceDefinition+0x14
	_f[0] = c.speedmul * c.move_speed
	_f[0] = _f[0] * k
	return _f[0]


static func _safe_normalized(x: float, y: float) -> Vector2:
	_sf[0] = x * x
	var xx := _sf[0]
	_sf[0] = y * y
	_sf[0] = xx + _sf[0]
	_sf[0] = sqrt(_sf[0])
	var l := _sf[0]
	if l > 0.0:
		_sf[0] = x / l
		var nx := _sf[0]
		_sf[0] = y / l
		return Vector2(nx, _sf[0])
	return Vector2.ZERO


## CreepSimulator::UpdatePositionAndRotation: step towards (tx, ty); the heading becomes the step's
## direction (or the direction to an attackable target); the sprite then turns towards the heading.
## Returns 1 when it arrived (or is within stop_dist).
func _update_position_and_rotation(c: Dictionary, dt: float, tx: float, ty: float, step: float, stop_dist: float) -> int:
	var step_in := step
	var cpos: Vector2 = c.pos
	var x: float = cpos.x
	var y: float = cpos.y
	_f[0] = tx - x
	var vx := _f[0]
	_f[0] = ty - y
	var vy := _f[0]
	_f[0] = vx * vx
	var vxx := _f[0]
	_f[0] = vy * vy
	_f[0] = vxx + _f[0]
	_f[0] = sqrt(_f[0])
	var l := _f[0]
	var dx := 0.0
	var dy := 0.0
	if l > 0.0:
		_f[0] = vx / l
		dx = _f[0]
		_f[0] = vy / l
		dy = _f[0]
	if dx == 0.0 and dy == 0.0:
		var rot: float = c.rot
		_f[0] = cos(rot)
		dx = _f[0]
		_f[0] = sin(rot)
		dy = _f[0]
	var subs: Array = c.attached_creeps
	if not subs.is_empty():
		# a group goes at its strength's share of its speed
		var share := F32.div(float(c.strength), float(c.weight))
		if share < 0.0:
			share = 0.0
		step = F32.mul(step, minf(share, 1.0))
	var arrived := 0
	if l <= step:
		_set_position(c, Vector2(tx, ty))
		arrived = 1
	elif l <= stop_dist:
		arrived = 1
	else:
		_f[0] = step * dx
		_f[0] = x + _f[0]
		var nx := _f[0]
		_f[0] = step * dy
		_f[0] = y + _f[0]
		_set_position(c, Vector2(nx, _f[0]))
		if not subs.is_empty():
			var carried := _entity(c.carrying)
			if not carried.is_empty():
				carried.rot = c.rot
			c.outline_rot = c.rot  # +0xd4
			for i in subs.size():
				var sc := _entity(subs[i])
				if sc.is_empty():
					continue
				_set_position(sc, sub_creep_position(c, i))
				sc.heading = c.rot
				sc.path_pos = c.path_pos
	var t := _entity(c.target)
	if not t.is_empty() and _can_attack_object(c, t):
		var n := _safe_normalized(F32.sub(t.pos.x, x), F32.sub(t.pos.y, y))
		c.heading = F32.get_angle(n.x, n.y)
	else:
		_f[0] = atan2(dy, dx)  # F32.get_angle(dx, dy)
		var a := _f[0]
		if a < 0.0:
			_f[0] = a + TWO_PI
			a = _f[0]
		c.heading = a
	var turning := _update_target_rotation(c, dt)
	for a in subs:
		var sc := _entity(a)
		if not sc.is_empty():
			_update_target_rotation(sc, dt)
	# the animation (drawing only): "walk" at the step's share of MoveSpeed, else "idle" (stopped, or arrived
	# and facing its heading); the group's ants get the same
	var ms: float = c.move_speed
	var label := "idle"
	var aspeed := 1.0
	if not (ms <= 0.0 or step_in <= 0.0 or (turning == 0 and arrived != 0)):
		label = "walk"
		aspeed = F32.div(step_in, F32.mul(ms, dt))
	if c.anim != label:
		trigger_animation(c, label)
	c.anim_speed = aspeed
	for a in subs:
		var sc := _entity(a)
		if not sc.is_empty():
			trigger_animation(sc, label)
			sc.anim_speed = aspeed
	return arrived


## Creep::TriggerAnimation: the animation machine (built in Creep::Creep) moves on a trigger its state has a way
## for: idle, walk and attack go to each other and to attack_once; attack_once goes back to idle on "done" (the
## Visualizer's trigger when the clip has played). Evidence B for idle/walk/attack (oracle log
## build/oracle/sprites/level0.anim.jsonl); attack_once's ways are read from the constructor only (evidence C).
const ANIM_WAYS := {"idle": ["walk", "attack", "attack_once"], "walk": ["idle", "attack", "attack_once"],
	"attack": ["idle", "walk", "attack_once"], "attack_once": ["done"]}


static func trigger_animation(c: Dictionary, name: String) -> void:
	var cur := String(c.get("anim", "idle"))
	if cur == name:
		return  # (no state has a way to itself)
	if name in ANIM_WAYS.get(cur, []):
		c.anim = "idle" if name == "done" else name


## Creep::SetPosition: a group carries its piece along.
func _set_position(c: Dictionary, p: Vector2) -> void:
	c.pos = p  # GameObject::SetPosition: the carried piece follows later, see update()
	if _in_update:
		var i: int = c.get("_pi", -1)
		if i >= 0:
			_ppos[i] = p  # (every move of a creep during update() comes through here)


## CreepSimulator::UpdateTargetRotation
func _update_target_rotation(c: Dictionary, dt: float) -> int:
	_f[0] = fmod(c.rot, TWO_PI)
	var r := _f[0]
	if r < 0.0:
		_f[0] = r + TWO_PI
		r = _f[0]
	# F32.smallest_angle_delta(r, heading), written out
	var heading: float = c.heading
	_f[0] = fmod(r, TWO_PI)
	var fa := _f[0]
	if fa < 0.0:
		_f[0] = fa + TWO_PI
		fa = _f[0]
	_f[0] = fmod(heading, TWO_PI)
	var fb := _f[0]
	if fb < 0.0:
		_f[0] = fb + TWO_PI
		fb = _f[0]
	_f[0] = fb - fa
	var dd := _f[0]
	if dd > 0.0:
		_f[0] = dd - TWO_PI
	else:
		_f[0] = dd + TWO_PI
	var alt := _f[0]
	var delta := alt if absf(dd) > absf(alt) else dd
	var ad := absf(delta)
	if ad > 0.7853981852531433:
		_f[0] = dt * c.rot_speed_fast
	else:
		_f[0] = dt * c.rot_speed
	var turn := _f[0]
	_f[0] = turn * 1.0099999904632568
	if _f[0] >= ad:
		c.rot = heading
		return 0
	var s := turn if delta > 0.0 else (-turn if delta < 0.0 else 0.0)
	_f[0] = s + r
	_f[0] = fmod(_f[0], TWO_PI)
	var nr := _f[0]
	if nr < 0.0:
		_f[0] = nr + TWO_PI
		nr = _f[0]
	c.rot = nr
	return 1


## Simulator::FindCreepPushingCreep: among the creeps whose circle touches this one's (radius x 0.65;
## CellSystem::GetCellObjects), the one with the smallest distance / its mass pushes it away, harder the
## deeper they overlap and the heavier the pusher. The caller moves the creep by push * dt.
## (The grid's visiting order only matters for exact ties; here it is the creep list's order.)
func _find_creep_pushing_creep(me: Dictionary) -> Vector2:
	const K := 0.6499999761581421
	var mpos: Vector2 = me.pos
	var mx: float = mpos.x
	var my: float = mpos.y
	var mr := F32.mul(me.radius, K)
	var best_d := 3.4028234663852886e+38
	var best_ratio := 3.4028234663852886e+38
	var sum_r := 0.0
	var px := 0.0
	var py := 0.0
	var pmass := 0.0
	var me_on_path: bool = me.on_path
	# (_pushers: the creeps of the groups 0x15, in the creep list's order. A creep further away than the reach plus one
	# on either axis fails the float32 test below for certain, so the test is skipped for it; the rest are tested as
	# the original does.)
	# (with the largest radius for all: a box that holds every creep the test below could let through)
	var lim := mr + _pmax_rad + 1.0
	var xlo := mx - lim
	var xhi := mx + lim
	var ylo := my - lim
	var yhi := my + lim
	for i in _pushers.size():
		var op := _ppos[i]
		if op.x <= xlo or op.x >= xhi or op.y <= ylo or op.y >= yhi:
			continue
		var ox: float = op.x
		var oy: float = op.y
		var orad := _prad[i]
		var o: Dictionary = _pushers[i]
		# not by an ant in a group, nor between two creeps both out on a trail (+0x90)
		# CellSystem::GetCellObjects(circle, 0x15): ants, bugs and termites only (not air, not bunkers); living
		if is_same(o, me) or o.in_group or (o.on_path and me_on_path) or o.get("zombie", false) or not o.get("alive", true):
			continue
		_f[0] = ox - mx
		var qx := _f[0]
		_f[0] = oy - my
		var qy := _f[0]
		_f[0] = mr + orad
		var reach := _f[0]
		_f[0] = qx * qx
		var qxx := _f[0]
		_f[0] = qy * qy
		var qyy := _f[0]
		_f[0] = qxx + qyy
		var q2 := _f[0]
		_f[0] = reach * reach
		if not (q2 < _f[0]):
			continue
		_f[0] = orad * K
		var orr := _f[0]
		# CalculatePush
		_f[0] = qxx + qyy
		_f[0] = sqrt(_f[0])
		var d := _f[0]
		# CalculatePush: a mass-less pusher (a worker_group) has ratio 0 and wins, and then pushes with
		# strength 0, i.e. it cancels the push (oracle row 5439, worker 359 next to group 455)
		var omass: float = o.mass
		var ratio := 0.0
		if omass > 0.0:
			_f[0] = d / omass
			ratio = _f[0]
		if ratio < best_ratio:
			best_d = d
			best_ratio = ratio
			_f[0] = mr + orr
			sum_r = _f[0]
			px = ox
			py = oy
			pmass = o.mass
	# Then every living hive, as a circle of radius 35 and mass 7 (when CreepDefinition byte +0x11 is set:
	# 1 for the firebeetle and the ladybug in the oracle). A hive usually wins the smallest distance / mass
	# and, being far, cancels the push.
	if me.get("pushed_by_hives", true) and not sim.hive.is_empty() and sim.hive.alive:
		var hp: Vector2 = sim.hive.pos
		var hx: float = hp.x
		var hy: float = hp.y
		_f[0] = hx - mx
		var qx := _f[0]
		_f[0] = hy - my
		var qy := _f[0]
		_f[0] = qx * qx
		var qxx := _f[0]
		_f[0] = qy * qy
		_f[0] = qxx + _f[0]
		_f[0] = sqrt(_f[0])
		var d := _f[0]
		_f[0] = d / 7.0
		var ratio := _f[0]
		if ratio < best_ratio:
			best_d = d
			best_ratio = ratio
			_f[0] = mr + 35.0
			sum_r = _f[0]
			px = hx
			py = hy
			pmass = 7.0
	_f[0] = mx - px
	var dx := _f[0]
	_f[0] = my - py
	var dy := _f[0]
	_f[0] = dx * dx
	var dxx := _f[0]
	_f[0] = dy * dy
	_f[0] = dxx + _f[0]
	_f[0] = sqrt(_f[0])
	var l := _f[0]
	var nx := 0.0
	var ny := 0.0
	if l > 0.0:
		_f[0] = dy / l
		ny = _f[0]
		_f[0] = dx / l
		nx = _f[0]
	if nx == 0.0 and ny == 0.0:
		nx = 1.0
	_f[0] = best_d / sum_r
	var f := _f[0]
	if f < 0.0:
		f = 0.0
	if f > 1.0:
		f = 1.0
	var m: float = me.mass
	_f[0] = f * f
	_f[0] = 1.0 - _f[0]
	_f[0] = _f[0] * 40.0
	var k := _f[0]
	_f[0] = pmass + m
	_f[0] = _f[0] * m
	_f[0] = pmass / _f[0]
	_f[0] = k * _f[0]
	var strength := _f[0]
	if strength < 5.0:
		return Vector2.ZERO
	_f[0] = nx * strength
	var sx := _f[0]
	_f[0] = ny * strength
	return Vector2(sx, _f[0])


# --- targets ------------------------------------------------------------------------------------------------

func _entity(id: int) -> Dictionary:
	if id == 0:
		return {}  # (no entity has id 0)
	var hive: Dictionary = sim.hive
	if not hive.is_empty() and hive.id == id and hive.get("alive", true):
		return hive
	var r: Variant = sim.res_by_id.get(id)
	if r != null:
		return r
	# a creep made this update is not found yet (oracle: worker 48 still walks to the body part in the
	# update worker 47's group was made, and turns to its place in the group one update later)
	var c: Variant = sim.creep_by_id.get(id)
	if c != null:
		# nor one killed this update (oracle row 4848: a soldier whose target another ant killed earlier
		# in the update loses it at once)
		return {} if c.fresh or c.get("zombie", false) else c
	return {}


## Simulator::CanAttackObject: IsAttackable (alive; hives and resources always; creeps when their group meets its
## AttackTargetGroup), ObjectWithinRange (centre distance <= target radius + AttackRadius), then, unless its attack is
## indirectional (def+0xe), facing it within pi / AttackAngleSegments (MathTools::AngleWithinSegment, def+0xf0).
func _can_attack_object(c: Dictionary, t: Dictionary) -> bool:
	if not t.get("alive", true):
		return false
	if t.has("cd") and (int(t.cd.group) & int(c.cd.target_mask)) == 0:
		return false
	var tp: Vector2 = t.pos
	var cp: Vector2 = c.pos
	_f[0] = tp.x - cp.x
	var dx := _f[0]
	_f[0] = tp.y - cp.y
	var dy := _f[0]
	_f[0] = dx * dx
	var dxx := _f[0]
	_f[0] = dy * dy
	_f[0] = dxx + _f[0]
	_f[0] = sqrt(_f[0])
	var dist := _f[0]
	_f[0] = float(t.get("radius", 0.0)) + c.attack_radius
	if _f[0] < dist:
		return false
	if c.get("indirect", false):
		return true
	_f[0] = PI_F / float(c.get("angle_segments", 8.0))
	var seg := _f[0]
	if seg >= PI_F:
		return true
	# F32.smallest_angle_delta(c.rot, F32.get_angle(dx, dy)), written out
	_f[0] = atan2(dy, dx)
	var ang := _f[0]
	if ang < 0.0:
		_f[0] = ang + TWO_PI
		ang = _f[0]
	_f[0] = fmod(c.rot, TWO_PI)
	var fa := _f[0]
	if fa < 0.0:
		_f[0] = fa + TWO_PI
		fa = _f[0]
	_f[0] = fmod(ang, TWO_PI)
	var fb := _f[0]
	if fb < 0.0:
		_f[0] = fb + TWO_PI
		fb = _f[0]
	_f[0] = fb - fa
	var dd := _f[0]
	if dd > 0.0:
		_f[0] = dd - TWO_PI
	else:
		_f[0] = dd + TWO_PI
	var alt := _f[0]
	var delta := alt if absf(dd) > absf(alt) else dd
	_f[0] = seg + 9.999999747378752e-06
	return _f[0] >= absf(delta)
