## A running level, as System state 4 runs it: one step() is one System::Update (World::Input, World::Update) and
## System::Draw, returning the frame's draw list in the oracle's format. Used by the window (main.gd) and the draw-list
## tests (tests/draw_frames.gd), so both run the same frame.
##
## Per step: the frame's touches; World::Input (ui_top's pause button first, then a World menu alone, or the game's
## input); World::Update: the simulation, unless the pause menu is open (the original runs it with a zero time then;
## the port leaves it as it is); the Visualizer's frame (the World menu's update, the drawing).
class_name LevelRun
extends RefCounted

var level_name := ""
var level: LevelData
var sim: Simulator
var world: GameWorld
var vis: Visualizer
var menus: LevelMenus = null
var frame := 0
var sounds: LevelSounds
## Called after each update of the simulation, before the drawing (tests: draw_frames.gd keeps the hive alive there,
## as the oracle's scripts/immortal_hive.py does after every update).
var after_update: Callable


## The level from its start (its loading overlay, then the game); with_menus: the pause and game over menus;
## upgrades: the ones bought (World::InitializeStep1's UpdateOverrides: Upgrades.apply), none in the oracle checks.
## used_stars: SessionSystem::GetUsedStarsCount (the stars spent on upgrades), which the SpawnSystem's constructor keeps
## in +4 for Infinity mode's GroupItem MaxPlayerUpgradeLevel; 0 in the oracle checks.
static func make(name: String, with_menus := true, text := {}, upgrades: Array = [], used_stars := 0) -> LevelRun:
	var r := LevelRun.new()
	r.level_name = name
	r.vis = Visualizer.new()
	var game := GameData.load_all()
	Upgrades.apply(game, upgrades)
	r.level = LevelData.load_level(name, game)
	var rng := Randomizer.new()
	var rs: Dictionary = r.level.geo.rand_level_ctor
	rng.set_state(int(rs.z), int(rs.w))
	r.sim = Simulator.new(r.level, rng)
	r.sim.spawns.used_stars = used_stars
	r.sim.load_level()
	r.world = GameWorld.new(r.sim)
	r.sim.make_interfaces = true
	r.world.enable_ui()
	r.sim.update()
	r.sounds = LevelSounds.new(r.sim, r.level)
	if with_menus:
		r.menus = LevelMenus.new(r.vis, r.world, text if not text.is_empty() else Simulator.load_text("en"), name)
	return r


## One frame; touches: [[kind, [Vector2...]], ...] in the order they came.
func step(touches: Array = []) -> Dictionary:
	for t in touches:
		world.touch(t[0], t[1])
	sim.events.clear()
	Sound.frame = frame
	sounds.before_input()
	var gi: Dictionary = world.input_handler.gi
	if menus == null or not menus.pause_input(gi):
		world.input()
	sounds.before_update()
	var updated := menus == null or not menus.is_pause()
	if updated:
		sim.update()
		if after_update.is_valid():
			after_update.call()
	sounds.after_update(updated)
	world.input_handler.post_update(Simulator.DT)
	var d := vis.build(world, level, frame)
	frame += 1
	return d
