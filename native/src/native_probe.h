#pragma once
#include <godot_cpp/classes/ref_counted.hpp>

// Proof that native code loads and computes float32 like the original: a*b+c with one rounding per step.
class NativeProbe : public godot::RefCounted {
	GDCLASS(NativeProbe, godot::RefCounted)
protected:
	static void _bind_methods();
public:
	double mul_add_f32(double a, double b, double c) const;
	int64_t loop_cost(int64_t n) const;
};
