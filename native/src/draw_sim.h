#pragma once
// The drawing's one door to the simulation: everything DrawCore reads of the GDScript Simulator (and the two things
// it writes back) goes through here, so moving to the native simulation changes this file only. What is read, and
// how often: native/DRAW_NEEDS.md.
#include <godot_cpp/classes/object.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/variant.hpp>
#include <godot_cpp/variant/vector2.hpp>

namespace draw {

using namespace godot;

// The keys the drawing reads, made once (godot Strings).
struct SimKeys {
	Variant id, pos, rot, alive, zombie, carrying, def, sprite, type, anim, anim_speed, f20, hp, maxhp, radius;
	Variant kind, name, group, behavior, scale, time, left, finished, pd, aim, i0c;
	Variant Sprite, Sprites, DrawGroup, HeightPriority, SpriteScale, Owner, SpritePlayOnce, SpriteFixedRotation;
	Variant main, gone, retracting, shown, table;
	// the defaults the reads pass (made once: a Variant made per read costs as much as the read)
	Variant d_i0, d_f0, d_f1, d_v0, d_true, d_false, d_nil, d_idle, d_dict, d_str, d_ground, d_sfalse;
	String s_true;
	void init();
};

// An entity as the drawing sees it in one update (the fields its kind uses).
struct EntityView {
	Dictionary d;  // the entity itself (written back: an effect's "finished"; a creep's "done" trigger)
	int64_t id = 0;
	Vector2 pos;
	double rot = 0.0;
	double hp = 0.0, maxhp = 0.0, radius = 0.0;
	// creep
	Dictionary def;
	uintptr_t def_id = 0;
	int64_t sprite = 0;
	double f20 = 0.0;
	double anim_speed = 1.0;
	// effect
	double scale = 1.0, time = 0.0, left = 0.0;
	// projectile
	Vector2 aim;
};

// The lists of one update.
struct SimLists {
	Dictionary hive;
	Array resources, creeps, effects, projectiles, new_projectiles;
	Dictionary res_defs;  // sim.game.resources
};

// GDScript's conversions of a value read from a Dictionary (godot-cpp's casts read a Variant of another type raw)
inline bool vbool(const Variant &v) { return v.booleanize(); }
inline int64_t vint(const Variant &v) {
	switch (v.get_type()) {
		case Variant::INT: return v.operator int64_t();
		case Variant::FLOAT: return (int64_t)v.operator double();
		case Variant::BOOL: return v.operator bool() ? 1 : 0;
		case Variant::STRING: return v.operator String().to_int();
		default: return 0;
	}
}
inline double vnum(const Variant &v) {
	switch (v.get_type()) {
		case Variant::FLOAT: return v.operator double();
		case Variant::INT: return (double)v.operator int64_t();
		case Variant::BOOL: return v.operator bool() ? 1.0 : 0.0;
		case Variant::STRING: return v.operator String().to_float();
		default: return 0.0;
	}
}
inline String vstr(const Variant &v) {
	switch (v.get_type()) {
		case Variant::STRING: return v.operator String();
		case Variant::NIL: return String();
		default: return v.stringify();
	}
}

// identity of a Dictionary / Array (GDScript is_same)
inline uintptr_t dict_id(const Dictionary &d) { return *reinterpret_cast<const uintptr_t *>(d._native_ptr()); }
inline uintptr_t array_id(const Array &a) { return *reinterpret_cast<const uintptr_t *>(a._native_ptr()); }

void sim_lists(Object *sim, SimLists &out);
bool sim_hive_drawn(const SimLists &l, const SimKeys &k);
// GameData.num(d, key, default)
double sim_num(const Dictionary &d, const Variant &key, double def);
// a creep: alive and not a zombie; its carried resource (0 none)
bool sim_creep_live(const Dictionary &c, const SimKeys &k);
int64_t sim_creep_carrying(const Dictionary &c, const SimKeys &k);
void sim_read_common(const Dictionary &d, const SimKeys &k, EntityView &e);  // id, pos, rot, hp, maxhp, radius
void sim_read_creep(const Dictionary &c, const SimKeys &k, EntityView &e);  // + def, sprite, f20, anim_speed
String sim_creep_anim(const Dictionary &c, const SimKeys &k);  // c.get("anim", "idle"), read when needed
String sim_creep_type(const Dictionary &c, const SimKeys &k);
bool sim_alive(const Dictionary &d, const SimKeys &k);  // d.get("alive", true)
bool sim_effect_alive(const Dictionary &d, const SimKeys &k);  // e.alive
void sim_read_effect(const Dictionary &d, const SimKeys &k, EntityView &e);  // id, pos, rot, scale, time, left
String sim_effect_name(const Dictionary &d, const SimKeys &k);
int64_t sim_effect_group(const Dictionary &d, const SimKeys &k);
int64_t sim_effect_behavior(const Dictionary &d, const SimKeys &k);
void sim_effect_finish(Dictionary d, const SimKeys &k);  // ent.finished = true
bool sim_proj_zombie(const Dictionary &p, const SimKeys &k);
void sim_read_proj(const Dictionary &p, const SimKeys &k, EntityView &e);  // id, pos, rot, aim
Dictionary sim_proj_def(const Dictionary &p, const SimKeys &k);
// creep trails: the TrailSim's list
Array sim_creep_trails(Object *trail_sim);

// A resource's kind's definition (sim.game.resources[kind]) and its sprite fields
struct ResDef {
	String sprite;
	bool play_once = false, fixed_rotation = false;
};
void sim_res_def(const SimLists &l, const Dictionary &r, const SimKeys &k, ResDef &out, bool flags);
// a creep's carrier's def's HeightPriority (GameData.num, 0)
double sim_carrier_prio(const Dictionary &carrier, const SimKeys &k);
// a creep definition's sprite fields
struct CreepDefView {
	String sprite;  // Sprite, or Sprites[sprite index % size] when Sprites is an array
	String draw_group;  // DrawGroup ("ground")
	double prio = 0.0;  // HeightPriority (GameData.num)
};
void sim_creep_def(const Dictionary &d, int64_t sprite, const SimKeys &k, CreepDefView &out);
double sim_creep_scale(const Dictionary &d, const SimKeys &k);  // SpriteScale (GameData.num, 1)
String sim_creep_owner(const Dictionary &d, const SimKeys &k);  // Owner ("")
// a projectile definition's sprite, draw group (i0c) and kind
void sim_proj_view(const Dictionary &pd, const SimKeys &k, String &sprite, int64_t &group, int64_t &kind);
// a creep trail (TrailSim.creep_trails[i]) as drawn: its spline, shown length, id and kind; false: not drawn
struct TrailView {
	Variant main;
	Object *spline = nullptr;
	double shown = 0.0;
	int64_t id = 0;
	String kind;
};
bool sim_read_trail(const Dictionary &tr, const SimKeys &k, TrailView &out);

} // namespace draw
