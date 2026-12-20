## A bot that plays a level through the simulator's own commands (the layer tests/replay_play.gd's "commands" mode
## feeds: ConstructTrail, CancelCreepTrail, TryBuyAnt, the tutorial's "next" and inputs), by simple rules:
##   - worker trails from the hive to the closest food (pools, pieces to carry), at most MAX_WORKER_TRAILS, a trail whose
##     food is gone is taken back;
##   - one soldier trail and one spitter trail (when the unit is enabled) to the enemy closest to the hive, laid again
##     when that enemy has moved away from the trail's end or died;
##   - ants bought whenever the food allows: workers first (up to 4 per worker trail), then soldiers and spitters in turn;
##   - the tutorial: "next" when its button is up and the step waits for it, an ant of the kind a step waits to see
##     bought (worker_bought ...), and after a second in a step the player signals it waits for (scrolled, zoomed, the trail menu's, yes/no);
##   - airstrikes: whenever a bomber is home, one is ordered at the creep a step waits to see dead (<name>_dead), else
##     at the enemy closest to the hive (TryOrderAirstrike); a step waiting for sent_bomber gets one at that enemy.
## It plays until the level is won or lost, or the time limit (default 30 game minutes; level99, Infinity, 10 minutes).
##
##   Godot --headless --audio-driver Dummy --path game -s res://tests/bot.gd -- level5 [max_seconds]
##
## Prints one line: "BOT <level>: won|lost|time limit after <s> s, score .., food .., ants bought {..}, trails ..,
## missing [..]" (missing: machine instructions and projectile kinds reached that are not ported). Exit code 0.
extends SceneTree

const MAX_WORKER_TRAILS := 2
const STEP := 32.0  # spacing of the drawn trail's points (the recordings' trails: about 32)
const PLAYER_SIGNALS := ["scrolled", "zoomed", "trail_menu_shown", "trail_menu_done", "trail_selected",
	"trail_deselected", "trail_cancelled", "yes"]

var sim: Simulator
var trails := {}  # trail id -> {"kind", "end": Vector2, "target": entity id}
var bought := {}
var built := 0
var step_seen := ""
var step_frames := 0
var airstrikes := 0


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var level_name: String = args[0] if args.size() > 0 else "level1"
	var max_s := float(args[1]) if args.size() > 1 else (600.0 if level_name == "level99" else 1800.0)
	var game := GameData.load_all()
	var level := LevelData.load_level(level_name, game)
	if level == null:
		print("BOT %s: no such level" % level_name)
		quit(2)
		return
	var rng := Randomizer.new()
	var rs: Dictionary = level.geo.get("rand_level_ctor", {"z": 1, "w": 2})
	rng.set_state(int(rs.z), int(rs.w))
	sim = Simulator.new(level, rng)
	sim.load_level()
	sim.update()
	var frames := int(max_s * 60.0)
	var result := "time limit"
	var i := 0
	while i < frames:
		sim.events.clear()
		_tutorial()
		if i % 60 == 30 and sim.update_count >= Simulator.HOLD_UPDATES:
			_play()
		sim.update()
		i += 1
		if sim.won:
			result = "won"
			break
		if sim.hive_destroyed_update >= 0:
			result = "lost"
			break
	print("BOT %s: %s after %.1f s, score %d, food %d, ants bought %s, trails built %d, airstrikes %d, creeps made up to id %d, wave %d, tutorial step '%s', missing %s" % [
		level_name, result, i / 60.0, sim.score, sim.food, bought, built, airstrikes, sim.next_id, sim.spawns.wave_index, sim.tutorial.step if sim.tutorial.running else "", sim.missing_instructions.keys()])
	quit(0)


func _tutorial() -> void:
	var t := sim.tutorial
	if not t.running:
		return
	if t.step != step_seen:
		step_seen = t.step
		step_frames = 0
	step_frames += 1
	var ways: Array = t.steps.get(t.step, {}).get("transitions", [])
	for w in ways:
		if w[0] == "done" and t.next_enabled() and step_frames % 30 == 0:
			sim.command(["next"])
		elif w[0] in PLAYER_SIGNALS and step_frames == 60:
			sim.command(["input", w[0]])
		elif (w[0] == "sent_bomber" or String(w[0]).ends_with("_dead")) and step_frames % 30 == 0:
			_airstrike(String(w[0]).trim_suffix("_dead") if String(w[0]).ends_with("_dead") else "")
		elif String(w[0]).ends_with("_bought") and step_frames % 30 == 0:
			var kind := String(w[0]).trim_suffix("_bought")  # the step waits for the player to buy this kind
			if sim.game.creeps.has(kind) and sim.unit_enabled(kind):
				var before: int = sim.food
				sim.command(["TryBuyAnt", kind])
				if sim.food < before:
					bought[kind] = int(bought.get(kind, 0)) + 1


func _play() -> void:
	var hive: Dictionary = sim.hive
	if hive.is_empty() or not hive.alive:
		return
	var hp: Vector2 = hive.pos
	# take back trails whose target is gone
	for id in trails.keys():
		var tr: Dictionary = trails[id]
		var gone: bool = sim.entity(int(tr.target)).is_empty() or not sim.entity(int(tr.target)).get("alive", true)
		var moved := false
		if tr.kind != "worker" and not gone:
			moved = (sim.entity(int(tr.target)).pos as Vector2).distance_to(tr.end) > 150.0
		if gone or moved:
			sim.command(["CancelCreepTrail", id])
			trails.erase(id)
	# worker trails to the closest food
	var food: Array = []
	for r in sim.resources:
		if r.alive and r.cat != 1 and not r.get("zombie", false):
			food.append(r)
	food.sort_custom(func(a, b): return hp.distance_to(a.pos) < hp.distance_to(b.pos))
	var worker_trails: Array = trails.values().filter(func(t): return t.kind == "worker")
	for r in food:
		if worker_trails.size() >= MAX_WORKER_TRAILS or not sim.unit_enabled("worker"):
			break
		if worker_trails.any(func(t): return t.target == r.id):
			continue
		var tr := _lay("worker", r.pos, r.id)
		if not tr.is_empty():
			worker_trails.append(tr)
	# fighters to the enemy closest to the hive
	var enemy := {}
	var best := INF
	for c in sim.creeps:
		if not c.get("alive", true) or c.get("zombie", false) or int(c.cd.owner) == 1 or int(c.cd.group) == 0x80:
			continue
		if int(c.cd.group) & (4 | 16) == 0:
			continue
		var d: float = hp.distance_to(c.pos)
		if d < best:
			best = d
			enemy = c
	for kind in ["soldier", "spitter"]:
		if not sim.unit_enabled(kind) or enemy.is_empty():
			continue
		if trails.values().any(func(t): return t.kind == kind):
			continue
		_lay(kind, enemy.pos, enemy.id)
	if not enemy.is_empty():
		_airstrike("")
	# buy ants
	var want_workers := 4 * worker_trails.size()
	var order: Array = []
	if sim.unit_enabled("worker") and int(sim.owned.get("worker", 0)) < want_workers:
		order.append("worker")
	for kind in ["soldier", "spitter"]:
		if sim.unit_enabled(kind) and trails.values().any(func(t): return t.kind == kind):
			order.append(kind)
	for kind in order:
		var before: int = sim.food
		sim.command(["TryBuyAnt", kind])
		if sim.food < before:
			bought[kind] = int(bought.get(kind, 0)) + 1


## TryOrderAirstrike at the living creep named `name`, else at the enemy closest to the hive (when a bomber is home).
func _airstrike(name: String) -> void:
	if sim.hive.is_empty() or int(sim.out.get("bomber", 0)) >= int(sim.owned.get("bomber", 0)):
		return
	var hp: Vector2 = sim.hive.pos
	var target := {}
	var best := INF
	for c in sim.creeps:
		if not c.get("alive", true) or c.get("zombie", false) or int(c.cd.owner) == 1 or int(c.cd.group) == 0x80:
			continue
		if name != "":
			if String(c.get("name", "")) == name:
				target = c
				break
			continue
		if int(c.cd.group) & (4 | 16) == 0:
			continue
		var d: float = hp.distance_to(c.pos)
		if d < best:
			best = d
			target = c
	if target.is_empty():
		return
	sim.command(["TryOrderAirstrike", target.pos.x, target.pos.y])
	airstrikes += 1


## A trail of points STEP apart from the hive's edge to `to`.
func _lay(kind: String, to: Vector2, target: int) -> Dictionary:
	var hp: Vector2 = sim.hive.pos
	var d := hp.distance_to(to)
	if d < 80.0:
		return {}
	var dir := (to - hp) / d
	var pts: Array = []
	var s := 40.0
	while s < d:
		var p := hp + dir * s
		pts.append([p.x, p.y])
		s += STEP
	pts.append([to.x, to.y])
	if pts.size() < 2:
		return {}
	sim.command(["ConstructTrail", kind, int(sim.hive.id), pts])
	var id: int = int(sim.trail_sim.creep_trails[-1].id)
	trails[id] = {"kind": kind, "end": to, "target": target}
	built += 1
	return trails[id]
