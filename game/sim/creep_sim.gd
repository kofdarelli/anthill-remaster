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

var sim: Simulator
var pf: PathFinder


func _init(simulator: Simulator) -> void:
	sim = simulator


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
		"speedmul": 1.0,  # +0x130
		"move_speed": GameData.num(d, "MoveSpeed", 0.0),  # def+0x7c
		"turn_speed": 0.4,  # def+0x80 (TurnLeft/TurnRight), default (evidence B: definition read in the oracle)
		"rot_speed": GameData.num(d, "RotationSpeed", 3.0),  # def+0x84
		# def+0x88, used when more than 45 degrees off; RotationSpeed x 2.2 when not given (3 -> 6.6 for the
		# bugs of level 11, 5 -> 11 for the worker in level 0's oracle)
		"rot_speed_fast": GameData.num(d, "RotationSpeedFast", F32.mul(GameData.num(d, "RotationSpeed", 3.0), 2.200000047683716)),
		"attack_radius": GameData.num(d, "AttackRadius", 0.0),  # def+0x90
		"attack_damage": GameData.num(d, "AttackDamage", 0.0),  # def+0x94
		"attack_delay": GameData.num(d, "AttackDelayTime", 0.5),  # def+0x98 (firebeetle: 0.5 read in the oracle)
		"resource_damage": GameData.num(d, "ResourceDamage", 0.0),  # def+0xb0
		"inaccuracy": GameData.num(d, "Inaccuracy", 0.0),  # def+0xb4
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
		# carrying in groups: a worker_group's ants (+0x104), how many it needs (+0xb8, the resource's
		# Weight) and has (+0xbc); an ant's group (+0xc0) and whether it is in one (+0xb1)
		"attached_creeps": [], "weight": 0, "strength": 0, "group": 0, "in_group": false,
		# CreepDefinition+0x11, AvoidHive (default true): hives push the creep away; ants have it off
		"pushed_by_hives": String(d.get("AvoidHive", "true")) != "false",
		"cd": sim.game.creep_defs.get(c.type, {"owner": 0, "group": 0, "target_mask": 0, "preferred": [], "search_radius": 0.0}),
	})
	match c.machine:
		"HiveHunter", "Termite", "SpitterBug":
			c.state = "FindClosestHive"
		"TerritorialCreep":
			# Creep+0x140/+0x144: the territory's centre is where it was made; CreepDefinition+0x64 its radius
			# (TerritoryRadius). Oracle level 9, spitterbug_guard 6: RandomTerritoryDirector from its first update.
			c.territory = Vector2(c.pos)
			c.territory_r = GameData.num(d, "TerritoryRadius", 0.0)
			c.state = "RandomTerritoryDirector"
		"DoNothing":
			c.state = "Idle"  # the bunker under a bunker creep (oracle level 5: CreepSimulator::Idle every update)
		"ResourceHunter":
			c.state = "FindClosestResource"
		"Worker", "Soldier", "Spitter", "WorkerGroup":
			c.state = "FollowPath"
		"MoveRandomly":
			c.state = "RandomDirector"  # the food bug (oracle: RandomDirector from its first update)
		_:
			c.state = ""  # not ported yet: the creep stands still


func update(dt: float) -> void:
	if pf == null:
		pf = PathFinder.new(sim.level.geo.get("pathfinder_tree", {}))
	# The spawn pass runs first; a creep made in it is skipped by the AI this update (oracle: creep 10 is
	# made in the update that recording row 384 follows, still stands on its spawn point there, and already
	# pushes creep 9 in that same update).
	for c in sim.creeps:
		if c.fresh:
			continue
		_timers(c, dt)
		_run(c, dt)
		if c.mass != 0.0 and not c.in_group:
			var push := _find_creep_pushing_creep(c)
			if push.x != 0.0 or push.y != 0.0:
				c.pos = Vector2(F32.mla(c.pos.x, dt, push.x), F32.mla(c.pos.y, dt, push.y))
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
			if c.carrying != 0 and c.def.has("IsGroup"):
				var r := _entity(c.carrying)
				if not r.is_empty():
					r.pos = c.pos
					sim.update_cell(r)
	for c in sim.creeps:
		c.fresh = false


## The start of CreepSimulator::UpdateCreeps for one creep.
func _timers(c: Dictionary, dt: float) -> void:
	c.beat = F32.add(dt, c.beat)
	if c.beat > 0.25:
		c.beat = 0.0
		_input(c, "heartbeat")
	if c.statebeat > 0.0:
		c.statebeat = F32.sub(c.statebeat, dt)
		if c.statebeat <= 0.0:
			c.statebeat = 0.0
			_input(c, "statebeat")
	if c.movebeat > 0.0:
		c.movebeat = F32.sub(c.movebeat, dt)
		if c.movebeat <= 0.0:
			c.movebeat = 0.0
			_input(c, "movebeat")
	if c.cool68 > 0.0:
		c.cool68 = maxf(F32.sub(c.cool68, dt), 0.0)
	if c.cool70 > 0.0:
		c.cool70 = maxf(F32.sub(c.cool70, dt), 0.0)
	# a gatherer (def+8 = 1) re-arms its statebeat at 0.25 s whenever it has run out
	if int(c.cd.owner) == 1 and c.statebeat == 0.0:
		c.statebeat = 0.25


# --- the behaviour machines ---------------------------------------------------------------------------------

const WOBBLY := ["WobblyDirector", "MoveTarget", "TurnLeft", "TurnRight"]
const RANDOMLY := ["RandomDirector", "RandomTurnLeft", "RandomTurnRight"]


func _input(c: Dictionary, ev: String) -> void:
	var s: String = c.state
	_input_inner(c, ev)
	if c.state in WOBBLY:
		c.wob = c.state  # the MoveWobbly sub-machine's own state
	elif ev == "movebeat" and not s in WOBBLY and c.has("wob"):
		c.wob = "WobblyDirector"  # it takes its movebeat while the creep is elsewhere


func _input_inner(c: Dictionary, ev: String) -> void:
	var s: String = c.state
	if c.machine in ["Worker", "Soldier", "Spitter", "WorkerGroup"]:
		_input_ant(c, ev)
		return
	match c.machine:
		"MoveRandomly":
			match ev:
				"turnLeft": c.state = "RandomTurnLeft"
				"turnRight": c.state = "RandomTurnRight"
				"movebeat": c.state = "RandomDirector"
		"HiveHunter", "Termite", "SpitterBug":
			# SpitterBug: the same as Termite so far (oracle level 5, spitterbug_bunker 6: FindClosestHive -foundHive->
			# MoveWobbly; heartbeat -> FindPreferredEnemy -notFoundEnemy-> back to MoveTarget).
			# Termite (oracle trace of creep 730, rows 7560-7600): the HiveHunter machine plus, on every
			# heartbeat, FindPreferredEnemy; notFoundEnemy goes back to the state it left.
			if c.machine == "Termite" or c.machine == "SpitterBug":
				var outer: bool = s == "FindPreferredEnemy" or (s == "Attack" and c.get("outer_attack", false))
				if outer and ev == "movebeat":
					# the hive-hunting sub-machine keeps its state and still takes its own inputs (oracle row
					# 8026, termite 734: heartbeat and movebeat in MoveTarget -> back in WobblyDirector), also
					# while the outer machine attacks (row 8531, termite 730)
					if String(c.get("before_find_enemy", "")) in WOBBLY:
						c.before_find_enemy = "WobblyDirector"
						c.wob = "WobblyDirector"
				if s == "FindPreferredEnemy":
					if ev == "foundEnemy":
						c.state = "Attack"
						c.outer_attack = true
					elif ev == "notFoundEnemy":
						c.state = c.get("before_find_enemy", "FindClosestHive")
						if c.state == "Attack":
							c.outer_attack = false  # back to the hive-hunting part's own attack
					return
				# (not from the outer Attack: termite 738 attacking termite 740 ignores heartbeats, row 8021; the
				# hive-hunting part's Attack on the hive takes them, row 9333)
				if ev == "heartbeat" and s != "FindAttacker" and not (s == "Attack" and c.get("outer_attack", false)):
					c.before_find_enemy = s
					c.state = "FindPreferredEnemy"
					return
				if ev == "targetLost" and s == "Attack" and c.get("outer_attack", false):
					# notFoundEnemy then resumes the sub-machine where it was, its target unchanged (oracle row
					# 8531, termite 730: Attack -targetLost-> FindPreferredEnemy -> WobblyDirector, still
					# targeting the dead firebeetle)
					c.state = "FindPreferredEnemy"
					if not c.has("before_find_enemy"):
						c.before_find_enemy = "FindClosestHive"
					return
			# oracle: a fire beetle hit by a soldier while in MoveTarget goes hasAttacker -> FindAttacker ->
			# foundAttacker -> Attack (row 4488, creep 148)
			# The outer machine's Attack (reached by foundAttacker) ignores hasAttacker (row 4818, creep 158);
			# the hive-hunting part's states, its own Attack included, answer it (row 5093, creep 168).
			# notFoundAttacker goes back to where it was (row 6822, creep 457: Attack on the hive, busy with
			# it (+0x7c), hit by an ant, FindAttacker -> notFoundAttacker -> Attack in the same update).
			if ev == "hasAttacker" and s != "FindAttacker" and not (s == "Attack" and c.get("outer_attack", false)):
				c.before_find_attacker = s
				c.state = "FindAttacker"
			elif s == "FindAttacker":
				if ev == "foundAttacker":
					c.state = "Attack"
					c.outer_attack = true
				elif ev == "notFoundAttacker":
					c.state = c.get("before_find_attacker", "FindClosestHive")
			elif s == "FindClosestHive":
				if ev == "foundHive":
					# MoveWobbly is a sub-machine: entering it again resumes the state it was left in (oracle
					# row 8377, termite 738: WobblyDirector -moveTarget-> MoveTarget -targetLost->
					# FindClosestHive -foundHive-> MoveTarget)
					c.state = c.get("wob", "WobblyDirector")
				elif ev == "notFoundHive":
					c.state = "RandomDirector"  # the MoveRandomly machine
			elif s in RANDOMLY:
				# Oracle, after the hive died: a creep that lost it in MoveTarget goes notFoundHive ->
				# RandomDirector -> turnLeft -> TurnLeft (creep 21, row 4537); one that lost it in Attack
				# runs RandomDirector twice: its first turn event starts the sub-machine over (creep 9, row
				# 4539). Probably the machine nesting (Attack sits in the outer HiveHunter machine); taken as
				# observed until the machine graphs are dumped.
				if s == "RandomDirector" and ev in ["turnLeft", "turnRight"] and c.get("from_attack", false):
					c.from_attack = false
					c.state = "RandomDirector"
				else:
					match ev:
						"turnLeft": c.state = "RandomTurnLeft"
						"turnRight": c.state = "RandomTurnRight"
						"movebeat": c.state = "RandomDirector"
			elif s in WOBBLY:
				match ev:
					"moveTarget": c.state = "MoveTarget"
					"turnLeft": c.state = "TurnLeft"
					"turnRight": c.state = "TurnRight"
					"movebeat": c.state = "WobblyDirector"
					"atTarget":
						c.state = "Attack"
						c.outer_attack = false
					"targetLost": c.state = "FindClosestHive"
			elif s == "Attack" and ev == "targetLost":
				c.state = "FindClosestHive"
				c.from_attack = true
		"TerritorialCreep":
			# Oracle level 9 (spitterbug_guard 6, rows 0-400): RandomTerritoryDirector -atTarget-> HoldTerritory
			# -statebeat-> RandomTerritoryDirector; on every heartbeat FindPreferredEnemyInTerritory, notFoundEnemy back
			# to the state it left.
			# the territory part is a sub-machine that keeps its state and takes its statebeat while the creep looks
			# for enemies (oracle row 2485, guard 8: heartbeat and statebeat in HoldTerritory -> FindPreferredEnemyInTerritory
			# -notFoundEnemy-> RandomTerritoryDirector)
			if ev == "statebeat" and s in ["FindPreferredEnemyInTerritory", "Attack"] and c.get("before_find_enemy", "") == "HoldTerritory":
				c.before_find_enemy = "RandomTerritoryDirector"
				return
			if ev == "heartbeat" and s != "FindPreferredEnemyInTerritory" and not (s == "Attack"):
				c.before_find_enemy = s
				c.state = "FindPreferredEnemyInTerritory"
				return
			match s:
				"FindPreferredEnemyInTerritory":
					if ev == "foundEnemy":
						c.state = "Attack"
					elif ev == "notFoundEnemy":
						c.state = c.get("before_find_enemy", "RandomTerritoryDirector")
				"RandomTerritoryDirector":
					if ev == "atTarget":
						c.state = "HoldTerritory"
				"HoldTerritory":
					if ev == "statebeat":
						c.state = "RandomTerritoryDirector"
				"Attack":
					if ev == "targetLost":
						c.state = "RandomTerritoryDirector"
		"ResourceHunter":
			# Seen in the oracle (creep 19, a ladybug): FindClosestResource -> MoveTarget; every heartbeat
			# FindResource (a near search) and, when that finds nothing, FindClosestResource again.
			# Hit by a creep (oracle level 3, ladybug 30 at row 1797, bitten by termite_guard 8): hasAttacker ->
			# FindAttacker -foundAttacker-> Attack (the outer machine's, which ignores hasAttacker and heartbeats: rows
			# 1802-1827); notFoundAttacker goes back to where it was.
			if ev == "hasAttacker" and s != "FindAttacker" and not (s == "Attack" and c.get("outer_attack", false)):
				c.before_find_attacker = s
				c.state = "FindAttacker"
				return
			if s == "FindAttacker":
				if ev == "foundAttacker":
					c.state = "Attack"
					c.outer_attack = true
				elif ev == "notFoundAttacker":
					c.state = c.get("before_find_attacker", "FindClosestResource")
				return
			if s == "Attack" and c.get("outer_attack", false):
				if ev == "targetLost":
					c.state = "FindClosestResource"
					c.outer_attack = false
				return
			match s:
				"FindClosestResource", "FindResource":
					if ev == "foundResource":
						c.state = "MoveTarget"
					elif ev == "notFoundResource":
						# ResourceHunterPart (tools/oracle/dump_machines.py): FindClosestResource -notFoundResource->
						# MoveRandomly (oracle level 4, ladybug 12: no free pool left)
						c.state = "FindClosestResource" if s == "FindResource" else "RandomDirector"
				"RandomDirector", "RandomTurnLeft", "RandomTurnRight":
					match ev:
						"turnLeft": c.state = "RandomTurnLeft"
						"turnRight": c.state = "RandomTurnRight"
						"movebeat": c.state = "RandomDirector"
				"MoveTarget":
					match ev:
						"heartbeat": c.state = "FindResource"
						"atTarget":
							c.state = "Attack"
							c.outer_attack = false
						"targetLost": c.state = "FindClosestResource"


## The ant machines (assembled in CreepSimulator's constructor; tools/machines.py and the event names read
## from its map literals): FindAndGather = FollowPath -heartbeat-> FindResource -foundResource->
## GatherResource -subGatherResource-> SubGatherResource; notFoundResource and doneGatherResource /
## doneSubGatherResource lead back to FollowPath.
func _input_ant(c: Dictionary, ev: String) -> void:
	# Workers check for enemies on every statebeat, whatever they are doing, and go back to that state
	# afterwards (oracle rows 7243 and 7950, workers 699 and 762: GatherResource -statebeat->
	# FindEnemyToFleeFrom -notFoundEnemy / Flee -doneFleeing-> GatherResource).
	if ev == "statebeat" and c.machine == "Worker" and not c.state in ["FindEnemyToFleeFrom", "Flee"]:
		c.before_flee = c.state
		c.state = "FindEnemyToFleeFrom"
		return
	match c.state:
		"FollowPath":
			if ev == "heartbeat":
				if c.machine == "Worker":
					c.state = "FindResource"
				elif c.machine in ["Soldier", "Spitter"]:
					c.state = "FindPreferredEnemy"  # the SearchAndDestroy sub-machine
		"FindEnemyToFleeFrom":
			if ev == "foundEnemy":
				c.state = "Flee"
			elif ev == "notFoundEnemy":
				c.state = c.get("before_flee", "FollowPath")
		"Flee":
			if ev == "doneFleeing":
				c.state = c.get("before_flee", "FollowPath")
		"FindPreferredEnemy":
			if ev == "foundEnemy":
				c.state = "Attack"
			elif ev == "notFoundEnemy":
				c.state = "FollowPath"
		"Attack":
			if ev == "targetLost":
				c.state = "FindPreferredEnemy"
		"FindResource":
			if ev == "foundResource":
				c.state = "GatherResource"
			elif ev == "notFoundResource":
				c.state = "FollowPath"
		"GatherResource":
			if ev == "doneGatherResource":
				# FindResource first (oracle row 7950, worker 762: doneGatherResource FindResource
				# notFoundResource FollowPath); a worker that carries or flees finds nothing there
				c.state = "FindResource"
			elif ev == "subGatherResource":
				c.state = "SubGatherResource"
		"SubGatherResource":
			if ev == "doneSubGatherResource":
				c.state = "FollowPath"


func _run(c: Dictionary, dt: float) -> void:
	for i in 8:
		var r := 0
		match c.state:
			"FindClosestHive": r = _find_closest_hive(c)
			"FindClosestResource": r = _find_closest_resource(c)
			"FindResource": r = _find_resource(c, c.home != 0 if c.has("home") else false)
			"WobblyDirector": r = _wobbly_director(c, dt)
			"MoveTarget": r = _move_target(c, dt)
			"TurnLeft", "RandomTurnLeft": r = _turn(c, dt, -1.0)
			"TurnRight", "RandomTurnRight": r = _turn(c, dt, 1.0)
			"RandomDirector": r = _random_director(c)
			"Attack": r = _attack(c, dt)
			"FollowPath": r = _follow_path(c, dt)
			"FindAttacker": r = _find_attacker(c)
			"FindEnemyToFleeFrom": r = _find_enemy_to_flee_from(c)
			"Flee": r = _flee(c)
			"FindPreferredEnemy": r = _find_preferred_enemy(c)
			"FindPreferredEnemyInTerritory": r = _find_preferred_enemy(c, c.territory, c.territory_r)
			"RandomTerritoryDirector": r = _random_territory_director(c, dt)
			"HoldTerritory": r = _hold_territory(c, dt)
			"Idle": r = _idle(c)
			"GatherResource": r = _gather_resource(c, dt)
			"SubGatherResource": r = _sub_gather_resource(c)
			_: r = 0
		if r == 0:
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
	for r in sim.resources:
		var dx := F32.sub(r.pos.x, c.pos.x)
		var dy := F32.sub(r.pos.y, c.pos.y)
		var d := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
		if r.attached == 0 and d < bd and r.cat == 0 and r.alive:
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
	var pool: Array = sim.resources.duplicate() if free else []
	pool.sort_custom(func(a, b): return [a.cell.y, a.cell.x, a.cell_seq] < [b.cell.y, b.cell.x, b.cell_seq])
	for r in pool:
		if not r.alive or r.cat == 1:
			continue
		if r.cat == 2 and not ant and GameData.num(sim.game.resources[r.kind], "Value", 0.0) < 1.0:
			continue  # bugs skip artifacts (the bool argument: definition type != 1)
		var dx := F32.sub(r.pos.x, c.pos.x)
		var dy := F32.sub(r.pos.y, c.pos.y)
		if not (F32.mla(F32.mul(dx, dx), dy, dy) < F32.mul(reach, reach)):
			continue
		var g := _entity(r.get("group", 0))
		if not g.is_empty() and int(GameData.num(sim.game.resources[r.kind], "Weight", 0.0)) <= g.strength:
			continue  # already carried by enough ants
		found = r
		break
	if found.is_empty():
		c.seeking = false
		_input(c, "notFoundResource")
	else:
		# (healing resources, ResourceDefinition+0x34, are only taken while the hive is hurt: not ported)
		c.target = found.id
		c.cool6c = 0.0  # SetAttackTarget
		c.has_wp = false
		_input(c, "foundResource")
	return 1


## CreepSimulator::FindEnemyToFleeFrom -> Simulator::FindCreepToFleeFrom: a worker turns home from any
## living enemy creep within its EnemySearchRadius; with "worker_upgrade2" (Courage) only from Scary ones
## (def+0x10). First in the cell system's order.
func _find_enemy_to_flee_from(c: Dictionary) -> int:
	var R: float = c.cd.search_radius
	var mask := int(c.cd.target_mask)
	# the flag FindCreepToFleeFrom gets: any enemy, unless a gatherer (def+8 == 1) has the Courage upgrade
	var any := int(c.cd.owner) != 1 or not "worker_upgrade2" in sim.game.upgrades
	var cands: Array = []
	for o in sim.creeps:
		if o == c or o.fresh or not o.get("alive", true) or o.get("zombie", false) or (int(o.cd.group) & mask) == 0:
			continue
		if not any and String(o.def.get("Scary", "false")) != "true":
			continue
		var dx := F32.sub(o.pos.x, c.pos.x)
		var dy := F32.sub(o.pos.y, c.pos.y)
		var rr := F32.add(R, o.radius)
		if F32.add(F32.mul(dx, dx), F32.mul(dy, dy)) < F32.mul(rr, rr):
			cands.append(o)
	if cands.is_empty():
		_input(c, "notFoundEnemy")
		return 1
	cands.sort_custom(func(a, b): return [a.cell.y, a.cell.x, a.cell_seq] < [b.cell.y, b.cell.x, b.cell_seq])
	c.target = cands[0].id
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
func _find_preferred_enemy(c: Dictionary, centre = null, radius := -1.0) -> int:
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
			_input(c, "foundEnemy")
			return 1
	_input(c, "notFoundEnemy")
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
			var dx := F32.sub(c.pos.x, c.wp.x)
			var dy := F32.sub(c.pos.y, c.wp.y)
			if F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy)) >= 4.0:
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
	var a: float = F32.add(c.rot, F32.mul(dt, c.turn_speed)) if sign > 0.0 else F32.sub(c.rot, F32.mul(dt, c.turn_speed))
	var tx := F32.mla(c.pos.x, F32.cosf(a), FAR)
	var ty := F32.mla(c.pos.y, F32.sinf(a), FAR)
	_update_position_and_rotation(c, dt, tx, ty, F32.mul(_move_speed(c), dt), 0.0)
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
	if max_turn > absf(delta):
		dx = F32.cosf(goal)
		dy = F32.sinf(goal)
	else:
		var s := max_turn if delta > 0.0 else (-max_turn if delta < 0.0 else 0.0)
		var a := F32.add(s, c.rot)
		dx = F32.cosf(a)
		dy = F32.sinf(a)
	if _can_attack_object(c, t):
		_input(c, "atTarget")
		return 0
	if _move_away_from_obstacle(c, dt) != 0 or _move_inside_world(c, dt) != 0:
		return 0
	_update_position_and_rotation(c, dt, F32.mla(c.pos.x, dx, FAR), F32.mla(c.pos.y, dy, FAR), F32.mul(_move_speed(c), dt), 0.0)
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


## CreepSimulator::Attack: hit the target when Simulator::AttackTarget allows it, otherwise close in on it.
func _attack(c: Dictionary, dt: float) -> int:
	var t := _entity(c.target)
	c.on_path = false
	var step := F32.mul(_move_speed(c), dt)
	if t.is_empty():
		_input(c, "targetLost")
		return 0
	if _attack_target(c, t, dt):
		return 0
	# No territory (definition+0x64 = 0) and definition byte +0xd = 0 for the bugs ported so far.
	_update_position_and_rotation(c, dt, t.pos.x, t.pos.y, step, 0.0)
	return 0


## Simulator::AttackTarget: in range and facing it, no cooldown left: start the cooldown (AttackDelayTime),
## aim (two draws from a copy of the randomizer) and hit (Simulator::HitTarget). Warm-up and ammunition are 0 for
## the bugs ported so far.
func _attack_target(c: Dictionary, t: Dictionary, dt: float) -> bool:
	if not _can_attack_object(c, t):
		return false
	c.has_wp = false
	if c.cool68 > 0.0 or c.cool70 > 0.0:
		return true
	if c.cool6c < c.warmup:
		trigger_animation(c, String(c.def.get("AttackAnimation", "attack")))
		c.cool6c = F32.add(c.cool6c, dt)
		return true
	trigger_animation(c, String(c.def.get("AttackAnimation", "attack")))
	c.cool6c = 0.0
	c.cool68 = c.attack_delay
	var dmg: float = c.resource_damage if t.has("kind") else c.attack_damage
	# Simulator::Aim copies the shared randomizer onto the stack and draws from the copy, so the shared
	# state does not advance (oracle: the global (z, w) is unchanged across the two NextFp calls).
	var half := F32.mul(c.inaccuracy, -0.5)
	var aim := Randomizer.new()
	aim.set_state(sim.rng.z, sim.rng.w)
	var _ax := F32.add(F32.add(half, t.pos.x), aim.next_fp_scale(c.inaccuracy))
	var _ay := F32.add(F32.add(half, t.pos.y), aim.next_fp_scale(c.inaccuracy))
	sim.hit_target(c, t, dmg)
	return true


# --- shared movement ----------------------------------------------------------------------------------------

func _move_speed(c: Dictionary) -> float:
	var k := 1.0
	if c.get("carrying", 0) != 0:
		var r := _entity(c.carrying)
		if not r.is_empty():
			k = GameData.num(sim.game.resources[r.kind], "CarrySpeedMultiplier", 1.0)  # ResourceDefinition+0x14
	return F32.mul(F32.mul(c.speedmul, c.move_speed), k)


static func _safe_normalized(x: float, y: float) -> Vector2:
	var l := F32.sqrt32(F32.mla(F32.mul(x, x), y, y))
	if l > 0.0:
		return Vector2(F32.div(x, l), F32.div(y, l))
	return Vector2.ZERO


## CreepSimulator::UpdatePositionAndRotation: step towards (tx, ty); the heading becomes the step's
## direction (or the direction to an attackable target); the sprite then turns towards the heading.
## Returns 1 when it arrived (or is within stop_dist).
func _update_position_and_rotation(c: Dictionary, dt: float, tx: float, ty: float, step: float, stop_dist: float) -> int:
	var step_in := step
	var x: float = c.pos.x
	var y: float = c.pos.y
	var vx := F32.sub(tx, x)
	var vy := F32.sub(ty, y)
	var l := F32.sqrt32(F32.mla(F32.mul(vx, vx), vy, vy))
	var dx := 0.0
	var dy := 0.0
	if l > 0.0:
		dx = F32.div(vx, l)
		dy = F32.div(vy, l)
	if dx == 0.0 and dy == 0.0:
		dx = F32.cosf(c.rot)
		dy = F32.sinf(c.rot)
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
		_set_position(c, Vector2(F32.mla(x, step, dx), F32.mla(y, step, dy)))
		if not subs.is_empty():
			var carried := _entity(c.carrying)
			if not carried.is_empty():
				carried.rot = c.rot
			c.outline_rot = c.rot  # +0xd4
			for i in subs.size():
				var sc := _entity(subs[i])
				if sc.is_empty():
					continue
				sc.pos = sub_creep_position(c, i)
				sc.heading = c.rot
				sc.path_pos = c.path_pos
	var t := _entity(c.target)
	if not t.is_empty() and _can_attack_object(c, t):
		var n := _safe_normalized(F32.sub(t.pos.x, x), F32.sub(t.pos.y, y))
		c.heading = F32.get_angle(n.x, n.y)
	else:
		c.heading = F32.get_angle(dx, dy)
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
	if name in ANIM_WAYS.get(cur, []):
		c.anim = "idle" if name == "done" else name


## Creep::SetPosition: a group carries its piece along.
func _set_position(c: Dictionary, p: Vector2) -> void:
	c.pos = p  # GameObject::SetPosition: the carried piece follows later, see update()


## CreepSimulator::UpdateTargetRotation
func _update_target_rotation(c: Dictionary, dt: float) -> int:
	var r := F32.fmodf(c.rot, F32.TWO_PI)
	if r < 0.0:
		r = F32.add(r, F32.TWO_PI)
	var delta := F32.smallest_angle_delta(r, c.heading)
	var ad := absf(delta)
	var turn: float = F32.mul(dt, c.rot_speed_fast) if ad > 0.7853981852531433 else F32.mul(dt, c.rot_speed)

	if F32.mul(turn, 1.0099999904632568) >= ad:
		c.rot = c.heading
		return 0
	var s := turn if delta > 0.0 else (-turn if delta < 0.0 else 0.0)
	var nr := F32.fmodf(F32.add(s, r), F32.TWO_PI)
	if nr < 0.0:
		nr = F32.add(nr, F32.TWO_PI)
	c.rot = nr
	return 1


## Simulator::FindCreepPushingCreep: among the creeps whose circle touches this one's (radius x 0.65;
## CellSystem::GetCellObjects), the one with the smallest distance / its mass pushes it away, harder the
## deeper they overlap and the heavier the pusher. The caller moves the creep by push * dt.
## (The grid's visiting order only matters for exact ties; here it is the creep list's order.)
func _find_creep_pushing_creep(me: Dictionary) -> Vector2:
	const K := 0.6499999761581421
	var mx: float = me.pos.x
	var my: float = me.pos.y
	var mr := F32.mul(me.radius, K)
	var best_d := 3.4028234663852886e+38
	var best_ratio := 3.4028234663852886e+38
	var sum_r := 0.0
	var px := 0.0
	var py := 0.0
	var pmass := 0.0
	for o in sim.creeps:
		# not by an ant in a group, nor between two creeps both out on a trail (+0x90)
		if o == me or o.in_group or (o.on_path and me.on_path) or o.get("zombie", false):
			continue
		var ox: float = o.pos.x
		var oy: float = o.pos.y
		var qx := F32.sub(ox, mx)
		var qy := F32.sub(oy, my)
		var reach := F32.add(mr, o.radius)
		if not (F32.add(F32.mul(qx, qx), F32.mul(qy, qy)) < F32.mul(reach, reach)):
			continue
		var orr := F32.mul(o.radius, K)
		# CalculatePush
		var d := F32.sqrt32(F32.mla(F32.mul(qx, qx), qy, qy))
		# CalculatePush: a mass-less pusher (a worker_group) has ratio 0 and wins, and then pushes with
		# strength 0, i.e. it cancels the push (oracle row 5439, worker 359 next to group 455)
		var ratio := F32.div(d, o.mass) if o.mass > 0.0 else 0.0
		if ratio < best_ratio:
			best_d = d
			best_ratio = ratio
			sum_r = F32.add(mr, orr)
			px = ox
			py = oy
			pmass = o.mass
	# Then every living hive, as a circle of radius 35 and mass 7 (when CreepDefinition byte +0x11 is set:
	# 1 for the firebeetle and the ladybug in the oracle). A hive usually wins the smallest distance / mass
	# and, being far, cancels the push.
	if me.get("pushed_by_hives", true) and not sim.hive.is_empty() and sim.hive.alive:
		var hx: float = sim.hive.pos.x
		var hy: float = sim.hive.pos.y
		var qx := F32.sub(hx, mx)
		var qy := F32.sub(hy, my)
		var d := F32.sqrt32(F32.mla(F32.mul(qx, qx), qy, qy))
		var ratio := F32.div(d, 7.0)
		if ratio < best_ratio:
			best_d = d
			best_ratio = ratio
			sum_r = F32.add(mr, 35.0)
			px = hx
			py = hy
			pmass = 7.0
	var dx := F32.sub(mx, px)
	var dy := F32.sub(my, py)
	var l := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
	var nx := 0.0
	var ny := 0.0
	if l > 0.0:
		ny = F32.div(dy, l)
		nx = F32.div(dx, l)
	if nx == 0.0 and ny == 0.0:
		nx = 1.0
	var f := F32.div(best_d, sum_r)
	if f < 0.0:
		f = 0.0
	if f > 1.0:
		f = 1.0
	var m: float = me.mass
	var k := F32.mul(F32.mls(1.0, f, f), 40.0)
	var strength := F32.mul(k, F32.div(pmass, F32.mul(F32.add(pmass, m), m)))
	if strength < 5.0:
		return Vector2.ZERO
	return Vector2(F32.mul(nx, strength), F32.mul(ny, strength))


# --- targets ------------------------------------------------------------------------------------------------

func _entity(id: int) -> Dictionary:
	if not sim.hive.is_empty() and sim.hive.id == id and sim.hive.get("alive", true):
		return sim.hive
	for r in sim.resources:
		if r.id == id:
			return r
	# a creep made this update is not found yet (oracle: worker 48 still walks to the body part in the
	# update worker 47's group was made, and turns to its place in the group one update later)
	for c in sim.creeps:
		if c.id == id:
			# nor one killed this update (oracle row 4848: a soldier whose target another ant killed earlier
			# in the update loses it at once)
			return {} if c.fresh or c.get("zombie", false) else c
	return {}


## Simulator::CanAttackObject: IsAttackable (alive; hives and resources always; creeps by group masks,
## not needed yet), ObjectWithinRange (centre distance <= target radius + AttackRadius), then facing it
## within pi / 8 (MathTools::AngleWithinSegment, def+0xf0 = 8 segments).
func _can_attack_object(c: Dictionary, t: Dictionary) -> bool:
	var dx := F32.sub(t.pos.x, c.pos.x)
	var dy := F32.sub(t.pos.y, c.pos.y)
	var dist := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
	if F32.add(float(t.get("radius", 0.0)), c.attack_radius) < dist:
		return false
	var seg := F32.div(F32.PI_F, 8.0)
	if seg >= F32.PI_F:
		return true
	var delta := F32.smallest_angle_delta(c.rot, F32.get_angle(dx, dy))
	return F32.add(seg, 9.999999747378752e-06) >= absf(delta)
