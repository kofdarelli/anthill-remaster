## The unit upgrades (GameData/upgrades.xml, UpgradeDefinitionTable: Name, RequiredUpgrade, Title, Description,
## UnitName, Cost (+0x14), Effect (+0x18)) and what owning them does to the game: CreepDefinitionTable::UpdateOverrides
## (0x2a89b0) and ProjectileDefinitionTable::UpdateOverrides (0x378ef0), which World::InitializeStep1 runs when a level
## is made, rewrite the unit definitions the level then reads:
##
##   worker_upgrade0  Speed       MoveSpeed (def+0x7c) x Effect (1.3)
##   worker_upgrade1  Backbone    Strength (def+0x70, int) x Effect (2): fewer ants carry a heavy piece
##   worker_upgrade2  Courage     no definition change: CreepSimulator::FindEnemyToFleeFrom then flees only from
##                                 Scary creeps (def+0x10)
##   soldier_upgrade0 Brutality   AttackDamage (def+0x94) x Effect (1.5)
##   soldier_upgrade1 Toughness   Health (def+0x8c) x Effect (1.5)
##   soldier_upgrade2 Grenades    DeathExplosionType "death_bomb_small", DeathExplosionDamage 150, Radius 40,
##                                 DeathExplosionDamageGroup 20 (def+0xcc..0xdc)
##   bomber_upgrade0  Evasion     EvasionChance (def+0xb8) = Effect (0.25)
##   bomber_upgrade1  Carpet      read by CreepSimulator::FlyBomb (more bombs per run)
##   bomber_upgrade2  Burn        the bombs leave burners where they land (ProjectileDefinitionTable's follow-ups)
##   spitter_upgrade0 Rapid Fire  AttackDelayTime (def+0x98) x Effect (0.5), also for spitter_bunker
##   spitter_upgrade1 Goo         SlowEffect (def+0xbc) = Effect (0.17), also for spitter_bunker
##   spitter_upgrade2 Splash      DamageSplashRadius (def+0xf8) = Effect (32), also for spitter_bunker
##
## Ported into the simulation: Speed, Backbone, Courage, Brutality, Toughness (the units that run in the port). The
## spitter's, bomber's and the grenade's values are written into the definitions the same way, for when those units,
## projectiles and death explosions are ported.
class_name Upgrades
extends RefCounted

const UNITS := ["worker", "soldier", "spitter", "bomber"]

static var _table: Dictionary = {}
static var _order: Array = []


## name -> {name, required, title, description, unit, cost, effect (String, "" when absent)}
static func table() -> Dictionary:
	if _table.is_empty():
		var x := XmlNode.load_json(LevelData.data_dir().path_join("xml/GameData/upgrades.json"))
		for u in x.children:
			var d := {"name": "", "required": "", "title": "", "description": "", "unit": "", "cost": 0, "effect": ""}
			for c in u.children:
				var v: String = c.text.strip_edges()
				match c.tag:
					"Name": d.name = v
					"RequiredUpgrade": d.required = v
					"Title": d.title = v
					"Description": d.description = v
					"UnitName": d.unit = v
					"Cost": d.cost = int(v)
					"Effect": d.effect = v
			_table[d.name] = d
			_order.append(d.name)
	return _table


static func get_def(name: String) -> Dictionary:
	return table().get(name, {})


## CreepDefinitionTable::UpdateOverrides on the port's unit table (GameData.creeps: element texts or numbers);
## owned: the names of the upgrades bought. Values stay float32 as the original's fields are.
static func apply(game: GameData, owned: Array) -> void:
	game.upgrades = owned.duplicate()
	apply_projectiles(game, owned)
	var has := func(n: String) -> bool: return n in owned
	var eff := func(n: String) -> float: return F32.r(float(String(get_def(n).get("effect", "0"))))
	for type in game.creeps.keys():
		var d: Dictionary = game.creeps[type]
		match String(type):
			"worker":
				if has.call("worker_upgrade0"):
					d["MoveSpeed"] = F32.mul(GameData.num(d, "MoveSpeed", 0.0), eff.call("worker_upgrade0"))
				if has.call("worker_upgrade1"):
					# Variant::AsInt of "2" times the int field
					d["Strength"] = int(eff.call("worker_upgrade1")) * worker_strength_of(d)
			"soldier":
				if has.call("soldier_upgrade0"):
					d["AttackDamage"] = F32.mul(GameData.num(d, "AttackDamage", 0.0), eff.call("soldier_upgrade0"))
				if has.call("soldier_upgrade1"):
					d["Health"] = F32.mul(GameData.num(d, "Health", 0.0), eff.call("soldier_upgrade1"))
				if has.call("soldier_upgrade2"):
					d["DeathExplosionType"] = "death_bomb_small"
					d["DeathExplosionDamage"] = 150.0
					d["DeathExplosionRadius"] = 40.0
					d["DeathExplosionDamageGroup"] = 20
			"bomber":
				if has.call("bomber_upgrade0"):
					d["EvasionChance"] = eff.call("bomber_upgrade0")
			"spitter", "spitter_bunker":
				if has.call("spitter_upgrade0"):
					d["AttackDelayTime"] = F32.mul(GameData.num(d, "AttackDelayTime", 0.0), eff.call("spitter_upgrade0"))
				if has.call("spitter_upgrade1"):
					d["SlowEffect"] = eff.call("spitter_upgrade1")
				if has.call("spitter_upgrade2"):
					d["DamageSplashRadius"] = eff.call("spitter_upgrade2")


## ProjectileDefinitionTable::UpdateOverrides (0x378ef0): the table is rebuilt; with Burn (bomber_upgrade2) the
## follow-up (+0x28) of bomber_bomb is "bomber_burner" and of bomber_bomb_small "bomber_burner_small"
## (Simulator::UpdateProjectile makes it where the bomb lands), else none.
static func apply_projectiles(game: GameData, owned: Array) -> void:
	var burn := "bomber_upgrade2" in owned
	for k in [["bomber_bomb", "bomber_burner"], ["bomber_bomb_small", "bomber_burner_small"]]:
		if game.projectile_defs.has(k[0]):
			var d: Dictionary = game.projectile_defs[k[0]].duplicate()
			d["follow_up"] = k[1] if burn else ""
			game.projectile_defs[k[0]] = d


## CreepDefinition+0x70 (Strength, an int; 1 when the XML has none: Simulator::GetWorkerStrength reads it).
static func worker_strength_of(d: Dictionary) -> int:
	return int(GameData.num(d, "Strength", 1.0))
