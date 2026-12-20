## The sound a running level makes, from what each step changed (LevelRun calls before() and after() around World::Input
## and World::Update), so that the simulation itself stays as it is (evidence B: tools/audio/oracle_sounds.py records
## each call and who made it; build/oracle/sounds/level0.jsonl, level11.jsonl):
##   - World::Start (the update that reaches Simulator.HOLD_UPDATES, level frame 53): the level's <Music> and the
##     ambience loop;
##   - Simulator::TryBuyAnt (a toolbar buy): "menu_select" when bought, "menu_error" when the food is short;
##   - TrailMenu's buttons: a kind "menu_select", cancel "menu_error"; the selected trail's delete button "menu_error";
##     the tutorial's next button "menu_select";
##   - Simulator::AttackTarget: the attacker's AttackCue (each hit restarts its cool-down, creep+0x68);
##   - CreepSimulator::ReturnAnt with a load: the resource's CollectCue, else "collect_resource";
##   - Audiolizer::EntityAdded / EntityRemoved: a creep's LoopCue loops while it lives; a creep killed (+0x91) plays
##     its KilledCue when it is removed;
##   - Simulator::NewWave (a wave after the first): "new_wave";
##   - TutorialSystem::Update: "text_blip_<speaker>" in each update that types more of the message;
##   - World::Update: the level won: StopAllLoops, StopMusic, "victory"; the game over menu: the same with "loss".
## The Visualizer plays the toolbar's own ("hive_warning", "counter") and the won screen's.
class_name LevelSounds
extends RefCounted

const BLIPS := ["text_blip_worker", "text_blip_soldier", "text_blip_spitter", "text_blip_bomber", "text_blip_queen"]

var sim: Simulator
var music := ""
var _food := 0
var _cool := {}  # creep id -> cool-down before the update
var _creeps := {}  # creep id -> the creep, alive before the update
var _loops := {}  # creep id -> its loop's handle
var _shown := 0
var _wave := 0
var _done := false  # the tutorial's "done" input already counted
var _ended := false


func _init(s: Simulator, level: LevelData) -> void:
	sim = s
	music = level.xml.value("Music", "Music/menu.mp3")
	_wave = sim.spawns.wave_index
	Sound.world_made()


## Before World::Input.
func before_input() -> void:
	_food = sim.food


## After World::Input, before World::Update: the input's buttons.
func before_update() -> void:
	var f := _food
	for e in sim.events:
		match String(e[0]):
			"TryBuyAnt":
				var cost := int(GameData.num(sim.game.creeps[e[1]], "Cost", 0.0))
				if sim.at_max(String(e[1])):
					Sound.cue("menu_error")  # the level's limit for the kind (TryBuyAnt's banner branch)
				elif f >= cost:
					f -= cost
					Sound.cue("menu_select")
				else:
					Sound.cue("menu_error")
			"TrailMenuResult":
				Sound.cue("menu_error" if e[1] == "cancel" else "menu_select")
			"Signal":
				if e[1] == "trail_cancelled":
					Sound.cue("menu_error")
	var t := sim.tutorial
	var done := t.inputs.has("done")
	if done and not _done:
		Sound.cue("menu_select")
	_done = done
	_shown = t.shown
	_creeps = {}
	_cool = {}
	for c in sim.creeps:
		_creeps[c.id] = c
		_cool[c.id] = float(c.get("cool68", 0.0))
		# a creep the input made (the ant bomber of an airstrike, TryOrderAirstrike): Audiolizer::EntityAdded then
		_start_loop(c)


## After World::Update (`updated`: it ran).
func after_update(updated: bool) -> void:
	if not updated or _ended:
		return
	var n := sim.events.size()
	_done = sim.tutorial.inputs.has("done")
	if sim.update_count == Simulator.HOLD_UPDATES:
		Sound.world_start(music)
	# the update's own calls, in their order in it: attacks, returns, removals, the new wave, the typing
	var now := {}
	for c in sim.creeps:
		now[c.id] = true
		var d: Dictionary = c.def
		if not _creeps.has(c.id):
			_start_loop(c)
		if float(c.get("cool68", 0.0)) > float(_cool.get(c.id, 0.0)) + 0.000001:
			Sound.cue(String(d.get("AttackCue", "")))
	# projectiles that arrived (their definition's cue: mortar_impact, bomb), after the creeps' attacks in the update
	for cue in sim.projectile_cues:
		Sound.cue(cue)
	for i in n:
		var e: Array = sim.events[i]
		if e[0] == "Signal" and String(e[1]).ends_with("_collected"):
			var kind := String(e[1]).trim_suffix("_collected")
			var rd: Dictionary = sim.game.resources.get(kind, {})
			Sound.cue(String(rd.get("CollectCue", "collect_resource")))
	for id in _creeps:
		if not now.has(id):
			var c: Dictionary = _creeps[id]
			if float(c.get("cool68", 0.0)) > float(_cool.get(id, 0.0)) + 0.000001:
				Sound.cue(String(c.def.get("AttackCue", "")))  # it hit, then died in the same update
			if _loops.has(id):
				Sound.stop_cue(_loops[id])
				_loops.erase(id)
			if c.get("killed", false):
				Sound.cue(String(c.def.get("KilledCue", "")))
	if sim.spawns.wave_index != _wave:
		_wave = sim.spawns.wave_index
		if _wave > 0:
			Sound.cue("new_wave")
	var t := sim.tutorial
	if t.shown > _shown and t.chr >= 0 and t.chr < BLIPS.size():
		Sound.cue(BLIPS[t.chr])
	if sim.won:
		_end("victory")
	elif sim.hive_destroyed_update >= 0 and sim.update_count >= sim.hive_destroyed_update + Visualizer.LOST_MENU_UPDATES:
		_end("loss")


## Audiolizer::EntityAdded: a creep's LoopCue loops from when it is made (once per creep).
func _start_loop(c: Dictionary) -> void:
	if not _loops.has(c.id) and String(c.def.get("LoopCue", "")) != "":
		_loops[c.id] = Sound.cue(c.def.LoopCue, true)


func _end(cue: String) -> void:
	_ended = true
	for id in _loops:  # Audiolizer::StopAllLoops (the creeps' loops; the ambience goes on)
		Sound.stop_cue(_loops[id])
	_loops = {}
	Sound.stop_music()
	Sound.cue(cue)
