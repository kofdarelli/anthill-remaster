#pragma once
// The simulation's arithmetic, step for step as the GDScript port wrote it (game/sim/f32.gd): values are held in
// doubles (GDScript floats) and rounded to float32 exactly where the GDScript rounded (F32.*, a PackedFloat32Array
// slot, or a store into a Vector2, whose fields are float32). + - * / and sqrt of float32 values computed in double
// and rounded once give the correctly rounded float32 result; the trig functions go through the engine's own (the
// same libm GDScript calls), so every platform gives what its GDScript gave.
#include <cmath>
#include <cstdint>
#include <godot_cpp/variant/utility_functions.hpp>

namespace sim {

inline double r32(double x) { return (double)(float)x; }
inline double add(double a, double b) { return r32(a + b); }
inline double sub(double a, double b) { return r32(a - b); }
inline double mul(double a, double b) { return r32(a * b); }
inline double div(double a, double b) { return r32(a / b); }
inline double sqrt32(double a) { return r32(std::sqrt(a)); }
// a*b+c as VFP vmla: the product rounded, then the sum
inline double mla(double c, double a, double b) { return r32(c + r32(a * b)); }
inline double mls(double c, double a, double b) { return r32(c - r32(a * b)); }
inline double gd_sin(double a) { return godot::UtilityFunctions::sin(a); }
inline double gd_cos(double a) { return godot::UtilityFunctions::cos(a); }
inline double gd_atan2(double y, double x) { return godot::UtilityFunctions::atan2(y, x); }
inline double sinf32(double a) { return r32(gd_sin(a)); }
inline double cosf32(double a) { return r32(gd_cos(a)); }
inline double fmodf32(double a, double b) { return r32(std::fmod(a, b)); }

constexpr double TWO_PI = 6.2831854820251465;
constexpr double PI_F = 3.1415927410125732;
constexpr double FLT_MAX_D = 3.4028234663852886e+38;

inline double get_angle(double x, double y) {
	double a = r32(gd_atan2(y, x));
	if (a < 0.0) a = r32(a + TWO_PI);
	return a;
}

inline double smallest_angle_delta(double a, double b) {
	double fa = r32(std::fmod(a, TWO_PI));
	if (fa < 0.0) fa = r32(fa + TWO_PI);
	double fb = r32(std::fmod(b, TWO_PI));
	if (fb < 0.0) fb = r32(fb + TWO_PI);
	double d = r32(fb - fa);
	double alt = d > 0.0 ? r32(d - TWO_PI) : r32(d + TWO_PI);
	return std::fabs(d) > std::fabs(alt) ? alt : d;
}

// GDScript's clampf / minf / maxf (Godot's CLAMP, MIN, MAX: the same answers for NaN and signed zeros)
inline double clampd(double x, double lo, double hi) { return x < lo ? lo : (x > hi ? hi : x); }
inline double minf(double a, double b) { return a < b ? a : b; }
inline double maxf(double a, double b) { return a < b ? b : a; }

// A Vector2 as GDScript holds it: two float32 fields.
struct V2 {
	double x = 0.0, y = 0.0;
	V2() {}
	V2(double ax, double ay) : x(r32(ax)), y(r32(ay)) {}
	bool operator==(const V2 &o) const { return x == o.x && y == o.y; }
	bool operator!=(const V2 &o) const { return !(*this == o); }
};

// The randomizer (game/sim/randomizer.gd): Marsaglia multiply-with-carry.
struct Rng {
	int64_t z = 0x159A55E5, w = 0, draws = 0;
	bool tracing = false;
	uint32_t get_uint() {
		draws++;
		z = (36969 * (z & 0xFFFF) + (z >> 16)) & 0xFFFFFFFF;
		w = (18000 * (w & 0xFFFF) + (w >> 16)) & 0xFFFFFFFF;
		return (uint32_t)(((z << 16) + w) & 0xFFFFFFFF);
	}
	double fp_of(uint32_t u) const { return r32((double)u) * (1.0 / 4294967296.0); }
};

} // namespace sim
