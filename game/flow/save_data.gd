## The player's progress, kept on this computer only (user://progress.json; nothing is sent anywhere): the levels
## unlocked, the best score of each level (the original's SessionSystem::GetScore, which the won screen's star tiers
## and the map's stars read; the online leaderboard it also fed is gone), and the cheat options that stand in for what
## the original sold (owner's decision, docs/DECISIONS.md): off unless switched on.
##
## A level is open when it is the first one (level0) or a won level names it in its Connections
## (GameData/territories.xml, SessionSystem's unlocking). Stars are the star tiers a best score reaches.
class_name SaveData
extends RefCounted

const VERSION := 1

var path := "user://progress.json"
var unlocked := {"level0": true}
var best := {}  # level name -> best score
var cheats := {"stars_tier1": false, "stars_tier2": false}  # the two star packs the shop sold
var upgrades: Array = []  # the upgrades bought, in the order bought (SessionSystem+0x18)
var persist := true  # false in tests: nothing written
## Settings the original kept in its SettingsHandler beside the progress: "UpgradeHelpShown" (the upgrades menu's
## first-visit help was shown; UpgradeMenu::OnIntroEnded). A reset of the progress keeps them.
var seen := {}


static func load_from(p: String) -> SaveData:
	var s := SaveData.new()
	s.path = p
	if FileAccess.file_exists(p):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
		if d is Dictionary:
			for k in d.get("unlocked", []):
				s.unlocked[String(k)] = true
			for k in d.get("best", {}):
				s.best[String(k)] = int(d.best[k])
			for k in d.get("cheats", {}):
				s.cheats[String(k)] = bool(d.cheats[k])
			for k in d.get("upgrades", []):
				if Upgrades.table().has(String(k)) and not String(k) in s.upgrades:
					s.upgrades.append(String(k))
			for k in d.get("seen", {}):
				s.seen[String(k)] = bool(d.seen[k])
	return s


func save() -> void:
	if not persist:
		return
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("cannot write " + path)
		return
	f.store_string(JSON.stringify({"version": VERSION, "unlocked": unlocked.keys(), "best": best, "cheats": cheats, "upgrades": upgrades, "seen": seen}, "  "))
	f.close()


func is_unlocked(level: String) -> bool:
	return unlocked.has(level)


## The level's state as MapMenu reads it (Location+0x14): 0 locked, 1 open, 2 cleared (won at least once).
func state(level: String) -> int:
	if best.has(level):
		return 2
	return 1 if is_unlocked(level) else 0


func best_score(level: String) -> int:
	return int(best.get(level, 0))


## The stars a level shows: the tiers its best score reaches (the first tier, 0, needs a win: best > 0).
func stars(level: String) -> int:
	var lv: Dictionary = Campaign.get_campaign().levels.get(level, {})
	var b := best_score(level)
	if b <= 0:
		return 0
	var n := 1
	for th in lv.get("tiers", []):
		if float(th) <= float(b):
			n += 1
	return n


## The stars the cheats add on top of the stars won by play: the shop's two packs (menu_upgrades_buystars_button1,
## button2: 20 and 45 stars; SessionSystem::GetBonusStars reads the BoughtStarsTier1 / Tier2 settings the same way).
func bonus_stars() -> int:
	return (20 if cheats.get("stars_tier1", false) else 0) + (45 if cheats.get("stars_tier2", false) else 0)


## The original Options menu's Reset progress (Menus::ResetProgress -> SessionSystem::CheatResetProgress): the levels
## and their scores and the upgrades bought go back to a new install's; the shop's star packs (here the cheats) stay.
func reset_progress() -> void:
	unlocked = {"level0": true}
	best = {}
	upgrades = []
	save()


## A won level: its best score and the levels it opens (SessionSystem after GameWonMenu's Continue).
func level_won(level: String, score: int) -> void:
	if score > best_score(level) or not best.has(level):
		best[level] = maxi(score, best_score(level))
	var lv: Dictionary = Campaign.get_campaign().levels.get(level, {})
	for c in lv.get("connections", []):
		unlocked[String(c)] = true
	save()


## SessionSystem::GetUnlockedStarsCount: the stars of every level with a score, plus the bonus stars.
func unlocked_stars() -> int:
	var n := 0
	for lv in best:
		n += stars(lv)
	return n + bonus_stars()


## SessionSystem::GetUsedStarsCount: the cost of every upgrade bought.
func used_stars() -> int:
	var n := 0
	for u in upgrades:
		n += int(Upgrades.get_def(u).get("cost", 0))
	return n


## SessionSystem::GetFreeStarsCount: the upgrades menu's "Available:" number.
func free_stars() -> int:
	return unlocked_stars() - used_stars()


func has_upgrade(u: String) -> bool:
	return u in upgrades


## SessionSystem::IsAvailableUpgrade: no required upgrade, or the required one bought.
func is_available(u: String) -> bool:
	var d := Upgrades.get_def(u)
	if d.is_empty():
		return false
	return d.required == "" or d.required in upgrades


## SessionSystem::CanBuyUpgrade: not bought, available, and no more stars than are free.
func can_buy(u: String) -> bool:
	return not has_upgrade(u) and is_available(u) and int(Upgrades.get_def(u).cost) <= free_stars()


## SessionSystem::BuyUpgrade (then Save).
func buy(u: String) -> bool:
	if not can_buy(u):
		return false
	upgrades.append(u)
	save()
	return true


## SessionSystem::IsUnitIntroduced: a level with a score above 0 lists the unit in its IntroducedUnitTypes.
func is_unit_introduced(unit: String) -> bool:
	var camp := Campaign.get_campaign()
	for lv in best:
		if best_score(lv) > 0 and unit in camp.levels.get(lv, {}).get("units", []):
			return true
	return false
