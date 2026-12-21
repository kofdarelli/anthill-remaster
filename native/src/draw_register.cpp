#include "draw_register.h"
#include "draw_core.h"
#include <godot_cpp/core/class_db.hpp>

void register_draw_types() {
	GDREGISTER_CLASS(DrawCore);
}
