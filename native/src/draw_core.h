#pragma once
// The Visualizer's per-update work on the game objects in C++ (game/draw/visualizer.gd keeps the rest): the sprite
// clocks (SpriteClock), the objects' updates (EntityAdded / Update), the draw groups' order (CompareVisualGameObjects,
// the effect and projectile maps' HashOrder walks), the objects' quads (SpriteDraw.flatten_clock) as draw-list ops,
// the creep trails' dots, the shadows and the health bars. Every number as the GDScript has it: float32 where it
// rounds (F32.*), double where it keeps a double, the same expression order; the Transform2D constructors are the
// engine's own (its cosf / sinf), so the bits are the GDScript's.
#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/templates/hash_map.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/color.hpp>
#include <godot_cpp/variant/rect2.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/transform2d.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <memory>
#include <vector>

#include "draw_sim.h"

namespace draw {

using namespace godot;

// SceneFile.active_at(def, frame, true)'s entry: [index, local Transform2D, colour factor, name starts with label_]
struct Act {
	int idx;
	Transform2D l;
	Color c;
	bool label;
};

struct Inst {
	int def;  // index into DrawCore::defs
	int start, end;
	bool visible;
	double depth;
	bool bitmap_def;  // its definition's name starts with "$sym_"
	String name;
};

// SceneFile.inst_state(def, frame, idx) and the raw key values flatten_live / item_state work out an overridden
// instance's transform from: [inst x, y, rot, sx, sy, r, g, b, a, key x, y, rot, sx, sy, r, g, b, a]
struct InstState {
	bool visible;
	Transform2D l;
	Color c;
	double raw[18];
};

// SpriteClock.DefInfo: what a definition alone decides, fetched once from the GDScript SceneFile.
struct Def {
	String name;
	bool loaded = false;
	bool exists = false;
	bool bitmap = false;
	bool has_fr = false;
	Variant tex;  // the bitmap's sheet path (String)
	Variant rect;  // [x, y, w, h] (the op's rect array, shared)
	Rect2 rect_r;
	Variant origin;  // [x, y] (the op's origin array, shared)
	Variant tmpl0;  // its op template with flags 0 (Part.tmpl)
	std::vector<Inst> insts;
	std::vector<std::unique_ptr<std::vector<Act>>> act;  // frame -> active_at(name, frame, true)
	std::vector<int> first;  // frame -> first_child + 1 (0 none), -1 unknown
	HashMap<String, int> labels;  // label -> frame (-1 none)
	int frames = 1;
	bool no_labels = true;
	std::vector<std::unique_ptr<std::vector<Act>>> act_all;  // frame -> active_at(name, frame, false)
	std::vector<std::unique_ptr<std::vector<InstState>>> states;  // frame -> per instance
	bool has_bounds = false;
	std::vector<Vector2> bounds;  // shape_points(name, "bounds")
};

// SpriteClock: one node of a sprite's clock tree (imf::Sprite).
struct Clock {
	int def = -1;
	int start = 0, end = 0;
	bool visible = true;
	int frame = 0;
	double time = 0.0;
	bool playing = false, done = false, once = false;
	double speed = 1.0;
	int last = 0;
	double dur = 0.01666666753590107;
	std::vector<Clock> kids;
	// menus: the instance (its name), the switch sprite's "update every visible child" (+0x6c), what menu items set
	const Inst *inst = nullptr;
	bool all_kids = false;
	uint8_t ov = 0;  // OV_POS | OV_ROT | OV_SCALE | OV_TINT: set by code (pos, rot, scale, tint replace the instance's)
	Vector2 opos;
	double orot = 0.0;
	Vector2 oscale;
	Color otint;
	bool named(const String &n) const { return inst && inst->name == n; }
	bool name_begins(const String &p) const { return inst && inst->name.begins_with(p); }
};
enum { OV_POS = 1, OV_ROT = 2, OV_SCALE = 4, OV_TINT = 8 };

// HashOrder: a boost::unordered_map<unsigned, T>'s walk order.
struct HashOrder {
	int bucket_count = 11;
	std::vector<std::vector<int64_t>> buckets;  // per bucket, the head first
	int size = 0;
	int max_load = 0;
	std::vector<int64_t> keys_cache;
	bool stale = true;
	void insert(int64_t key);
	void erase(int64_t key);
	const std::vector<int64_t> &keys();
	void clear() { *this = HashOrder(); }
};

// One quad of a flattened sprite (before it becomes an op)
struct Quad {
	int tex_def;  // the bitmap definition (tex, rect, origin)
	Transform2D xf;
	Color c;
	bool has_z = false;
	double z = 0.0;
	int64_t flags = 0;
};

// SpriteClock's small steps
inline void play_all(Clock &n) {
	n.playing = true;
	n.once = false;
	n.frame = 0;
	n.time = 0.0;
	for (Clock &k : n.kids) play_all(k);
}
inline void restart_if_done(Clock &n) {
	if (n.done) {
		n.done = false;
		n.frame = 0;
		n.time = 0.0;
	}
}
inline void hold(Clock &n, int f) {
	n.frame = f < n.last ? f : n.last;
	n.once = false;
	n.playing = false;
	n.time = (double)(float)((double)n.frame * n.dur);
}

// The parts of a quad's op ([texture, c32, rect, origin, flags, m16]) and the op made of them last.
struct Part {
	Variant tex, rect, origin, m16;
	Variant c32 = (int64_t)0;
	Variant flags = (int64_t)0;
	int tdef = -1;  // the bitmap its tex, rect, origin and template came from (make_part; -1: set by hand)
	Variant tmpl;  // ["quad", -, tex, -, rect, origin, flags, -, -]: the op's fixed slots (shared by the parts of a bitmap)
	Variant op;
	int64_t op_batch = -1;
	uintptr_t op_view = 0;
	Variant view_ref;  // (keeps the view the op was made with, so its identity is not reused)
};

enum Kind { K_HIVE, K_RES, K_CREEP, K_FX, K_PROJ };

struct Obj {
	int64_t id = 0;
	int kind = K_HIVE;
	Clock clock;
	int group = 0;
	double prio = 0.0;
	bool fresh = true;
	bool fixed = false;
	bool alive_mark = false;  // seen in this update
	// creep: the definition and sprite variant it was made with (the fast path's check)
	bool has_cdef = false;
	uintptr_t cdef = 0;
	Dictionary cdef_ref;
	int64_t cspr = 0;
	bool has_fx = false;
	String fxname;
	// projectile: the mortar shell's height
	int64_t pkind = 0;
	double height = 0.0, total = 0.0;
	Vector2 last_pos;
	std::unique_ptr<Clock> shadow;
	// creep: SpriteScale per definition
	uintptr_t sc_def = 0;
	Dictionary sc_def_ref;
	bool has_sc = false;
	double sc = 1.0;
	// what the drawing reads of the entity in this update
	EntityView e;
	// the last walk's inputs and its ops' parts
	bool cached = false;
	std::vector<std::pair<const Clock *, int>> visited;
	double c_rot = 0, c_sc = 0, c_h = 0, c_zdef = 0;
	Vector2 c_pos;
	Color c_col;
	std::vector<Part> parts;
};

// A text laid out in its box (BmFont create_multiline + align_entries, from Visualizer._layout): per glyph its sheet
// rect and place, the layout's bounds, the font's page.
struct Layout {
	PackedFloat64Array ents;  // per entry: glyph x, y, w, h, pen x + offset x, pen y + offset y
	Rect2 bounds;
	Variant page;
};

// One of a text's drawings (Visualizer._label_at's cache): what its glyphs' ops were made of, and the ops' parts.
struct LabelEntry {
	String font;
	Rect2 box;
	int64_t align = 0;
	std::shared_ptr<Layout> lay;
	int64_t count = 0, c32 = 0;
	double tx = 0, ty = 0, s = 0;
	std::vector<Part> parts;
	Variant begin_op;
	int64_t begin_batch = -1;
};

struct TrailCache {
	bool valid = false;
	uintptr_t spline = 0;
	Variant spline_ref;
	double shown = 0.0;
	String kind;
	std::vector<Part> parts;
	bool seen = false;
};

} // namespace draw

class DrawMenu;

class DrawCore : public godot::RefCounted {
	GDCLASS(DrawCore, godot::RefCounted)

protected:
	static void _bind_methods();

public:
	DrawCore();
	~DrawCore();

	// vis: the Visualizer (its _nat_* helpers); fps: the scene file's frame rate
	void setup(godot::Object *vis, int64_t fps);
	// Visualizer._update_objects' object part for the frame (dt: the clocks' time), and _group_lists
	void update_objects(godot::Object *sim, double dt, double cur_dt);
	// Visualizer._draw_group_ops(group, view, zdef) into ops (keys into okeys when keys_on)
	void draw_group(godot::Array ops, godot::Dictionary okeys, int64_t group, int64_t batch, godot::Array view, double zdef, bool keys_on);
	// the creep trails' dots (the build's Visualizer::DrawCreepTrailsInternal part)
	void draw_trails(godot::Array ops, godot::Dictionary okeys, godot::Object *trail_sim, int64_t batch, godot::Array view2, bool keys_on);
	// Visualizer::DrawShadows as _draw_shadows + _quads make it
	void draw_shadows(godot::Array ops, godot::Dictionary okeys, int64_t batch, godot::Array view2, bool keys_on);
	// Visualizer::DrawBars
	void draw_bars(godot::Array ops, godot::Dictionary okeys, bool keys_on);
	// the objects kept (tests)
	int64_t object_count() const { return (int64_t)objs.size(); }
	void clear();
	// Visualizer._label_at: LabelMenuItem::Draw's batch ("begin", "font") and glyph quads; the new batch number
	int64_t label_at(godot::Array ops, int64_t batch, godot::Array view2, const godot::String &font, const godot::String &text,
			const godot::Rect2 &box, int64_t align, const godot::Color &color, int64_t count, double s);
	// Visualizer._sprite + _quads with ctl {"@depth": true}: SpriteDraw.flatten of a definition at a frame, its unlabelled
	// many-frame children at age % their frames, drawn as quads (no keys)
	void sprite_age(godot::Array ops, int64_t batch, godot::Array view2, const godot::String &def, int64_t frame,
			const godot::Transform2D &xf, int64_t age);
	// a GameMenu of the scene file in C++ (DrawMenu)
	godot::Ref<DrawMenu> make_menu(const godot::String &def, const godot::String &format);

	// shared helpers
	int def_index(const godot::String &name);
	draw::Def &def_at(int i);
	const std::vector<draw::Act> &active(draw::Def &d, int frame);
	const std::vector<draw::Act> &active_all(draw::Def &d, int frame);
	const draw::InstState &inst_state(draw::Def &d, int frame, int idx);
	const std::vector<godot::Vector2> &bounds_points(draw::Def &d);
	godot::Object *helper() const { return vis; }
	int label_frame(int def, const godot::String &label);
	int first_child(draw::Def &d, int frame);
	void make_clock(draw::Clock &n, int def, const draw::Inst *inst);
	void update_clock(draw::Clock &n, double dt);
	void flatten(const draw::Clock &node, const godot::Transform2D &xf, const godot::Color &color, bool marks,
			std::vector<draw::Quad> &out, std::vector<std::pair<const draw::Clock *, int>> *visited);

private:
	godot::Object *vis = nullptr;
	double dur = 0.01666666753590107;
	std::vector<std::unique_ptr<draw::Def>> defs;
	godot::HashMap<godot::String, int> def_ids;
	std::vector<std::unique_ptr<draw::Obj>> objs;  // in _objs' insertion order
	godot::HashMap<int64_t, draw::Obj *> by_id;
	draw::HashOrder fx_order, obj_order, pj_order;
	std::vector<std::vector<draw::Obj *>> groups;  // draw group -> its objects in drawing order
	godot::HashMap<int64_t, draw::TrailCache> trails;
	double cur_dt = 0.0;
	draw::SimKeys keys;
public:
	// the strings compared with (made with the object: no static godot types, they would outlive the engine)
	struct Lits {
		godot::String anthill, s_true, bunker, shieldbug, shieldbug_attack, dirt, ground, air, idle, walk, attack_once, ants,
				button_, progress_, animation;
		godot::Variant zero2;
	} lit;
private:
	std::vector<draw::Quad> qbuf;
	godot::Variant s_quad, s_prect;
public:
	godot::PackedFloat64Array m16buf;
	// a part's op template from its tex, rect, origin and flags
	godot::Variant op_template(const draw::Part &p);
	// the op of a part (made when its batch, view or parts changed) appended to ops; its key when keys are on
private:
	godot::HashMap<godot::String, std::vector<draw::LabelEntry>> label_cache;
	struct AgeCache {
		std::vector<draw::Quad> quads;
		std::vector<draw::Part> parts;
	};
	godot::HashMap<godot::String, AgeCache> age_cache;
	void flatten_age(int di, int frame, const godot::Transform2D &xf, const godot::Color &color, int64_t age,
			std::vector<draw::Quad> &out);
	godot::Variant identity, s_begin, s_label_who, font_op;
	int blobshadow = -1;

	draw::Obj *obj_for(const draw::EntityView &e, const godot::String &spr, int kind, int group, double prio);
	void creep_animation(draw::Obj &o);
	void projectile_animation(draw::Clock &root);
	void mortar_height_start(draw::Obj &o);
	void mortar_height(draw::Obj &o);
	void group_lists();
	const std::vector<draw::Part> &obj_parts(draw::Obj &o, double rot, double sc, const godot::Vector2 &pos,
			const godot::Color &col, double h, double zdef);
	void make_part(draw::Part &p, const draw::Quad &q, double z);
	godot::Variant prect(double x, double y, double w, int64_t col);

public:
	// the op of a part (made when its batch, view or parts changed) appended to ops; its key when keys are on
	void emit(godot::Array &ops, godot::Dictionary &okeys, int64_t &n, draw::Part &p, int64_t batch, const godot::Array &view,
			uintptr_t vid, bool keys_on, int64_t key);
};
