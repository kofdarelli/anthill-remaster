#pragma once
// SimCore: the simulation's hot part in C++ (game/sim/simulator.gd's update phases, creep_sim.gd, the creep trails'
// part of trail_sim.gd, path_finder.gd), step for step as the GDScript port did it (see sim_math.h for the float32
// rules). The entities live in native structs; each also has the Dictionary the rest of the game reads (its
// "mirror": the same keys and value types the GDScript port had), kept in step after every call. native/SIM_API.md
// describes what GDScript sees.
#include "sim_math.h"
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/callable.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

namespace sim {

using godot::Array;
using godot::Dictionary;
using godot::String;
using godot::Variant;

// Interned names (machine inputs, states, paths): small ints.
struct Names {
	std::unordered_map<std::string, int> ids;
	std::vector<String> strs;
	int id(const std::string &s) {
		auto it = ids.find(s);
		if (it != ids.end()) return it->second;
		int n = (int)strs.size();
		ids.emplace(s, n);
		strs.push_back(String::utf8(s.c_str()));
		return n;
	}
	int id(const String &s) { return id(std::string(s.utf8().get_data())); }
	int find(const std::string &s) const {
		auto it = ids.find(s);
		return it == ids.end() ? -1 : it->second;
	}
};

struct StateDef {
	bool machine = false;
	std::vector<std::pair<int, int>> order;  // (input id, next state id)
};

struct MachineDef {
	int start = -1;
	std::unordered_map<int, StateDef> states;
};

struct SpawnDefT {
	String type;
	int64_t min = 1, max = 1, max_alive = 1;
	double interval = 0.0, start = -1.0, end = -1.0;
};

struct CreepDef {
	String type;
	Dictionary def, cd;
	bool is_ant = false, is_group = false, owner_ants = false;
	int64_t sprites = 1;
	double health = 1.0, radius = 0.0;
	double warmup = 0.0, move_speed = 0.0, turn_speed = 0.4, rot_speed = 3.0, rot_speed_fast = 6.6;
	double attack_radius = 0.0, attack_damage = 0.0, attack_delay = 0.5, resource_damage = 0.0, inaccuracy = 0.0, mass = 0.0;
	int machine = -1;  // its name, interned (Names: machines are looked up by name)
	String machine_name;
	bool pushed_by_hives = true;
	int64_t owner = 0, group = 0, target_mask = 0;
	double search_radius = 0.0;
	std::vector<String> preferred;
	std::vector<uint8_t> raw;
	bool no_damage = false, ignore_attackers = false, hold_in_range = false, indirect = false, no_aggro = false;
	int64_t attack_kind = 0, damage_mask = 0;
	double angle_segments = 8.0;
	int64_t ammo_max = 0;
	double reload = 0.0, splash = 0.0, slow_effect = 0.0, slow_min = 0.2;
	String projectile;
	bool hive_spawner = false, territorial = false;
	std::vector<SpawnDefT> spawn_defs;
	double territory_r = 0.0;
	double backup_radius = 0.0, evasion = 0.0;
	int attack_type = 0, defense_type = 0;
	int64_t score_on_kill = 0;
	double death_x_damage = 0.0, death_x_radius = 0.0, death_x_shake = 0.0, death_effect_scale = 1.0;
	int64_t death_x_mask = 0;
	String death_x_type, death_resource, death_effect, remains_effect, attack_animation, switch_to, bunker_type;
	double switch_cooldown = 0.0;
	bool scary = false;
	double def_f32_64 = 0.0;  // def+0x64 (raw), 0 when short
	double min_spawn = 0.0;  // MinSpawnTime
	int64_t def_i32(int off) const;
	double def_f32(int off, double fallback) const;
};

struct BodyPart {
	String type;
	double x, y, a;
};

struct Outline {
	std::vector<V2> pts;  // as given (doubles from JSON; F32.r'd where read)
	std::vector<std::pair<double, double>> raw;
	double length = 0.0;
	Variant dict;
};

struct ResDef {
	String kind;
	Dictionary def;
	double health = 0.0, radius = 0.0, score = 0.0, vps = 0.0, value = 0.0, carry_mul = 1.0;
	bool pool = false, gives_health = false;
	int64_t weight = 0;
	String pool_type;
	bool has_body = false;
	int64_t body_updates = 0;
	std::vector<BodyPart> parts;
	const Outline *outline = nullptr;
};

struct ProjDef {
	Dictionary pd;
	int64_t kind = 0;
	double speed = 0.0, shake = 0.0, effect_scale = 1.0;
	String cue, hit_effect, follow_up;
};

enum EntKind { E_CREEP = 0, E_RES = 1, E_HIVE = 2 };

struct Ent {
	EntKind ek;
	int64_t id = 0;
	V2 pos;
	double rot = 0.0, hp = 0.0, maxhp = 0.0, radius = 0.0;
	bool alive = true;
	bool zombie = false;
	int cx = -1, cy = -1;
	int64_t cell_seq = 0;
	Dictionary mirror;
	virtual ~Ent() {}
};

struct Hive : Ent {
	std::unordered_map<std::string, double> timers;
	std::unordered_map<std::string, int64_t> next;
	double sh_hp = -1.0;
	bool sh_alive = true;
};

struct Res : Ent {
	const ResDef *rd = nullptr;
	String name;
	int64_t cat = 0, attached = 0, group = 0;
	bool has_body_age = false;
	int64_t body_age = 0;
	// shadows of the mirror
	V2 sh_pos;
	double sh_rot = 0.0, sh_hp = 0.0;
	bool sh_alive = true, sh_zombie = false;
	int64_t sh_group = 0;
};

struct MState {
	int path, state;
};

struct SpawnEntry {
	const SpawnDefT *d;
	double timer = 0.0, time = 0.0;
	std::vector<int64_t> ids;
};

struct Creep : Ent {
	const CreepDef *cd = nullptr;
	String name;
	double heading = 0.0;
	int64_t target = 0;
	double beat = 0.0, statebeat = 0.0, movebeat = 0.0, cool68 = 0.0, cool70 = 0.0, cool6c = 0.0;
	bool inside = false;
	double angvel = 0.0, speedmul = 1.0;
	int state = -1, vstate = -1;  // interned state names (-1 = "")
	int anim = 0;  // ANIM_*
	double anim_speed = 1.0;
	bool fresh = true, seeking = false;
	int64_t trail = 0;
	bool on_path = false;
	double path_pos = 0.0;
	bool has_wp = false;
	V2 wp;
	int64_t carrying = 0;
	bool resume_skip = false;
	double f20 = 0.0, fly_speed = 0.0, fly_turn = 0.0;
	int64_t bombs = 0, cursor = 0;
	std::vector<int64_t> attached_creeps;
	int64_t weight = 0, strength = 0, group = 0;
	bool in_group = false;
	std::vector<int> pending;  // the machine's pending inputs (a set: interned names)
	std::vector<MState> mstate;
	bool settled = false;
	double score_mul = 1.0;
	int64_t ammo = 0;
	std::vector<SpawnEntry> spawn_defs;
	V2 territory;
	bool has_home = false;
	int64_t home = 0;
	int64_t bunker = 0, bunker_of = 0;
	bool has_bunker_of = false;
	int64_t attacker = 0;
	bool killed = false, bullseye = false;
	const Outline *outline = nullptr;  // the group's carried piece's outline
	double outline_rot = 0.0;
	int64_t sprite = 0;
	int pi = -1;  // index in the pushers
	// shadows of the mirror
	V2 sh_pos;
	double sh_rot = 0.0, sh_hp = 0.0, sh_heading = 0.0, sh_anim_speed = 1.0, sh_speedmul = 1.0, sh_f20 = 0.0, sh_cool68 = 0.0;
	int64_t sh_target = 0, sh_carrying = 0, sh_trail = 0;
	int sh_state = -1, sh_anim = 0;
	bool sh_fresh = true, sh_zombie = false, sh_alive = true, sh_killed = false;
};

struct Effect {
	int64_t id;
	String name;
	V2 pos;
	double rot, left, time, scale;
	int64_t group, behavior;
	bool finished = false, alive = true;
	Dictionary mirror;
	double sh_left;
	bool sh_alive = true;
};

struct Floater {
	int64_t id;
	V2 pos;
	double left;
	Dictionary mirror;
};

struct Profile {
	const CreepDef *def = nullptr;
	int64_t attacker = 0, target = 0;
	V2 aim;
};

struct Projectile {
	int64_t id;
	const ProjDef *pd;
	V2 pos, aim, at;
	double rot;
	Profile profile;
	int64_t target;
	double damage, splash;
	int64_t falloff, mask;
	double timer = 0.0, t50 = 0.0;
	int64_t t54 = 0;
	bool zombie = false, direct = false;
	Dictionary mirror;
	V2 sh_pos;
	double sh_rot;
	bool sh_zombie = false;
};

struct Spline {
	std::vector<double> tab;  // 4 per entry: t, length, x, y
	V2 first;  // points[0]
	size_t n() const { return tab.size() / 4; }
	double len(size_t i) const { return tab[i * 4 + 1]; }
	double total() const { return n() ? len(n() - 1) : 0.0; }
	V2 get_point(double l) const;
	int search(double l) const;
};

struct Trail {
	int64_t id;
	String kind;
	int64_t hive;
	bool retracting = false, gone = false, has_retract_time = false;
	double turn = 0.0, heading = 0.0, main_total = 0.0, retract_time = 0.0, shown = 0.0;
	Spline side;
	Dictionary dict;
};

struct PfNode {
	double cx = 0.0, cy = 0.0;
	int kids[4] = {-1, -1, -1, -1};
	bool blocked = false;
	std::vector<std::pair<int64_t, std::pair<double, double>>> dirs;  // goal -> direction
};

struct PathFinder {
	std::vector<PfNode> nodes;
	std::unordered_map<int64_t, std::pair<double, double>> goals;
	const PfNode *lookup(double x, double y) const;
	bool is_overlapped(double x, double y) const { return lookup(x, y)->blocked; }
	V2 direction_internal(double x, double y, const PfNode *n, int64_t goal) const;
};


// The machine inputs the creep code sends (interned at setup: SimCore::inp_id).
enum Input { I_HEARTBEAT, I_STATEBEAT, I_MOVEBEAT, I_FOUND_HIVE, I_NOT_FOUND_HIVE, I_FOUND_RESOURCE, I_NOT_FOUND_RESOURCE,
	I_FOUND_ENEMY, I_NOT_FOUND_ENEMY, I_DONE_FLEEING, I_FOUND_ATTACKER, I_NOT_FOUND_ATTACKER, I_FOUND_NEW_ENEMY,
	I_NOT_FOUND_NEW_ENEMY, I_DONE_GATHER, I_DONE_SUB_GATHER, I_SUB_GATHER, I_TURN_LEFT, I_TURN_RIGHT, I_MOVE_TARGET,
	I_FLY_LEFT, I_FLY_RIGHT, I_FLY_TARGET, I_TARGET_LOST, I_ATTACK_DONE, I_AT_TARGET, I_IN_COOLDOWN, I_FACING_TARGET,
	I_MOVE_FORWARD_TARGET, I_DONE_BOMBING, I_WAS_ATTACKED, I_HAS_ATTACKER, I_COUNT };

enum Anim { ANIM_IDLE = 0, ANIM_WALK = 1, ANIM_ATTACK = 2, ANIM_ATTACK_ONCE = 3, ANIM_DONE = 4, ANIM_OTHER = 5 };

} // namespace sim

class SimCore : public godot::RefCounted {
	GDCLASS(SimCore, godot::RefCounted)

public:
	using V2 = sim::V2;
	using Ent = sim::Ent;
	using Creep = sim::Creep;
	using Res = sim::Res;
	using Hive = sim::Hive;
	using Array = godot::Array;
	using Dictionary = godot::Dictionary;
	using String = godot::String;
	using Variant = godot::Variant;

	SimCore();
	~SimCore();

	// --- GDScript API (native/SIM_API.md) ---
	void setup(godot::Object *simulator, godot::Object *level, godot::Object *game, godot::Object *rng, Dictionary refs, godot::Callable signal_cb);
	Dictionary create_hive(godot::Vector2 pos);
	Dictionary create_creep_gd(String type, godot::Vector2 pos, String name);
	Dictionary create_resource_gd(String type, godot::Vector2 pos, double rot, String name);
	void spawn_entry(bool res, String type, double x, double y, String name);
	Dictionary create_effect_gd(String name, godot::Vector2 pos, double rot, int64_t group, int64_t behavior, double time, double scale);
	void create_floater_gd(String text, godot::Vector2 pos, double scale);
	int64_t new_id();
	void add_trail(Dictionary t);
	void set_trail_retracting(int64_t id);
	void update_a(double dt, int64_t update_count, bool freeze_spawn);
	void update_b(double dt);
	void update_tutorial_effects(bool on, String name, godot::Vector2 pos);
	void destroy_zombies_gd();
	void try_order_airstrike_gd(godot::Vector2 target);
	godot::PackedFloat32Array creep_batch() const;
	godot::PackedFloat32Array resource_batch() const;

	int64_t get_food() const { return food; }
	void set_food(int64_t v) { food = v; }
	int64_t get_score() const { return score; }
	void set_score(int64_t v) { score = v; }
	double get_camera_shake() const { return camera_shake; }
	void set_camera_shake(double v) { camera_shake = v; }
	double get_food_per_second() const { return food_per_second; }
	void set_food_per_second(double v) { food_per_second = v; }
	int64_t get_food_generators() const { return food_generators; }
	void set_food_generators(int64_t v) { food_generators = v; }
	int64_t get_next_id() const { return next_id; }
	void set_next_id(int64_t v) { next_id = v; }
	int64_t get_hive_destroyed_update() const { return hive_destroyed_update; }
	void set_hive_destroyed_update(int64_t v) { hive_destroyed_update = v; }
	double get_current_dt() const { return current_dt; }
	void set_current_dt(double v) { current_dt = v; }
	bool get_resources_done() const { return resources_done; }
	void set_resources_done(bool v) { resources_done = v; }
	int64_t get_cell_counter() const { return cell_counter; }

protected:
	static void _bind_methods();

private:
	// definitions
	sim::Names names;
	std::unordered_map<std::string, std::unique_ptr<sim::CreepDef>> cdefs;
	std::unordered_map<std::string, std::unique_ptr<sim::ResDef>> rdefs;
	std::unordered_map<std::string, std::unique_ptr<sim::ProjDef>> pdefs;
	std::unordered_map<std::string, std::unique_ptr<sim::Outline>> outlines;
	std::unordered_map<int, sim::MachineDef> machines;  // by interned name
	std::vector<int> instr_of;  // interned state name -> instruction (INS_*), -1 unknown
	sim::PathFinder pf;
	bool has_world = false;
	double wx = 0, wy = 0, ww = 0, wh = 0;
	int64_t worker_strength = 1;
	bool courage = false, carpet = false;
	Dictionary game_creeps, game_resources, default_cd;
	// state shared with GDScript
	godot::Object *rng_obj = nullptr;
	godot::Object *sim_obj = nullptr;
	sim::Rng rng;
	Array trace;
	Array a_creeps, a_resources, a_effects, a_floaters, a_projectiles, a_new_projectiles, a_events, a_hive_warnings,
			a_projectile_cues, a_score_parts;
	Dictionary d_creep_by_id, d_res_by_id, d_owned, d_out, d_missing;
	godot::Callable signal_cb;
	// entities
	std::unique_ptr<Hive> hive;
	std::vector<Creep *> creeps;
	std::vector<Res *> resources;
	std::vector<sim::Effect *> effects;
	std::vector<sim::Floater *> floaters;
	std::vector<sim::Projectile *> projectiles, new_projectiles;
	std::vector<Ent *> by_id;
	std::vector<std::unique_ptr<sim::Trail>> trails;
	std::unordered_map<int64_t, sim::Trail *> trail_by_id;
	std::vector<std::pair<String, int64_t>> tutorial_effects;
	// taken out during a call: deleted (after their mirrors' last sync) when the outermost call returns
	std::vector<Ent *> graveyard;
	std::vector<sim::Effect *> dead_effects;
	std::vector<sim::Floater *> dead_floaters;
	std::vector<sim::Projectile *> dead_projectiles;
	int inp_id[sim::I_COUNT];
	std::vector<int> pending_tmp;
	std::unordered_map<int64_t, int> path_cache;
	// scalars
	int64_t next_id = 4, food = 0, score = 0, food_generators = 0, hive_destroyed_update = -1, cell_counter = 0;
	int64_t update_count = 0;
	double camera_shake = 0.0, food_per_second = 0.0, current_dt = 0.0;
	bool resources_done = false, freeze_spawn = false;
	// creep sim
	std::vector<Creep *> pushers;
	double pmax_rad = 0.0;
	bool in_update = false, fired = false;
	int depth = 0;  // nested API entries (the randomizer and the mirrors are synced at the outermost)

	struct Entry {
		SimCore *s;
		explicit Entry(SimCore *p);
		~Entry();
	};
	void rng_in();
	void rng_out();
	void sync_mirrors();
	void sync_creep(Creep *c);
	void sync_res(Res *r);
	void sync_hive();
	void sync_effect(sim::Effect *e);
	void sync_floater(sim::Floater *f);
	void sync_projectile(sim::Projectile *p);
	void read_back();

	// the randomizer
	uint32_t get_uint();
	double next_fp() { return rng.fp_of(get_uint()); }
	double next_fp_range(double a, double b) { double t = next_fp(); return sim::mla(a, t, sim::sub(b, a)); }
	double next_fp_scale(double m) { return sim::mul(next_fp(), m); }
	int64_t next_int(int64_t a, int64_t b) { double t = next_fp(); return a + (int64_t)sim::mul(t, sim::r32((double)(b - a))); }
	int64_t next_n(int64_t n) { double t = next_fp(); return (int64_t)sim::mul(t, sim::r32((double)n)); }

	// definitions
	void load_defs(godot::Object *level, godot::Object *game);
	const sim::CreepDef *cdef(const String &type);
	const sim::ResDef *rdef(const String &kind);
	const sim::ProjDef *pdef(const String &name);
	static std::string key(const String &s) { return std::string(s.utf8().get_data()); }

	// the simulator (simulator.gd)
	Ent *entity(int64_t id);
	Creep *creep_of(int64_t id);
	Res *res_of(int64_t id);
	void register_id(Ent *e);
	void event(const Array &a) { a_events.append(a); }
	void signal_tutorial(const String &s);
	Creep *create_creep(const String &type, V2 pos, const String &name);
	Res *create_resource(const String &type, V2 pos, double rot, const String &name);
	sim::Effect *create_effect(const String &name, V2 pos, double rot, int64_t group, int64_t behavior, double time, double scale = 1.0);
	void create_floater(const String &text, V2 pos, double scale = 2.0);
	sim::Projectile *create_projectile(const String &pname, const sim::Profile &profile, double damage, double splash, int64_t falloff, int64_t mask, bool direct, V2 pos, double angle);
	void update_cell(Ent *e);
	void attach_creep(Creep *c, Res *r);
	void add_score(int64_t type, int64_t amount, bool show, V2 at);
	void return_ant(Creep *c);
	void destroy_zombies();
	void remove_resource(Res *r);
	Creep *get_creep(int64_t id, bool ex = false);
	void disband_group(Creep *g);
	void hit_target(Creep *attacker, Ent *t, double damage, const sim::CreepDef *adef = nullptr);
	void kill_target(Creep *attacker, Ent *t);
	void hit_creep(Creep *attacker, Creep *t, double damage, const sim::CreepDef *adef);
	std::vector<Ent *> cell_objects(V2 at, double R, int64_t mask);
	void damage_splash(const sim::Profile &profile, V2 at, double R, double damage, int64_t mask, int64_t falloff, bool direct);
	void update_projectile(sim::Projectile *p, double dt);
	void call_for_backup(Creep *t);
	void try_order_airstrike(V2 target);
	void update_hive_spawning(double dt);
	void update_resources(double dt);
	void update_effects(double dt);
	double total_trail_length(const String &kind);
	sim::Trail *get_trail(int64_t id);
	void retract_creep_trails(double dt);
	static double closest_len(const sim::Spline &s, V2 p, double lo, double hi, double fallback);
	static double closest_point_on_path(const sim::Trail *t, V2 pos, double a, double b);

	// the creep simulator (creep_sim.gd)
	void on_creep_created(Creep *c);
	void add_pusher(Creep *c);
	void creep_update(double dt);
	void timers(Creep *c, double dt);
	void input(Creep *c, int ev);  // ev: sim::Input
	void machine_update(Creep *c, int path, const sim::MachineDef *m);
	int virtual_state(Creep *c);
	int mstate_get(Creep *c, int path, int dflt);
	void mstate_set(Creep *c, int path, int st);
	int path_join(int path, int st);
	void run(Creep *c, double dt);
	Ent *ent(int64_t id);  // CreepSim._entity
	static void trigger_animation(Creep *c, int name);
	int find_closest_hive(Creep *c);
	int find_closest_resource(Creep *c);
	int find_resource(Creep *c, bool ant);
	static int64_t cell_key(const Ent *o);
	int find_enemy_to_flee_from(Creep *c);
	int flee(Creep *c);
	int find_attacker(Creep *c);
	int find_preferred_enemy(Creep *c, const V2 *centre, double radius, int found, int not_found);
	int follow_path(Creep *c, double dt);
	int gather_resource(Creep *c, double dt);
	int done_gather(Creep *c);
	int sub_gather_resource(Creep *c);
	V2 sub_creep_position(Creep *g, int64_t i);
	static V2 polygon_point_at_length(const sim::Outline *ol, double ang, double l);
	void skip_path(Creep *c, const sim::Trail *t);
	void resume_path(Creep *c, const sim::Trail *t);
	int wobbly_director(Creep *c, double dt);
	int fly_wobbly_director(Creep *c);
	int fly_turn(Creep *c, double dt, double sign);
	void update_flying_movement(Creep *c, double dt);
	int fly_target(Creep *c, double dt);
	int fly_attack(Creep *c, double dt);
	void attack_target_bomb(Creep *c, V2 at);
	int random_territory_director(Creep *c, double dt);
	int spawn_creeps(Creep *c, double dt);
	int attacked_switch_to_creep(Creep *c);
	int shield_attack(Creep *c);
	int shield_done(Creep *c);
	int suicide(Creep *c);
	int face_target(Creep *c, double dt);
	int attack_simultaneous(Creep *c, double dt);
	int straighten_director(Creep *c, double dt);
	int move_forward_target(Creep *c, double dt);
	int update_bomber_movement(Creep *c, double dt, bool bombing);
	int fly_bomb(Creep *c, double dt);
	int fly_home(Creep *c, double dt);
	bool object_within_range(Creep *c, Ent *t);
	int hold_territory(Creep *c, double dt);
	int idle(Creep *c);
	int random_director(Creep *c);
	int turn(Creep *c, double dt, double sign);
	int move_target(Creep *c, double dt);
	int move_inside_world(Creep *c, double dt);
	int move_away_from_obstacle(Creep *c, double dt);
	int attack(Creep *c, double dt);
	bool attack_target(Creep *c, Ent *t, double dt);
	double move_speed(Creep *c);
	static V2 safe_normalized(double x, double y);
	int update_position_and_rotation(Creep *c, double dt, double tx, double ty, double step, double stop_dist);
	void set_position(Ent *e, V2 p);
	int update_target_rotation(Creep *c, double dt);
	bool can_attack_object(Creep *c, Ent *t);
	V2 find_creep_pushing_creep(Creep *me);
	Hive *hive_for();
};
