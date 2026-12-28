## The way through the campaign, headless, through main.gd with real taps (nothing saved to user://): from a new
## install every level of the maps is won in turn (sim.won set and a score given), only ever starting levels that are
## open; each territory must open when its UnlockedByLevel is won, by a tap on its minimap, and its first level must
## start by a tap. Then Infinity's level, a save written before this rule was ported, and the reset.
##   godot --headless --audio-driver Dummy --path game -s res://tests/campaign_unlock.gd
extends SceneTree

const GATES := {"map1": "level6", "map2": "level13", "map4": "level20"}  # territories.xml, UnlockedByLevel
var main: Node
var fails := 0


func check(what: String, ok: bool) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func run(n: int) -> void:
	for i in n:
		main._physics_process(0.0)


func tap(p: Vector2) -> void:
	main.pending.append(["Began", [p]])
	main._physics_process(0.0)
	main.pending.append(["Ended", [p]])
	main._physics_process(0.0)


## The campaign menu made anew, as Back from the upgrades menu makes it.
func campaign() -> CampaignScreens:
	main.flow.current_territory = -1
	main.flow._start_campaign_menu()
	run(120)
	return main.flow.campaign


## Taps territory `i`'s minimap, then its level button `k`; true when that level is running.
func start_by_taps(i: int, k: int) -> bool:
	var c := campaign()
	tap(c.screen.menu.item_box("button_minimap%d" % i).get_center())
	run(90)
	if i == 3:  # one level: no map between
		var inf: bool = main.sim != null and main.level_name == "level99"
		if inf:
			_infinity_end()
		return inf
	if c.map == null:
		return false
	var lv: String = c.map.levels[k]
	tap(c.sub.menu.item_box("button_" + lv).get_center())
	run(60)
	var ok: bool = main.sim != null and main.level_name == lv
	if main.sim != null:
		main._leave()
		run(120)
	return ok


## Infinity ends with its hive: the score is kept, gives no star, and Exit leads to the campaign menu.
func _infinity_end() -> void:
	run(60)
	main.sim.score = 777
	main.sim.core.hive_destroyed_update = main.sim.update_count
	run(90)
	var m: MenuScreen = main.menus.open()
	check("Infinity ends on the game over menu with its score", m != null and m.labels.label_messagetitle[1] == "Score: 777")
	check("its best score is kept, without a star", main.save.best_score("level99") == 777 and main.save.stars("level99") == 0)
	tap(m.menu.item_box("button_close").get_center())
	run(200)
	check("Exit leads back to the campaign menu", main.sim == null and main.flow.current == main.flow.campaign.screen
		and main.flow.campaign.sub == null)


## A win is kept as the won screen comes, before any button.
func _won_screen() -> void:
	main._start_level("level0")
	run(60)
	main.sim.won = true
	main.sim.score = 500
	run(5)
	check("the win is saved as soon as its screen shows", main.save.best_score("level0") == 500 and main.save.is_unlocked("level1"))
	main._leave()
	run(120)
	main.save.reset_progress()


func _initialize() -> void:
	main = load("res://main.gd").new()
	get_root().add_child(main)
	if main.save == null:
		main._ready()
	var save: SaveData = main.save
	save.persist = false
	save.unlocked = {"level0": true}
	save.best = {}
	save.upgrades = []
	save.seen = {"UpgradeHelpShown": true}
	save.cheats = {"stars_tier1": false, "stars_tier2": false}
	Pc.persist = false
	for i in 900:  # past the logos and the boot's loading menu
		run(1)
		if main.flow.current != null and main.flow.current.name == "menu_main":
			break
	run(60)
	var camp := Campaign.get_campaign()
	check("New! on Infinity only, on a new install", save.territory_new("map3") and not save.territory_new("map4"))
	check("Infinity's level starts by taps on a new install", start_by_taps(3, 0))
	check("its New! goes once played", not save.territory_new("map3"))
	_won_screen()
	for m in GATES:
		check("%s closed on a new install" % m, not start_by_taps(int(m.right(1)), 0))
	for t in camp.territories:
		if t.name in ["map3", "map6"]:  # Infinity; the free version's own map, not in this version's menus
			continue
		var i := int(String(t.name).right(1))
		check("%s opens and its first level starts by taps" % t.name, start_by_taps(i, 0))
		var shut := campaign()
		shut._open_territory(i)
		run(60)
		var small := []
		for lv in t.levels:
			var box: Rect2 = shut.sub.menu.item_box("button_" + lv)
			if box.size.x < 40 or box.size.y < 20 or not shut.sub.buttons.has("button_" + lv):
				small.append(lv)
		check("every level of %s has its button %s" % [t.name, small], small.is_empty())
		var stuck := []
		for lv in t.levels:
			if not save.is_unlocked(lv):
				stuck.append(lv)
				continue
			for m in GATES:
				if GATES[m] == lv:
					check("%s still closed before %s is won" % [m, lv], not save.territory_open(m))
			if t.levels.find(lv) > 0 and not start_by_taps(i, t.levels.find(lv)):
				stuck.append(lv)
			save.level_won(lv, 1000)
		check("every level of %s could be reached %s" % [t.name, stuck], stuck.is_empty())
	# a player who won the first map with a version before this rule: the save holds the scores and the old unlocks
	save.unlocked = {}
	save.best = {}
	for k in 7:
		save.unlocked["level%d" % k] = true
		save.best["level%d" % k] = 1000
	check("an older save with the first map won opens the second", start_by_taps(1, 0))
	save.reset_progress()
	check("Reset closes the second map again", not start_by_taps(1, 0))
	print("CAMPAIGN OK" if fails == 0 else "CAMPAIGN FAILS: %d" % fails)
	main.queue_free()
	quit(0 if fails == 0 else 1)
