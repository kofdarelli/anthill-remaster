#pragma once
// The mirrors' keys (String keys, as the GDScript dictionaries had) and the names read from GDScript objects.
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/string_name.hpp>
#include <godot_cpp/variant/variant.hpp>

struct Keys {
	static Keys *k;
	static void init() {
		if (!k) k = new Keys();
	}
#define KEY(n) godot::Variant n = godot::String(#n);
	KEY(id) KEY(pos) KEY(rot) KEY(hp) KEY(maxhp) KEY(radius) KEY(heading) KEY(target) KEY(state) KEY(anim) KEY(anim_speed)
	KEY(speedmul) KEY(f20) KEY(cool68) KEY(carrying) KEY(trail) KEY(fresh) KEY(zombie) KEY(alive) KEY(killed) KEY(type)
	KEY(def) KEY(name) KEY(home) KEY(machine) KEY(cd) KEY(sprite) KEY(kind) KEY(cat) KEY(attached) KEY(group) KEY(left)
	KEY(time) KEY(scale) KEY(behavior) KEY(finished) KEY(text) KEY(pd) KEY(aim) KEY(trails) KEY(retract_time) KEY(shown)
	KEY(gone)
#undef KEY
	godot::Variant anim_names[6] = {godot::String("idle"), godot::String("walk"), godot::String("attack"),
		godot::String("attack_once"), godot::String("done"), godot::String("?")};
	godot::StringName z = "z", w = "w", draws = "draws", trace = "trace";
};
