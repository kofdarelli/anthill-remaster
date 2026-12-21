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


# (r() written out in each: a GDScript call costs more than the rounding itself; the hot paths call these a lot)
static func add(a: float, b: float) -> float:
	_buf[0] = a + b
	return _buf[0]
static func sub(a: float, b: float) -> float:
	_buf[0] = a - b
	return _buf[0]
static func mul(a: float, b: float) -> float:
	_buf[0] = a * b
	return _buf[0]
static func div(a: float, b: float) -> float:
	_buf[0] = a / b
	return _buf[0]
static func sqrt32(a: float) -> float:
	_buf[0] = sqrt(a)
	return _buf[0]
## a*b+c as VFP vmla does it: the product is rounded, then the sum (vmla is not fused).
static func mla(c: float, a: float, b: float) -> float:
	_buf[0] = a * b
	_buf[0] = c + _buf[0]
	return _buf[0]
## c - a*b as vmls.
static func mls(c: float, a: float, b: float) -> float:
	_buf[0] = a * b
	_buf[0] = c - _buf[0]
	return _buf[0]

# The original's float libm (sinf, cosf, atan2f, fmodf, sqrtf) widens to double, calls the double
# function and rounds back (see its code at 0xb30a40 and around); the same here.
static func sinf(a: float) -> float:
	_buf[0] = sin(a)
	return _buf[0]
static func cosf(a: float) -> float:
	_buf[0] = cos(a)
	return _buf[0]
static func atan2f(y: float, x: float) -> float:
	_buf[0] = atan2(y, x)
	return _buf[0]
static func fmodf(a: float, b: float) -> float:
	_buf[0] = fmod(a, b)
	return _buf[0]

const TWO_PI := 6.2831854820251465  # 0x40c90fdb
const PI_F := 3.1415927410125732  # 0x40490fdb


## MathTools::GetAngle: atan2f(y, x), moved into [0, 2pi).
static func get_angle(x: float, y: float) -> float:
	_buf[0] = atan2(y, x)
	var a := _buf[0]
	if a < 0.0:
		_buf[0] = a + TWO_PI
		a = _buf[0]
	return a


## MathTools::GetSmallestAngleDelta(a, b): b - a wrapped to the shorter way round.
static func smallest_angle_delta(a: float, b: float) -> float:
	_buf[0] = fmod(a, TWO_PI)
	var fa := _buf[0]
	if fa < 0.0:
		_buf[0] = fa + TWO_PI
		fa = _buf[0]
	_buf[0] = fmod(b, TWO_PI)
	var fb := _buf[0]
	if fb < 0.0:
		_buf[0] = fb + TWO_PI
		fb = _buf[0]
	_buf[0] = fb - fa
	var d := _buf[0]
	if d > 0.0:
		_buf[0] = d - TWO_PI
	else:
		_buf[0] = d + TWO_PI
	var alt := _buf[0]
	return alt if absf(d) > absf(alt) else d
