## The spawn schedule: imf::Level::GetSpawnEntry / RollDeck / GetPosition at load, imf::SpawnSystem::Update
## and imf::Simulator::UpdateSpawnSystem while playing (evidence C from the machine code, checked against
## the oracle's own queue, see tests/replay.gd).
##
## At load the whole level is rolled at once: for every PreSpawn and every wave's SpawnObject, in file
## order, the deck may veto it, then count = Next(Count), t = NextFp(TimeStart), and for each of the count
## creatures a position (a random point when the Position names a rectangle area) and a time, the next
## one Interval later. All entries go into one binary heap ordered by time (std::priority_queue with
## SpawnEntryComparison: a.time > b.time). While playing, entries whose time has come move to a second
## heap, which the Simulator empties every update, creating the creatures in heap order.
class_name SpawnSystem
extends RefCounted

## SpawnEntry: {res: bool (a resource, not a creep), type, name, x, y, time}
var queue: Array = []
var due: Array = []
## Waves: [{start, end, length}] with start = the sum of the earlier waves' Time.
var waves: Array = []
var wave_index: int = 0
var time: float = 0.0
## SpawnSystem+0x18: the places of the special events' spawns made by GenerateWave (Infinity mode); drawing only:
## Simulator::UpdateSpawnSystem hands each (last first) to UserInterface::AddPointer("warning_cursor") and empties
## it. The Visualizer takes them (Visualizer._update_pointers).
var warnings: Array = []
## Diagnostics.
var errors: PackedStringArray = []

## Infinity mode (SpawnSystem with LevelDefinition+0xf8 wave groups): null when the level has no <InfinityMode>.
var inf = null
## SpawnSystem+4: SessionSystem::GetUsedStarsCount at level start (GroupItem MaxPlayerUpgradeLevel compares it).
var used_stars: int = 0
var _level: LevelData
var _rng: Randomizer


# --- std::push_heap / std::pop_heap as gnustl implements them (the order of equal times matters) -----------

static func _less(a: Dictionary, b: Dictionary) -> bool:  # SpawnEntryComparison
	return a.time > b.time


static func _push_up(h: Array, hole: int, top: int, value: Dictionary) -> void:
	var parent := (hole - 1) / 2
	while hole > top and _less(h[parent], value):
		h[hole] = h[parent]
		hole = parent
		parent = (hole - 1) / 2
	h[hole] = value


static func heap_push(h: Array, value: Dictionary) -> void:
	h.append(value)
	_push_up(h, h.size() - 1, 0, value)


static func _adjust(h: Array, hole: int, length: int, value: Dictionary) -> void:
	var top := hole
	var second := hole
	while second < (length - 1) / 2:
		second = 2 * (second + 1)
		if _less(h[second], h[second - 1]):
			second -= 1
		h[hole] = h[second]
		hole = second
	if (length & 1) == 0 and second == (length - 2) / 2:
		second = 2 * (second + 1)
		h[hole] = h[second - 1]
		hole = second - 1
	_push_up(h, hole, top, value)


static func heap_pop(h: Array) -> Dictionary:
	var first: Dictionary = h[0]
	var value: Dictionary = h[h.size() - 1]
	h[h.size() - 1] = first
	_adjust(h, 0, h.size() - 1, value)
	h.pop_back()
	return first


# --- load: Level::LoadDefinition's spawn part ----------------------------------------------------------------

## Level::GetRange for ints: "a" -> (a, a), "a|b" -> (a, b).
static func int_range(s: String) -> Array:
	var p := s.split("|")
	return [int(p[0]), int(p[p.size() - 1])]


static func float_range(s: String) -> Array:
	var p := s.split("|")
	return [F32.r(float(p[0])), F32.r(float(p[p.size() - 1]))]


func build(level: LevelData, rng: Randomizer) -> void:
	queue.clear()
	var t := 0.0
	for so in level.prespawns:
		_spawn_entry(level, rng, so, 0.0)
	for wv in level.waves:
		var length := F32.r(float(wv.time))
		waves.append({"start": t, "end": F32.add(t, length), "length": length})
		for so in wv.objects:
			_spawn_entry(level, rng, so, t)
		t = F32.add(t, length)
	_level = level
	_rng = rng
	_load_infinity(level)
	if inf != null:
		# SpawnSystem::SpawnSystem: the special events' decks, then +0x90 = NextFp(100) (the Sin factors' phase),
		# then GenerateWave for the first wave
		inf.phase = rng.next_fp_scale(100.0)
		_generate_wave()


func _spawn_entry(level: LevelData, rng: Randomizer, so: Dictionary, base: float) -> void:
	if not level.roll_deck(so.get("SpawnChance", ""), rng):
		return
	var cr := int_range(so.get("Count", "1"))
	var count := rng.next_int(cr[0], cr[1])
	var ts := float_range(so.get("TimeStart", "0"))
	var t := rng.next_fp_range(ts[0], ts[1])
	var iv := float_range(so.get("Interval", "0"))
	if count < 1:
		return
	var type: String = so.get("Type", "")
	var res := level.is_resource(type)
	if not res and not level.is_creep(type):
		errors.append("unknown spawn type " + type)
		return
	var i := 0
	while true:
		var pos := level.get_position(so.get("Position", ""), rng)
		heap_push(queue, {"res": res, "type": type, "name": so.get("Name", ""), "x": pos.x, "y": pos.y,
			"time": F32.add(t, base)})
		var step := rng.next_fp_range(iv[0], iv[1])
		i += 1
		if i == count:
			break
		t = F32.add(t, step)


# --- play: SpawnSystem::Update -------------------------------------------------------------------------------

## Returns true when a new wave began.
func update(dt: float) -> bool:
	time = F32.add(time, dt)
	var new_wave := false
	if inf != null:
		# Infinity: the next wave is made when the current one has ended (end < time), SpawnSystem::Update
		if waves[wave_index].end < time:
			wave_index += 1
			new_wave = true
			_generate_wave()
	elif wave_index < waves.size() - 1 and waves[wave_index + 1].start <= time:
		wave_index += 1
		new_wave = true
	while not queue.is_empty() and queue[0].time <= time:
		heap_push(due, heap_pop(queue))
	return new_wave


# --- Infinity mode: SpawnSystem::GenerateWave, SelectRandomWave, CalculateWavePoints -------------------------

static func _f(n: XmlNode, k: String, d: float) -> float:
	return F32.r(float(n.attr(k))) if n.attrs.has(k) and n.attr(k) != "" else d


static func _i(n: XmlNode, k: String, d: int) -> int:
	return int(n.attr(k)) if n.attrs.has(k) and n.attr(k) != "" else d


func _load_infinity(level: LevelData) -> void:
	var x := level.xml.child("InfinityMode")
	if x == null:
		return
	var kinds := {"Constant": 0, "Linear": 1, "Sin": 2, "MinLinear": 3, "Squared": 4}
	inf = {"factors": [], "groups": [], "deploy": [], "events": [], "phase": 0.0,
		"bool_deck": null, "event_deck": null, "event_counts": {}, "pos_decks": {}}
	for c in x.children:
		match c.tag:
			"PointFactor":
				inf.factors.append([kinds.get(c.attr("Type"), -1), _f(c, "ValueA", 0.0), _f(c, "ValueB", 0.0)])
			"WaveGroup":
				var items: Array = []
				for it in c.all("GroupItem"):
					items.append({"type": it.attr("Type"), "dg": it.attr("DeploymentGroup"),
						"start": _i(it, "StartWave", -1), "end": _i(it, "EndWave", -1),
						"maxup": _i(it, "MaxPlayerUpgradeLevel", -1), "maxper": _i(it, "MaxPerWave", -1),
						"weight": _f(it, "Weight", 1.0), "mintime": _f(it, "MinTimeStart", 0.0)})
				inf.groups.append({"name": c.attr("Name"), "type": c.attr("Type"), "time": _f(c, "WaveTime", 0.0),
					"start": _i(c, "StartWave", -1), "end": _i(c, "EndWave", -1),
					"mult": _f(c, "PointMultiplier", 1.0), "items": items})
			"DeploymentGroup":
				var deps: Array = []
				for d in c.all("Deployment"):
					var pts: Array = []
					for sp in d.all("SpawnPoint"):
						pts.append({"name": sp.attr("Name"), "ts": _f(sp, "TimeStart", 0.0), "iv": _f(sp, "Interval", 0.0)})
					deps.append({"name": d.attr("Name"), "points": pts})
				inf.deploy.append({"name": c.attr("Name"), "deps": deps})
			"SpecialEvents":
				var cards: Array = []
				for i in _i(c, "DeckPositives", 0):
					cards.append([true, 1.0])
				for i in _i(c, "DeckNegatives", 0):
					cards.append([false, 1.0])
				if not cards.is_empty():
					inf.bool_deck = {"cards": cards, "cur": [], "total": 0.0}
				var names: Array = []
				for e in c.all("Event"):
					var pts: Array = []
					for sp in e.all("SpawnPoint"):
						pts.append(sp.attr("Name"))
					inf.events.append({"name": e.attr("Name"), "type": e.attr("Type"), "max": _i(e, "MaxCount", -1),
						"count": _i(e, "SpawnCount", 1), "start": _i(e, "StartWave", -1), "end": _i(e, "EndWave", -1),
						"points": pts})
					names.append([e.attr("Name"), 1.0])
				if not names.is_empty():
					inf.event_deck = {"cards": names, "cur": [], "total": 0.0}


## RandomDeck<T>::Draw: refilled (Reshuffle, no draw) when empty; r = NextFp(0, total); the first card whose running
## weight reaches r (the first card when none does) is taken out.
func _deck_draw(d: Dictionary):
	if d.cur.is_empty():
		d.cur = d.cards.duplicate(true)
		var total := 0.0
		for c in d.cur:
			total = F32.add(total, c[1])
		d.total = total
	var r := _rng.next_fp_range(0.0, d.total)
	var pick := 0
	var acc := 0.0
	for i in d.cur.size():
		acc = F32.add(acc, d.cur[i][1])
		if r <= acc:
			pick = i
			break
	var card: Array = d.cur[pick]
	d.total = F32.sub(d.total, card[1])
	d.cur.remove_at(pick)
	return card[0]


## IsInfinityModeBossWave / MiniBossWave on SpawnSystem+0x48 (the wave index): wave n = index + 1.
func _is_boss() -> bool:
	return (wave_index + 1) % 5 == 0 and wave_index > 0


func _is_miniboss() -> bool:
	return not _is_boss() and (wave_index + 1) % 3 == 0 and wave_index > 0


## SelectRandomWave: the groups of that type whose [StartWave, EndWave] (-1 = open) holds n, one at Next(count);
## none: group 0 without a draw.
func _select_random_wave(type: String, n: int) -> int:
	var c: Array = []
	for i in inf.groups.size():
		var g: Dictionary = inf.groups[i]
		if g.type == type and (g.start < 0 or g.start <= n) and (g.end < 0 or n <= g.end):
			c.append(i)
	if c.is_empty():
		return 0
	return c[_rng.next_n(c.size())]


## CalculateWavePoints(n): Constant + Linear n + Sin sin(phase + n B) A + Squared n^2 A, at least MinLinear n A.
func _wave_points(n: int) -> float:
	if inf.factors.is_empty():
		return 0.0
	var fn := F32.r(float(n))
	var sum := 0.0
	var mn := 0.0
	for fa in inf.factors:
		match int(fa[0]):
			0: sum = F32.add(sum, fa[1])
			1: sum = F32.mla(sum, fn, fa[1])
			2: sum = F32.mla(sum, F32.r(sin(F32.mla(inf.phase, fn, fa[2]))), fa[1])
			3: mn = F32.mul(fn, fa[1])
			4: sum = F32.mla(sum, F32.mul(fn, fn), fa[1])
	return mn if mn >= sum else sum


func _generate_wave() -> void:
	var n := wave_index + 1
	# special events (from the second wave): a yes/no card, then up to 100 event cards until one spawns
	if n > 1 and inf.event_deck != null and inf.bool_deck != null:
		if _deck_draw(inf.bool_deck):
			var tries := 100
			while true:
				var ename: String = _deck_draw(inf.event_deck)
				tries -= 1
				for ev in inf.events:
					if ev.name != ename:
						continue
					if (ev.start >= 0 and n < ev.start) or (ev.end >= 0 and ev.end < n):
						break
					var cnt: int = maxi(ev.count, 1)
					if ev.max > 0:
						var had: int = inf.event_counts.get(ev.name, 0)
						cnt = mini(cnt, ev.max - had)
						inf.event_counts[ev.name] = had + cnt
						if cnt < 1:
							continue
					for k in cnt:
						if not inf.pos_decks.has(ev.name):
							var cards: Array = []
							for pn in ev.points:
								cards.append([_level.get_position(pn, _rng), 1.0])
							inf.pos_decks[ev.name] = {"cards": cards, "cur": [], "total": 0.0}
						var pos: Vector2 = _deck_draw(inf.pos_decks[ev.name])
						heap_push(queue, {"res": not _level.is_creep(ev.type), "type": ev.type, "name": "",
							"x": pos.x, "y": pos.y, "time": 0.0})
						warnings.append(pos)  # SpawnSystem+0x18: a "warning_cursor" for each (Simulator::UpdateSpawnSystem)
					tries = 0
				if tries <= 0:
					break
	var gi := 0
	if _is_boss():
		gi = _select_random_wave("boss", n)
	elif _is_miniboss():
		gi = _select_random_wave("miniboss", n)
	if inf.groups.is_empty():
		return
	var g: Dictionary = inf.groups[gi]
	var points := int(F32.mul(_wave_points(n), g.mult))
	var start: float = 10.0 if waves.is_empty() else waves[-1].end
	var end := F32.add(start, g.time)
	waves.append({"start": start, "end": end, "length": F32.sub(end, start), "name": g.name})
	var units: Array = []
	var total := 0.0
	for it in g.items:
		if not _level.is_creep(it.type):
			continue
		var cost := CreepSim.def_i32(_level.game.creep_defs.get(it.type, {}), 0x54)
		if points < cost or (it.maxup >= 0 and it.maxup < used_stars) or (it.start >= 0 and n < it.start) \
				or (it.end >= 0 and it.end < n):
			continue
		var u: Dictionary = it.duplicate()
		u.cost = cost
		u.id = units.size()
		units.append(u)
		total = F32.add(total, it.weight)
	var dg0: Array = inf.deploy[0].deps if not inf.deploy.is_empty() else []
	var dep0: Dictionary = dg0[_rng.next_n(dg0.size())] if not dg0.is_empty() else {}
	var per: Dictionary = {}
	var offs: Dictionary = {}
	for step in 1000:
		if units.is_empty():
			break
		var r := _rng.next_fp_scale(total)
		var idx := 0
		var cnt := units.size()
		if cnt > 1:
			r = F32.sub(r, units[0].weight)
			if r > 0.0:
				var i := 0
				while true:
					i += 1
					r = F32.sub(r, units[i].weight)
					if not (r > 0.0 and i != cnt - 1):
						idx = i
						break
		var u: Dictionary = units[idx]
		if points < u.cost or (u.maxper >= 1 and per.get(u.id, 0) >= u.maxper):
			units.remove_at(idx)
			total = F32.sub(total, u.weight)
			continue
		points -= u.cost
		if u.maxper >= 1:
			per[u.id] = per.get(u.id, 0) + 1
		var dep: Dictionary = dep0
		if u.dg != "":
			for dg in inf.deploy:
				if dg.name == u.dg:
					dep = dg.deps[_rng.next_n(dg.deps.size())]
					break
		if dep.is_empty() or dep.points.is_empty():
			continue
		var sp: Dictionary = dep.points[_rng.next_n(dep.points.size())]
		var off: float = offs.get(sp.name, 0.0)
		var t0: float = sp.ts if u.mintime < sp.ts else u.mintime
		offs[sp.name] = F32.add(off, sp.iv)
		var pos := _level.get_position(sp.name, _rng)
		heap_push(queue, {"res": false, "type": u.type, "name": "", "x": pos.x, "y": pos.y,
			"time": F32.add(F32.add(t0, start), off)})
