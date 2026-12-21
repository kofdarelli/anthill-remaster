#include "sim_register.h"
#include "sim_core.h"
#include <godot_cpp/core/class_db.hpp>

void register_sim_types() {
	GDREGISTER_CLASS(SimCore);
}
