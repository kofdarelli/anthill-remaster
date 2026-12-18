## Float32 arithmetic for the simulation port.
##
## The original game computes with 32-bit floats (ARM VFP). GDScript floats are 64-bit, so every value
## the simulation stores or compares goes through r() to be rounded to float32 the way the CPU did.
## Rounding after each single operation gives the same result as float32 arithmetic for + - * / and
## sqrt (a double result rounded once to float32 is the correctly rounded float32 result).
class_name F32

static var _buf := PackedFloat32Array([0.0])


static func r(x: float) -> float:
	_buf[0] = x
	return _buf[0]


static func add(a: float, b: float) -> float: return r(a + b)
static func sub(a: float, b: float) -> float: return r(a - b)
static func mul(a: float, b: float) -> float: return r(a * b)
static func div(a: float, b: float) -> float: return r(a / b)
static func sqrt32(a: float) -> float: return r(sqrt(a))
## a*b+c as VFP vmla does it: the product is rounded, then the sum (vmla is not fused).
static func mla(c: float, a: float, b: float) -> float: return r(c + r(a * b))
## c - a*b as vmls.
static func mls(c: float, a: float, b: float) -> float: return r(c - r(a * b))
