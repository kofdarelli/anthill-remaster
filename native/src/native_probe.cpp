#include "native_probe.h"
#include <godot_cpp/core/class_db.hpp>
using namespace godot;

void NativeProbe::_bind_methods() {
	ClassDB::bind_method(D_METHOD("mul_add_f32", "a", "b", "c"), &NativeProbe::mul_add_f32);
	ClassDB::bind_method(D_METHOD("loop_cost", "n"), &NativeProbe::loop_cost);
}

double NativeProbe::mul_add_f32(double a, double b, double c) const {
	volatile float p = (float)a * (float)b;  // rounded to float32 here, as the original's separate vmul/vadd do
	float r = p + (float)c;
	return r;
}

int64_t NativeProbe::loop_cost(int64_t n) const {
	float x = 1.0f;
	for (int64_t i = 0; i < n; i++) x = x * 1.0000001f + 0.5f;
	return (int64_t)x;
}
