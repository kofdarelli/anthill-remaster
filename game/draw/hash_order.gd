## The iteration order of a boost::unordered_map<unsigned, T> (boost 1.3x "unordered_detail", ungrouped), as the
## original's Visualizer keeps its effect objects in one (Visualizer+0x3c: EntityAdded case 1, keyed by the entity
## id) and Visualizer::Draw walks it: buckets in ascending order, each bucket's chain from its head. A new key goes to
## the head of bucket key % bucket count; past the maximum load (bucket count x 1.0) the table grows to the next
## prime >= max(size + 1, size x 1.5) + 1, moving the old buckets in order, each node pushed to its new bucket's
## head. Evidence B: with 53 buckets this gives the original's order of level 0's 34 splat marks at frame 10400.
class_name HashOrder
extends RefCounted

const PRIMES := [5, 11, 17, 29, 37, 53, 67, 79, 97, 131, 193, 257, 389, 521, 769, 1031, 1543, 2053, 3079, 6151,
	12289, 24593, 49157, 98317, 196613, 393241, 786433]

var bucket_count := 11
var buckets: Array = []  # per bucket: keys, the head first
var size := 0
var max_load := 0
var _keys: Array = []  # keys() as last made; made again after a change
var _stale := true


func _init(initial := 11) -> void:
	bucket_count = _next_prime(initial)


static func _next_prime(n: int) -> int:
	for p in PRIMES:
		if p >= n:
			return p
	return PRIMES[-1]


static func _min_buckets_for_size(n: int) -> int:
	return _next_prime(n + 1)


func _alloc() -> void:
	bucket_count = maxi(bucket_count, _min_buckets_for_size(size))
	buckets = []
	buckets.resize(bucket_count)
	for i in bucket_count:
		buckets[i] = []
	max_load = bucket_count
	_stale = true


func _rehash(n: int) -> void:
	var old := buckets
	bucket_count = n
	buckets = []
	buckets.resize(n)
	for i in n:
		buckets[i] = []
	for b in old:
		for k in b:
			buckets[k % n].push_front(k)
	max_load = n
	_stale = true


func insert(key: int) -> void:
	if buckets.is_empty():
		_alloc()
	if key in buckets[key % bucket_count]:
		return
	if size + 1 >= max_load:
		var s := size + (size >> 1)
		s = maxi(s, size + 1)
		if s > max_load:
			_rehash(_min_buckets_for_size(s))
	buckets[key % bucket_count].push_front(key)
	size += 1
	_stale = true


func erase(key: int) -> void:
	if buckets.is_empty():
		return
	var b: Array = buckets[key % bucket_count]
	if key in b:
		b.erase(key)
		size -= 1
		_stale = true


## The keys in walk order. The array is kept until the next change: callers only read it.
func keys() -> Array:
	if not _stale:
		return _keys
	var out := []
	for b in buckets:
		out.append_array(b)
	_keys = out
	_stale = false
	return out
