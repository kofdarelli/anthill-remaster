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

# The original's float libm (sinf, cosf, atan2f, fmodf, sqrtf) widens to double, calls the double
# function and rounds back (see its code at 0xb30a40 and around); the same here.
static func sinf(a: float) -> float: return r(sin(a))
static func cosf(a: float) -> float: return r(cos(a))
static func atan2f(y: float, x: float) -> float: return r(atan2(y, x))
static func fmodf(a: float, b: float) -> float: return r(fmod(a, b))

const TWO_PI := 6.2831854820251465  # 0x40c90fdb
const PI_F := 3.1415927410125732  # 0x40490fdb


## MathTools::GetAngle: atan2f(y, x), moved into [0, 2pi).
static func get_angle(x: float, y: float) -> float:
	var a := atan2f(y, x)
	if a < 0.0:
		a = add(a, TWO_PI)
	return a


## MathTools::GetSmallestAngleDelta(a, b): b - a wrapped to the shorter way round.
static func smallest_angle_delta(a: float, b: float) -> float:
	var fa := fmodf(a, TWO_PI)
	if fa < 0.0:
		fa = add(fa, TWO_PI)
	var fb := fmodf(b, TWO_PI)
	if fb < 0.0:
		fb = add(fb, TWO_PI)
	var d := sub(fb, fa)
	var alt := sub(d, TWO_PI) if d > 0.0 else add(d, TWO_PI)
	return alt if absf(d) > absf(alt) else d
