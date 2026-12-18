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
## Diagnostics.
var errors: PackedStringArray = []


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
	if wave_index < waves.size() - 1 and waves[wave_index + 1].start <= time:
		wave_index += 1
		new_wave = true
	while not queue.is_empty() and queue[0].time <= time:
		heap_push(due, heap_pop(queue))
	return new_wave
