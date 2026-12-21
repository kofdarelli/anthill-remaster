#include "draw_math.h"

namespace draw {

static GDExtensionPtrConstructor ctor_rp = nullptr;
static GDExtensionPtrConstructor ctor_rssp = nullptr;

void math_init() {
	if (ctor_rp) return;
	ctor_rp = ::godot::gdextension_interface::variant_get_ptr_constructor(GDEXTENSION_VARIANT_TYPE_TRANSFORM2D, 2);
	ctor_rssp = ::godot::gdextension_interface::variant_get_ptr_constructor(GDEXTENSION_VARIANT_TYPE_TRANSFORM2D, 3);
}

Transform2D xf_rp(double rot, const Vector2 &pos) {
	Transform2D t;
	GDExtensionConstTypePtr a[2] = { &rot, &pos };
	ctor_rp(&t, a);
	return t;
}

Transform2D xf_rssp(double rot, const Vector2 &sc, double skew, const Vector2 &pos) {
	Transform2D t;
	GDExtensionConstTypePtr a[4] = { &rot, &sc, &skew, &pos };
	ctor_rssp(&t, a);
	return t;
}

} // namespace draw
