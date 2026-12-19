## imf::Randomizer: Marsaglia multiply-with-carry (evidence B: matched value for value in the oracle,
## see docs/RECON.md section 9). The object holds w at +4 and z at +8; one shared instance
## (MathTools::pRandomizer) serves the whole game, the drawing side included.
class_name Randomizer
extends RefCounted

var z: int = 0x159A55E5
var w: int = 0
## Number of uint draws so far (for tests: compare with the oracle's draw count).
var draws: int = 0
## When not null, every draw appends [-1, "rand", kind] (tests/replay.gd's trace, the format of tools/oracle/trace_events.py).
var trace = null


func _init(seed_value: int = 0) -> void:
	w = seed_value & 0xFFFFFFFF


func set_state(z_value: int, w_value: int) -> void:
	z = z_value & 0xFFFFFFFF
	w = w_value & 0xFFFFFFFF


func get_uint() -> int:
	draws += 1
	if trace != null:
		trace.append([-1, "rand", "draw"])
	z = (36969 * (z & 0xFFFF) + (z >> 16)) & 0xFFFFFFFF
	w = (18000 * (w & 0xFFFF) + (w >> 16)) & 0xFFFFFFFF
	return ((z << 16) + w) & 0xFFFFFFFF


## NextFp(): float32(uint) * 2^-32 (vcvt.f32.u32 rounds to nearest; the scale is exact).
func next_fp() -> float:
	return F32.r(float(get_uint())) * (1.0 / 4294967296.0)


## NextFp(a, b) = a + NextFp() * (b - a), each step rounded to float32 (vsub, then vmla, not fused).
func next_fp_range(a: float, b: float) -> float:
	var t := next_fp()
	return F32.mla(a, t, F32.sub(b, a))


## NextFp(m) = NextFp() * m.
func next_fp_scale(m: float) -> float:
	return F32.mul(next_fp(), m)


## Next(a, b) = a + int(NextFp() * float(b - a)); the int conversion truncates toward zero.
func next_int(a: int, b: int) -> int:
	var t := next_fp()
	return a + int(F32.mul(t, F32.r(float(b - a))))


## Next(n) = int(NextFp() * float(n)).
func next_n(n: int) -> int:
	var t := next_fp()
	return int(F32.mul(t, F32.r(float(n))))
