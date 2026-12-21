#pragma once
// The drawing's arithmetic as the GDScript does it: F32.* (a double result rounded once to float32), the engine's own
// Transform2D constructors (its cosf / sinf: the bits GDScript gets), Visualizer.c32 and m16.
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/color.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/transform2d.hpp>
#include <godot_cpp/variant/variant.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <cmath>
#include <cstdint>
#include <cstring>

namespace draw {

using namespace godot;

inline double f32(double x) { return (double)(float)x; }
inline double f32_add(double a, double b) { return (double)(float)(a + b); }
inline double f32_sub(double a, double b) { return (double)(float)(a - b); }
inline double f32_mul(double a, double b) { return (double)(float)(a * b); }
inline double f32_div(double a, double b) { return (double)(float)(a / b); }
inline double f32_sqrt(double a) { return (double)(float)std::sqrt(a); }
// F32.mla(c, a, b): the product rounded, then the sum
inline double f32_mla(double c, double a, double b) {
	double p = (double)(float)(a * b);
	return (double)(float)(c + p);
}

inline bool same_bits(double a, double b) { return std::memcmp(&a, &b, sizeof(double)) == 0; }
inline bool same_bits(float a, float b) { return std::memcmp(&a, &b, sizeof(float)) == 0; }

void math_init();
// Transform2D(rotation, position) and Transform2D(rotation, scale, skew, position): the engine's constructors
Transform2D xf_rp(double rot, const Vector2 &pos);
Transform2D xf_rssp(double rot, const Vector2 &sc, double skew, const Vector2 &pos);

inline int64_t clampi(int64_t v, int64_t lo, int64_t hi) { return v < lo ? lo : (v > hi ? hi : v); }

// Visualizer.c32: a premultiplied Color4B (each channel x 255 truncated)
inline int64_t c32(const Color &c) {
	double a = c.a;
	int64_t ia = clampi((int64_t)(a * 255 + 0.0001), 0, 255);
	int64_t r = clampi((int64_t)((double)c.r * a * 255 + 0.0001), 0, 255);
	int64_t g = clampi((int64_t)((double)c.g * a * 255 + 0.0001), 0, 255);
	int64_t b = clampi((int64_t)((double)c.b * a * 255 + 0.0001), 0, 255);
	return r | (g << 8) | (b << 16) | (ia << 24);
}

// Visualizer.m16(t, z) as an Array of 16 floats (buf: a scratch array of 16, so each matrix costs one Array)
inline Variant m16(const Transform2D &t, double z, PackedFloat64Array &buf) {
	if (buf.size() != 16) {
		buf.resize(16);
		double *w = buf.ptrw();
		for (int i = 0; i < 16; i++) w[i] = 0.0;
		w[10] = 1.0;
		w[15] = 1.0;
	}
	double *w = buf.ptrw();
	w[0] = t.columns[0].x;
	w[1] = t.columns[0].y;
	w[4] = t.columns[1].x;
	w[5] = t.columns[1].y;
	w[12] = t.columns[2].x;
	w[13] = t.columns[2].y;
	w[14] = z;
	return Array(buf);
}

} // namespace draw
