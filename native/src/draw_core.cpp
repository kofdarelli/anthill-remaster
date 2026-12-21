#include "draw_core.h"
#include "draw_math.h"
#include "draw_menu.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <map>

using namespace godot;
using namespace draw;

static const int64_t DK_OBJECT = 0;
static const int64_t DK_SHADOW = (int64_t)1 << 40;
static const int64_t DK_BAR = (int64_t)2 << 40;
static const int64_t DK_DOT = (int64_t)3 << 40;

// ---------------------------------------------------------------------------------------------------------------
// HashOrder (game/draw/hash_order.gd)

static const int PRIMES[] = { 5, 11, 17, 29, 37, 53, 67, 79, 97, 131, 193, 257, 389, 521, 769, 1031, 1543, 2053, 3079,
	6151, 12289, 24593, 49157, 98317, 196613, 393241, 786433 };

static int next_prime(int n) {
	for (int p : PRIMES)
		if (p >= n) return p;
	return PRIMES[sizeof(PRIMES) / sizeof(PRIMES[0]) - 1];
}

static int64_t bucket_of(int64_t key, int n) { return key % n; }  // (C's %, as GDScript's)

void HashOrder::insert(int64_t key) {
	if (buckets.empty()) {
		bucket_count = std::max(bucket_count, next_prime(size + 1));
		buckets.assign(bucket_count, {});
		max_load = bucket_count;
		stale = true;
	}
	auto &b0 = buckets[bucket_of(key, bucket_count)];
	if (std::find(b0.begin(), b0.end(), key) != b0.end()) return;
	if (size + 1 >= max_load) {
		int s = size + (size >> 1);
		s = std::max(s, size + 1);
		if (s > max_load) {
			int n = next_prime(s + 1);
			std::vector<std::vector<int64_t>> old;
			old.swap(buckets);
			bucket_count = n;
			buckets.assign(n, {});
			for (auto &b : old)
				for (int64_t k : b) {
					auto &nb = buckets[bucket_of(k, n)];
					nb.insert(nb.begin(), k);
				}
			max_load = n;
			stale = true;
		}
	}
	auto &b = buckets[bucket_of(key, bucket_count)];
	b.insert(b.begin(), key);
	size += 1;
	stale = true;
}

void HashOrder::erase(int64_t key) {
	if (buckets.empty()) return;
	auto &b = buckets[bucket_of(key, bucket_count)];
	auto it = std::find(b.begin(), b.end(), key);
	if (it != b.end()) {
		b.erase(it);
		size -= 1;
		stale = true;
	}
}

const std::vector<int64_t> &HashOrder::keys() {
	if (stale) {
		keys_cache.clear();
		for (auto &b : buckets) keys_cache.insert(keys_cache.end(), b.begin(), b.end());
		stale = false;
	}
	return keys_cache;
}

// ---------------------------------------------------------------------------------------------------------------

DrawCore::DrawCore() {
	math_init();
	keys.init();
	s_quad = String("quad");
	s_prect = String("prect");
	lit.anthill = "anthill";
	lit.s_true = "true";
	lit.bunker = "bunker";
	lit.shieldbug = "shieldbug";
	lit.shieldbug_attack = "shieldbug_attack";
	lit.dirt = "dirt";
	lit.ground = "ground";
	lit.air = "air";
	lit.idle = "idle";
	lit.walk = "walk";
	lit.attack_once = "attack_once";
	lit.ants = "ants";
	lit.button_ = "button_";
	lit.progress_ = "progress_";
	lit.animation = "animation";
	PackedFloat64Array z;
	z.resize(2);
	z.ptrw()[0] = 0.0;
	z.ptrw()[1] = 0.0;
	lit.zero2 = Array(z);
	PackedFloat64Array id;
	id.resize(16);
	for (int i = 0; i < 16; i++) id.ptrw()[i] = (i % 5 == 0) ? 1.0 : 0.0;
	identity = Array(id);
	s_begin = String("begin");
	s_label_who = String("LabelMenuItem::Draw");
	Array f;
	f.push_back(String("font"));
	f.push_back(s_label_who);
	font_op = f;
}

DrawCore::~DrawCore() {}

void DrawCore::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "vis", "fps"), &DrawCore::setup);
	ClassDB::bind_method(D_METHOD("update_objects", "sim", "dt", "cur_dt"), &DrawCore::update_objects);
	ClassDB::bind_method(D_METHOD("draw_group", "ops", "okeys", "group", "batch", "view", "zdef", "keys_on"), &DrawCore::draw_group);
	ClassDB::bind_method(D_METHOD("draw_trails", "ops", "okeys", "trail_sim", "batch", "view2", "keys_on"), &DrawCore::draw_trails);
	ClassDB::bind_method(D_METHOD("draw_shadows", "ops", "okeys", "batch", "view2", "keys_on"), &DrawCore::draw_shadows);
	ClassDB::bind_method(D_METHOD("draw_bars", "ops", "okeys", "keys_on"), &DrawCore::draw_bars);
	ClassDB::bind_method(D_METHOD("object_count"), &DrawCore::object_count);
	ClassDB::bind_method(D_METHOD("clear"), &DrawCore::clear);
	ClassDB::bind_method(D_METHOD("make_menu", "def", "format"), &DrawCore::make_menu);
	ClassDB::bind_method(D_METHOD("sprite_age", "ops", "batch", "view2", "def", "frame", "xf", "age"), &DrawCore::sprite_age);
	ClassDB::bind_method(D_METHOD("label_at", "ops", "batch", "view2", "font", "text", "box", "align", "color", "count", "s"), &DrawCore::label_at);
}

void DrawCore::setup(Object *p_vis, int64_t fps) {
	vis = p_vis;
	dur = (float)(1.0 / (double)(fps > 0 ? fps : 60));
}

void DrawCore::clear() {
	objs.clear();
	by_id.clear();
	fx_order.clear();
	obj_order.clear();
	pj_order.clear();
	groups.clear();
	trails.clear();
}

Ref<DrawMenu> DrawCore::make_menu(const String &def, const String &format) {
	Ref<DrawMenu> m;
	m.instantiate();
	m->init(this, def, format);
	return m;
}

// ---------------------------------------------------------------------------------------------------------------
// Definitions (SpriteClock.DefInfo), from the GDScript SceneFile through the Visualizer's _nat_* helpers

int DrawCore::def_index(const String &name) {
	const int *f = def_ids.getptr(name);
	if (f) return *f;
	int i = (int)defs.size();
	defs.push_back(std::make_unique<Def>());
	def_ids.insert(name, i);
	Def &d = *defs[i];
	d.name = name;
	Array a = vis->call("_nat_def", name);
	d.exists = vbool(a[0]);
	d.bitmap = vbool(a[1]);
	d.has_fr = vbool(a[2]);
	if (d.has_fr) {
		d.tex = a[3];
		Rect2 r = a[4];
		d.rect_r = r;
		PackedFloat64Array pr;
		pr.resize(4);
		double *w = pr.ptrw();
		w[0] = r.position.x;
		w[1] = r.position.y;
		w[2] = r.size.x;
		w[3] = r.size.y;
		d.rect = Array(pr);
		Vector2 o = a[5];
		PackedFloat64Array po;
		po.resize(2);
		po.ptrw()[0] = o.x;
		po.ptrw()[1] = o.y;
		d.origin = Array(po);
	}
	d.frames = (int)vint(a[7]);
	d.no_labels = vbool(a[8]);
	Array insts = a[6];
	std::vector<Inst> v;
	v.reserve(insts.size());
	for (int64_t k = 0; k < insts.size(); k++) {
		Array e = insts[k];
		Inst in;
		String dn = e[0];
		in.name = e[1];
		in.start = (int)vint(e[2]);
		in.end = (int)vint(e[3]);
		in.visible = vbool(e[4]);
		in.depth = vnum(e[5]);
		in.bitmap_def = dn.begins_with("$sym_");
		in.def = -1;
		v.push_back(in);
		v.back().def = def_index(dn);  // (may load more definitions: d stays where it is)
	}
	defs[i]->insts = std::move(v);
	defs[i]->loaded = true;
	return i;
}

Def &DrawCore::def_at(int i) { return *defs[i]; }

const std::vector<Act> &DrawCore::active(Def &d, int frame) {
	static std::vector<Act> tmp;
	bool keep = frame >= 0 && frame < 100000;
	if (keep && frame < (int)d.act.size() && d.act[frame]) return *d.act[frame];
	Array a = vis->call("_nat_active", d.name, frame);
	auto v = std::make_unique<std::vector<Act>>();
	v->reserve(a.size());
	for (int64_t k = 0; k < a.size(); k++) {
		Array e = a[k];
		v->push_back(Act{ (int)vint(e[0]), (Transform2D)e[1], (Color)e[2], vbool(e[3]) });
	}
	if (!keep) {
		tmp = std::move(*v);
		return tmp;
	}
	if (frame >= (int)d.act.size()) d.act.resize(frame + 1);
	d.act[frame] = std::move(v);
	return *d.act[frame];
}

const std::vector<Act> &DrawCore::active_all(Def &d, int frame) {
	static std::vector<Act> tmp;
	bool keep = frame >= 0 && frame < 100000;
	if (keep && frame < (int)d.act_all.size() && d.act_all[frame]) return *d.act_all[frame];
	Array a = vis->call("_nat_active_all", d.name, frame);
	auto v = std::make_unique<std::vector<Act>>();
	v->reserve(a.size());
	for (int64_t k = 0; k < a.size(); k++) {
		Array e = a[k];
		v->push_back(Act{ (int)vint(e[0]), (Transform2D)e[1], (Color)e[2], vbool(e[3]) });
	}
	if (!keep) {
		tmp = std::move(*v);
		return tmp;
	}
	if (frame >= (int)d.act_all.size()) d.act_all.resize(frame + 1);
	d.act_all[frame] = std::move(v);
	return *d.act_all[frame];
}

const InstState &DrawCore::inst_state(Def &d, int frame, int idx) {
	static std::vector<InstState> tmp;
	bool keep = frame >= 0 && frame < 100000;
	if (!(keep && frame < (int)d.states.size() && d.states[frame])) {
		Array a = vis->call("_nat_inst_states", d.name, frame);
		auto v = std::make_unique<std::vector<InstState>>();
		v->resize(a.size());
		for (int64_t k = 0; k < a.size(); k++) {
			Array e = a[k];
			InstState &st = (*v)[k];
			st.visible = vbool(e[0]);
			st.l = e[1];
			st.c = e[2];
			PackedFloat64Array raw = e[3];
			for (int j = 0; j < 18; j++) st.raw[j] = raw[j];
		}
		if (!keep) {
			tmp = std::move(*v);
			return tmp[idx];
		}
		if (frame >= (int)d.states.size()) d.states.resize(frame + 1);
		d.states[frame] = std::move(v);
	}
	return (*d.states[frame])[idx];
}

const std::vector<Vector2> &DrawCore::bounds_points(Def &d) {
	if (!d.has_bounds) {
		Array a = vis->call("_nat_bounds", d.name);
		d.bounds.clear();
		for (int64_t k = 0; k < a.size(); k++) d.bounds.push_back(a[k]);
		d.has_bounds = true;
	}
	return d.bounds;
}

int DrawCore::label_frame(int di, const String &label) {
	Def &d = *defs[di];
	const int *f = d.labels.getptr(label);
	if (f) return *f;
	int r = d.exists ? (int)vint(vis->call("_nat_label", d.name, label)) : -1;
	d.labels.insert(label, r);
	return r;
}

int DrawCore::first_child(Def &d, int frame) {
	if (frame >= 0 && frame < (int)d.first.size() && d.first[frame] >= 0) return d.first[frame] - 1;
	int best = -1;
	double bd = INFINITY;
	for (int i = 0; i < (int)d.insts.size(); i++) {
		const Inst &in = d.insts[i];
		if (in.start <= frame && frame <= in.end && in.depth < bd) {
			best = i;
			bd = in.depth;
		}
	}
	if (frame >= 0 && frame < 100000) {
		if (frame >= (int)d.first.size()) d.first.resize(frame + 1, -1);
		d.first[frame] = best + 1;
	}
	return best;
}

// ---------------------------------------------------------------------------------------------------------------
// Clocks (game/draw/sprite_clock.gd)

void DrawCore::make_clock(Clock &n, int di, const Inst *inst) {
	n.def = di;
	n.dur = dur;
	n.inst = inst;
	if (inst) {
		n.start = inst->start;
		n.end = inst->end;
		n.visible = inst->visible;
	}
	const std::vector<Inst> &insts = defs[di]->insts;  // (defs are loaded with their children: no loading below)
	n.kids.resize(insts.size());
	for (size_t i = 0; i < insts.size(); i++) {
		make_clock(n.kids[i], insts[i].def, &defs[di]->insts[i]);
		n.last = std::max(n.last, n.kids[i].end);
	}
}

void DrawCore::update_clock(Clock &n, double dt) {
	if (n.playing && n.dur > 0.0) {
		if (n.last == 0) {
			if (n.once) {
				n.done = true;
				n.playing = false;
				n.frame = 0;
			}
		} else {
			n.time = f32_mla(n.time, dt, n.speed);
			int64_t f = (int64_t)std::floor(f32_div(n.time, n.dur));
			if (f < 0) {
				n.frame = n.last;
				n.time = f32(std::fmod(n.time, f32_mul((double)(n.last + 1), n.dur)));
			} else {
				n.frame = (int)f;
				if (f > n.last) {
					if (n.once) {
						n.playing = false;
						n.frame = n.last;
						n.done = true;
					} else {
						n.frame = 0;
						n.time = f32(std::fmod(n.time, f32_mul((double)(n.last + 1), n.dur)));
					}
				}
			}
		}
	}
	for (int i = (int)n.kids.size() - 1; i >= 0; i--) {
		Clock &k = n.kids[i];
		if (k.visible && (n.all_kids || (k.start <= n.frame && n.frame <= k.end)) && (k.playing || !k.kids.empty())) update_clock(k, dt);
	}
}

// SpriteDraw.flatten_clock (ctl {} or {"@depth": true}: marks): the quads of a clock tree; visited gets each sprite
// node's frame (the walk's inputs).
void DrawCore::flatten(const Clock &node, const Transform2D &xf, const Color &color, bool marks, std::vector<Quad> &out,
		std::vector<std::pair<const Clock *, int>> *visited) {
	Def &info = *defs[node.def];
	if (!info.exists) return;
	if (info.bitmap) {
		if (info.has_fr) {
			Quad q;
			q.tex_def = node.def;
			q.xf = xf;
			q.c = color;
			out.push_back(q);
		}
		return;
	}
	if (visited) visited->push_back({ &node, node.frame });
	const std::vector<Act> &acts = active(info, node.frame);
	for (const Act &e : acts) {
		if (e.label) continue;
		size_t n0 = out.size();
		flatten(node.kids[e.idx], xf * e.l, color * e.c, marks, out, visited);
		if (marks && out.size() > n0 && info.insts[e.idx].bitmap_def) {  // (SpriteDraw._mark)
			out[n0].has_z = true;
			out[n0].z = info.insts[e.idx].depth;
		}
	}
}

// ---------------------------------------------------------------------------------------------------------------
// Objects (Visualizer._update_objects)

Obj *DrawCore::obj_for(const EntityView &e, const String &spr, int kind, int group, double prio) {
	if (spr.is_empty()) return nullptr;
	int di = def_index(spr);
	if (!defs[di]->exists) return nullptr;
	Obj **f = by_id.getptr(e.id);
	Obj *o;
	if (f) {
		o = *f;
	} else {
		auto u = std::make_unique<Obj>();
		o = u.get();
		o->id = e.id;
		make_clock(o->clock, di, nullptr);
		o->kind = kind;
		o->group = group;
		o->prio = prio;
		objs.push_back(std::move(u));
		by_id.insert(e.id, o);
	}
	o->alive_mark = true;
	o->e = e;
	return o;
}

static bool first_child_ptr_ok(const Clock &n, int i) { return i >= 0 && i < (int)n.kids.size(); }

void DrawCore::creep_animation(Obj &o) {
	Clock &root = o.clock;
	Def &d = *defs[root.def];
	int fc = first_child(d, root.frame);
	if (first_child_ptr_ok(root, fc) && root.kids[fc].done) vis->call("_nat_trigger_done", o.e.d);
	String lab = sim_creep_anim(o.e.d, keys);
	int f = label_frame(root.def, lab);
	if (f < 0) return;
	hold(root, f);
	bool once = false, speed = false;
	if (lab == lit.walk) speed = true;
	else if (lab == lit.attack_once) once = true;
	fc = first_child(d, root.frame);
	if (!first_child_ptr_ok(root, fc)) return;
	Clock &ch = root.kids[fc];
	ch.once = false;
	restart_if_done(ch);
	ch.playing = true;
	ch.once = once;
	ch.speed = speed ? o.e.anim_speed : 1.0;
}

void DrawCore::projectile_animation(Clock &root) {
	int f = label_frame(root.def, lit.idle);
	if (f < 0) return;
	hold(root, f);
	int fc = first_child(*defs[root.def], root.frame);
	if (!first_child_ptr_ok(root, fc)) return;
	Clock &ch = root.kids[fc];
	ch.playing = true;
	ch.once = false;
	restart_if_done(ch);
}

void DrawCore::mortar_height_start(Obj &o) {
	o.height = 0.0;
	o.last_pos = o.e.pos;
	if (o.pkind != 0) return;
	double vx = f32_sub(o.e.aim.x, o.e.pos.x);
	double vy = f32_sub(o.e.aim.y, o.e.pos.y);
	o.total = f32_sqrt(f32_mla(f32_mul(vx, vx), vy, vy));
}

void DrawCore::mortar_height(Obj &o) {
	if (o.pkind != 0) return;
	if (o.e.pos == o.last_pos) return;
	double vx = f32_sub(o.e.aim.x, o.last_pos.x);
	double vy = f32_sub(o.e.aim.y, o.last_pos.y);
	double d = f32_sqrt(f32_mla(f32_mul(vx, vx), vy, vy));
	double t = f32_sub(o.total, d);
	double prod = f32_mul(t, o.total);
	o.height = f32_mul(f32((prod - t * t) * 0.001), 0.5);
	o.last_pos = o.e.pos;
}

static double height_of(const Obj &o) {
	if (o.kind == K_CREEP) return o.e.f20;
	if (o.kind == K_PROJ) return o.height;
	return 0.0;
}

void DrawCore::update_objects(Object *sim, double dt, double p_cur_dt) {
	cur_dt = p_cur_dt;
	SimLists L;
	sim_lists(sim, L);
	for (auto &u : objs) u->alive_mark = false;
	if (sim_hive_drawn(L, keys)) {
		EntityView e;
		sim_read_common(L.hive, keys, e);
		obj_for(e, lit.anthill, K_HIVE, 0, 0.0);
	}
	// a carried resource is drawn just above its carrier
	HashMap<int64_t, Dictionary> carrier;
	for (int64_t i = 0, n = L.creeps.size(); i < n; i++) {
		Dictionary c = L.creeps[i];
		if (sim_alive(c, keys)) {
			int64_t r = sim_creep_carrying(c, keys);
			if (r != 0) carrier[r] = c;
		}
	}
	for (int64_t i = 0, n = L.resources.size(); i < n; i++) {
		Dictionary r = L.resources[i];
		if (!sim_alive(r, keys)) continue;
		EntityView e;
		sim_read_common(r, keys, e);
		Obj **of = by_id.getptr(e.id);
		ResDef rd;
		sim_res_def(L, r, keys, rd, !of);
		Obj *o = obj_for(e, rd.sprite, K_RES, 1, -0.10000000149011612);
		if (o) {
			Dictionary *cd = carrier.getptr(e.id);
			if (cd) o->prio = f32_add(sim_carrier_prio(*cd, keys), 0.10000000149011612);
			if (o->fresh) {
				if (of) sim_res_def(L, r, keys, rd, true);
				play_all(o->clock);
				o->clock.once = rd.play_once;
				o->fixed = rd.fixed_rotation;
			}
		}
	}
	for (int64_t i = 0, n = L.creeps.size(); i < n; i++) {
		Dictionary c = L.creeps[i];
		if (!sim_creep_live(c, keys)) continue;
		EntityView e;
		sim_read_creep(c, keys, e);
		Obj **of = by_id.getptr(e.id);
		if (of) {
			Obj *old = *of;
			if (old->has_cdef && old->cdef == e.def_id && old->cspr == e.sprite && !old->fresh) {
				old->alive_mark = true;
				old->e = e;
				continue;
			}
		}
		CreepDefView cd;
		sim_creep_def(e.def, e.sprite, keys, cd);
		const String &dg = cd.draw_group;
		int group = dg == lit.dirt ? 0 : dg == lit.ground ? 1 : dg == lit.air ? 2 : 1;
		Obj *co = obj_for(e, cd.sprite, K_CREEP, group, cd.prio);
		if (co) {
			co->has_cdef = true;
			co->cdef = e.def_id;
			co->cdef_ref = e.def;
			co->cspr = e.sprite;
			if (co->fresh) {
				String ty = sim_creep_type(c, keys);
				if (ty == lit.bunker || ty == lit.shieldbug || ty == lit.shieldbug_attack) {
					Clock &root = co->clock;
					root.once = false;
					restart_if_done(root);
					root.playing = true;
					root.once = true;
				}
			}
		}
	}
	for (int64_t i = 0, n = L.effects.size(); i < n; i++) {
		Dictionary fx = L.effects[i];
		if (!sim_effect_alive(fx, keys)) continue;
		EntityView e;
		sim_read_effect(fx, keys, e);
		String name = sim_effect_name(fx, keys);
		Obj **of = by_id.getptr(e.id);
		if (of) {
			Obj *old = *of;
			if (!old->fresh && old->kind == K_FX && old->has_fx && old->fxname == name) {
				old->alive_mark = true;
				old->e = e;
				continue;
			}
		}
		Obj *o = obj_for(e, name, K_FX, (int)sim_effect_group(fx, keys), 0.0);
		if (o) {
			o->has_fx = true;
			o->fxname = name;
			if (o->fresh) {
				fx_order.insert(e.id);
				play_all(o->clock);
				o->clock.once = sim_effect_behavior(fx, keys) == 0;
			}
		}
	}
	for (int pass = 0; pass < 2; pass++) {
		Array &pl = pass == 0 ? L.projectiles : L.new_projectiles;
		for (int64_t i = 0, n = pl.size(); i < n; i++) {
			Dictionary p = pl[i];
			if (sim_proj_zombie(p, keys)) continue;
			EntityView e;
			sim_read_proj(p, keys, e);
			Dictionary pd = sim_proj_def(p, keys);
			String pspr;
			int64_t pgroup = 0, pkind = 0;
			sim_proj_view(pd, keys, pspr, pgroup, pkind);
			Obj *o = obj_for(e, pspr, K_PROJ, (int)pgroup, 0.0);
			if (o && o->fresh) {
				pj_order.insert(e.id);
				o->clock.playing = true;
				o->clock.once = false;
				restart_if_done(o->clock);
				o->pkind = pkind;
				mortar_height_start(*o);
			}
		}
	}
	// the objects not seen go
	size_t w = 0;
	for (size_t i = 0; i < objs.size(); i++) {
		Obj *o = objs[i].get();
		if (!o->alive_mark) {
			if (o->kind == K_FX) fx_order.erase(o->id);
			else if (o->kind == K_PROJ) pj_order.erase(o->id);
			else obj_order.erase(o->id);
			by_id.erase(o->id);
			objs[i].reset();
			continue;
		}
		if (w != i) objs[w] = std::move(objs[i]);
		w++;
	}
	objs.resize(w);
	// EntityAdded for the game objects, in the order they were made
	std::vector<int64_t> fresh;
	for (auto &u : objs)
		if (u->fresh && u->kind != K_FX && u->kind != K_PROJ) fresh.push_back(u->id);
	std::sort(fresh.begin(), fresh.end());
	for (int64_t id : fresh) obj_order.insert(id);
	if (blobshadow < 0) blobshadow = def_index("blobshadow");
	for (auto &u : objs) {
		Obj &o = *u;
		Clock &root = o.clock;
		switch (o.kind) {
			case K_CREEP: creep_animation(o); break;
			case K_RES: root.done = false; break;
			case K_PROJ:
				mortar_height(o);
				if (o.fresh) {
					projectile_animation(root);
					update_clock(root, 0.0);
				}
				projectile_animation(root);
				break;
			default: break;
		}
		o.fresh = false;
		update_clock(root, dt);
		if (o.kind == K_FX && root.done) sim_effect_finish(o.e.d, keys);
		if (o.kind == K_CREEP || o.kind == K_PROJ) {
			double h = height_of(o);
			if (h != 0.0) {
				if (!o.shadow) {
					o.shadow = std::make_unique<Clock>();
					make_clock(*o.shadow, blobshadow, nullptr);
				}
			} else {
				o.shadow.reset();
			}
			if (o.shadow) update_clock(*o.shadow, dt);
		}
	}
	group_lists();
}

// ---------------------------------------------------------------------------------------------------------------
// Draw groups (Visualizer._group_lists, _sort_objects)

void DrawCore::group_lists() {
	for (auto &g : groups) g.clear();
	auto at = [this](int g) -> std::vector<Obj *> & {
		if (g < 0) g = (int)groups.size() + 1000000;  // (never drawn: the build draws groups 0..3)
		if (g >= (int)groups.size()) groups.resize(g + 1);
		return groups[g];
	};
	std::vector<int> used;
	for (auto &u : objs) {
		Obj *o = u.get();
		if (o->kind == K_FX || o->kind == K_PROJ) continue;
		if (o->group < 0 || o->group > 64) continue;  // (not drawn)
		auto &v = at(o->group);
		if (v.empty()) used.push_back(o->group);
		v.push_back(o);
	}
	for (int g : used) {
		std::vector<Obj *> &list = groups[g];
		if (list.size() < 2) continue;
		bool fast = true;
		std::vector<double> ps;
		for (Obj *o : list) {
			if (std::isnan(o->prio) || o->id < 0 || o->id >= ((int64_t)1 << 32)) {
				fast = false;
				break;
			}
			ps.push_back(o->prio);
		}
		if (fast) {
			std::sort(ps.begin(), ps.end());
			ps.erase(std::unique(ps.begin(), ps.end(), [](double a, double b) { return a == b; }), ps.end());
			for (size_t i = 1; i < ps.size(); i++)
				if (!(std::fabs(ps[i] - ps[i - 1]) >= 9.999999747378752e-06)) {
					fast = false;
					break;
				}
		}
		if (fast) {
			std::sort(list.begin(), list.end(), [](const Obj *a, const Obj *b) {
				if (a->prio < b->prio) return true;
				if (b->prio < a->prio) return false;
				return a->id < b->id;
			});
		} else {
			// the comparison sort itself, as the GDScript does it (Visualizer._sort_objects)
			Array pairs;
			for (Obj *o : list) {
				Array p;
				p.push_back(o->prio);
				p.push_back(o->id);
				pairs.push_back(p);
			}
			PackedInt64Array ids = vis->call("_nat_sort", pairs);
			std::vector<Obj *> out;
			for (int64_t i = 0; i < ids.size(); i++) out.push_back(*by_id.getptr(ids[i]));
			list = out;
		}
	}
	HashOrder *orders[2] = { &fx_order, &pj_order };
	for (HashOrder *ord : orders)
		for (int64_t id : ord->keys()) {
			Obj **f = by_id.getptr(id);
			if (!f) continue;
			if ((*f)->group < 0 || (*f)->group > 64) continue;
			at((*f)->group).push_back(*f);
		}
}

// ---------------------------------------------------------------------------------------------------------------
// Ops

void DrawCore::make_part(Part &p, const Quad &q, double z) {
	if (p.tdef != q.tex_def) {
		Def &d = *defs[q.tex_def];
		p.tex = d.tex;
		p.rect = d.rect;
		p.origin = d.origin;
		p.flags = (int64_t)0;
		if (d.tmpl0.get_type() == Variant::NIL) d.tmpl0 = op_template(p);
		p.tmpl = d.tmpl0;
		p.tdef = q.tex_def;
	}
	p.c32 = c32(q.c);
	p.m16 = m16(q.xf, z, m16buf);
	p.op_batch = -1;
	p.op_view = 0;
}

Variant DrawCore::op_template(const Part &p) {
	Array t;
	t.resize(9);
	t.set(0, s_quad);
	t.set(2, p.tex);
	t.set(4, p.rect);
	t.set(5, p.origin);
	t.set(6, p.flags);
	return t;
}

void DrawCore::emit(Array &ops, Dictionary &okeys, int64_t &n, Part &p, int64_t batch, const Array &view, uintptr_t vid,
		bool keys_on, int64_t key) {
	if (p.op_batch != batch || p.op_view != vid || p.op.get_type() == Variant::NIL) {
		if (p.tmpl.get_type() == Variant::NIL) p.tmpl = op_template(p);
		// (the template's copy with the slots that change: batch, colour, matrix, view)
		Array op = ((const Array &)p.tmpl).duplicate();
		op.set(1, batch);
		op.set(3, p.c32);
		op.set(7, p.m16);
		op.set(8, view);
		p.op = op;
		p.op_batch = batch;
		p.op_view = vid;
		p.view_ref = view;
	}
	if (keys_on) okeys.set(n, key);
	ops.push_back(p.op);
	n++;
}

const std::vector<Part> &DrawCore::obj_parts(Obj &o, double rot, double sc, const Vector2 &pos, const Color &col, double h,
		double zdef) {
	if (o.cached && same_bits(o.c_rot, rot) && same_bits(o.c_sc, sc) && same_bits(o.c_h, h) && same_bits(o.c_zdef, zdef) &&
			same_bits(o.c_pos.x, pos.x) && same_bits(o.c_pos.y, pos.y) && same_bits(o.c_col.r, col.r) &&
			same_bits(o.c_col.g, col.g) && same_bits(o.c_col.b, col.b) && same_bits(o.c_col.a, col.a)) {
		bool hold_ok = true;
		for (auto &v : o.visited)
			if (v.first->frame != v.second) {
				hold_ok = false;
				break;
			}
		if (hold_ok) return o.parts;
	}
	bool fx = o.kind == K_FX;
	o.visited.clear();
	qbuf.clear();
	flatten(o.clock, xf_rssp(rot, Vector2(sc, sc), 0.0, pos), col, fx, qbuf, &o.visited);
	o.parts.resize(qbuf.size());
	for (size_t i = 0; i < qbuf.size(); i++) {
		const Quad &q = qbuf[i];
		double z = fx ? (q.has_z ? q.z : zdef) : h;
		make_part(o.parts[i], q, z);
	}
	o.cached = true;
	o.c_rot = rot;
	o.c_sc = sc;
	o.c_h = h;
	o.c_zdef = zdef;
	o.c_pos = pos;
	o.c_col = col;
	return o.parts;
}

void DrawCore::draw_group(Array ops, Dictionary okeys, int64_t group, int64_t batch, Array view, double zdef, bool keys_on) {
	if (group < 0 || group >= (int64_t)groups.size()) return;
	uintptr_t vid = array_id(view);
	int64_t n = ops.size();
	for (Obj *op : groups[group]) {
		Obj &o = *op;
		double rot = (o.kind == K_HIVE || o.fixed) ? 0.0 : o.e.rot;
		double sc = 1.0;
		Color col(1, 1, 1, 1);
		if (o.kind == K_FX) {
			sc = o.e.scale;
			if (o.e.time > 0.0) {
				double a = f32_div(f32_add(o.e.left, cur_dt), o.e.time);
				col = Color(a, a, a, a);
			}
		} else if (o.kind == K_CREEP) {
			if (!o.has_sc || o.sc_def != o.e.def_id) {
				o.has_sc = true;
				o.sc_def = o.e.def_id;
				o.sc_def_ref = o.e.def;
				o.sc = sim_creep_scale(o.e.def, keys);
			}
			sc = o.sc;
		}
		double h = o.kind == K_FX ? 0.0 : height_of(o);
		std::vector<Part> &parts = const_cast<std::vector<Part> &>(obj_parts(o, rot, sc, o.e.pos, col, h, zdef));
		int64_t owner = (DK_OBJECT + o.id) * 512;
		for (size_t j = 0; j < parts.size(); j++) emit(ops, okeys, n, parts[j], batch, view, vid, keys_on, owner + std::min<int64_t>((int64_t)j, 511));
	}
}

void DrawCore::draw_trails(Array ops, Dictionary okeys, Object *trail_sim, int64_t batch, Array view2, bool keys_on) {
	Array list = sim_creep_trails(trail_sim);
	for (auto &kv : trails) kv.value.seen = false;
	uintptr_t vid = array_id(view2);
	int64_t n = ops.size();
	for (int64_t i = 0, ln = list.size(); i < ln; i++) {
		TrailView tv;
		if (!sim_read_trail(list[i], keys, tv)) continue;
		Object *sp = tv.spline;
		const Variant &main = tv.main;
		double shown = tv.shown;
		int64_t id = tv.id;
		const String &kind = tv.kind;
		TrailCache *c = trails.getptr(id);
		if (!c) {
			trails.insert(id, TrailCache());
			c = trails.getptr(id);
		}
		c->seen = true;
		uintptr_t spid = (uintptr_t)sp;
		if (!(c->valid && c->spline == spid && same_bits(c->shown, shown) && c->kind == kind)) {
			Array parts = vis->call("_nat_trail_parts", main, shown, kind);
			c->valid = true;
			c->spline = spid;
			c->spline_ref = main;
			c->shown = shown;
			c->kind = kind;
			c->parts.clear();
			c->parts.resize(parts.size());
			for (int64_t j = 0; j < parts.size(); j++) {
				Array p = parts[j];
				Part &q = c->parts[j];
				q.tex = p[0];
				q.c32 = p[1];
				q.rect = p[2];
				q.origin = p[3];
				q.flags = p[4];
				q.m16 = p[5];
			}
		}
		int64_t owner = (DK_DOT + id) * 512;
		for (size_t j = 0; j < c->parts.size(); j++) emit(ops, okeys, n, c->parts[j], batch, view2, vid, keys_on, owner + std::min<int64_t>((int64_t)j, 511));
	}
	std::vector<int64_t> gone;
	for (auto &kv : trails)
		if (!kv.value.seen) gone.push_back(kv.key);
	for (int64_t id : gone) trails.erase(id);
}

void DrawCore::draw_shadows(Array ops, Dictionary okeys, int64_t batch, Array view2, bool keys_on) {
	qbuf.clear();
	std::vector<int64_t> qkeys;
	HashOrder *orders[2] = { &obj_order, &pj_order };
	for (HashOrder *ord : orders)
		for (int64_t id : ord->keys()) {
			Obj **f = by_id.getptr(id);
			if (!f || !(*f)->shadow) continue;
			size_t n0 = qbuf.size();
			flatten(*(*f)->shadow, xf_rp(0.0, (*f)->e.pos), Color(1, 1, 1, 1), true, qbuf, nullptr);
			for (size_t i = n0; i < qbuf.size(); i++) qkeys.push_back((DK_SHADOW + id) * 512 + std::min<int64_t>((int64_t)(i - n0), 511));
		}
	uintptr_t vid = array_id(view2);
	int64_t n = ops.size();
	Part p;
	for (size_t i = 0; i < qbuf.size(); i++) {
		make_part(p, qbuf[i], qbuf[i].has_z ? qbuf[i].z : 0.0);
		emit(ops, okeys, n, p, batch, view2, vid, keys_on, qkeys[i]);
	}
}

void DrawCore::draw_bars(Array ops, Dictionary okeys, bool keys_on) {
	int64_t n = ops.size();
	for (int64_t id : obj_order.keys()) {
		Obj **f = by_id.getptr(id);
		if (!f) continue;
		Obj &o = **f;
		double mx = o.e.maxhp;
		if (!(0.0 < mx)) continue;
		if (o.kind == K_CREEP && sim_creep_owner(o.e.def, keys) == lit.ants) continue;
		int kind = o.kind == K_RES ? 2 : 1;
		double fr = f32_div(o.e.hp, mx);
		if (!(fr < 1.0)) continue;
		double w = f32_mul(o.e.radius, 1.5);
		double x = f32_add(o.e.pos.x, f32_mul(w, -0.5));
		double y = f32_add(o.e.pos.y, f32_mul(w, 0.5));
		if (keys_on) {
			okeys[n] = DK_BAR + id * 2;
			okeys[n + 1] = DK_BAR + id * 2 + 1;
		}
		ops.push_back(prect(x, y, w, (int64_t)0xff000000));
		ops.push_back(prect(x, y, f32_mul(fr, w), kind == 1 ? (int64_t)0xff0000ff : (int64_t)0xff00ff00));
		n += 2;
	}
}

Variant DrawCore::prect(double x, double y, double w, int64_t col) {
	PackedFloat64Array r;
	r.resize(4);
	double *p = r.ptrw();
	p[0] = x;
	p[1] = y;
	p[2] = w;
	p[3] = 2.0;
	Array op;
	op.resize(3);
	op[0] = s_prect;
	op[1] = Array(r);
	op[2] = col;
	return op;
}

// ---------------------------------------------------------------------------------------------------------------
// Labels (Visualizer._label_at, BmFont.draw): LabelMenuItem::Draw aligns the layout again in (0, 0, box size) and
// draws it, scale s, through (lb.w / 2 - lb.x + box.x - lb.w / 2 s, lb.h / 2 - lb.y + box.y - lb.h / 2 s).

static Variant rect4(double x, double y, double w, double h) {
	PackedFloat64Array p;
	p.resize(4);
	double *d = p.ptrw();
	d[0] = x;
	d[1] = y;
	d[2] = w;
	d[3] = h;
	return Array(p);
}

int64_t DrawCore::label_at(Array ops, int64_t batch, Array view2, const String &font, const String &text, const Rect2 &box,
		int64_t align, const Color &color, int64_t count, double s) {
	if (text.is_empty()) return batch;
	batch += 1;
	std::vector<LabelEntry> *hits = label_cache.getptr(text);
	if (!hits) {
		if (label_cache.size() > 512) label_cache.clear();
		label_cache.insert(text, std::vector<LabelEntry>());
		hits = label_cache.getptr(text);
	}
	// the layout: one made for the same font, box and alignment, else Visualizer._layout's
	std::shared_ptr<Layout> lay;
	for (LabelEntry &h : *hits)
		if (h.align == align && std::memcmp(&h.box, &box, sizeof(Rect2)) == 0 && h.font == font) {
			lay = h.lay;
			break;
		}
	if (!lay) {
		Array a = vis->call("_nat_layout", font, text, box, align);
		lay = std::make_shared<Layout>();
		lay->ents = a[0];
		lay->bounds = a[1];
		lay->page = a[2];
	}
	const Rect2 &lb = lay->bounds;
	double tx = f32_add(f32_add(f32_sub(f32_mul(lb.size.x, 0.5), lb.position.x), box.position.x), f32_mul(f32_mul(lb.size.x, -0.5), s));
	double ty = f32_add(f32_add(f32_sub(f32_mul(lb.size.y, 0.5), lb.position.y), box.position.y), f32_mul(f32_mul(lb.size.y, -0.5), s));
	int64_t ci = c32(color);
	LabelEntry *e = nullptr;
	for (LabelEntry &h : *hits)
		if (h.lay == lay && h.count == count && h.c32 == ci && same_bits(h.tx, tx) && same_bits(h.ty, ty) && same_bits(h.s, s)) {
			e = &h;
			break;
		}
	if (!e) {
		if (hits->size() >= 8) hits->erase(hits->begin());
		hits->push_back(LabelEntry());
		e = &hits->back();
		e->font = font;
		e->box = box;
		e->align = align;
		e->lay = lay;
		e->count = count;
		e->c32 = ci;
		e->tx = tx;
		e->ty = ty;
		e->s = s;
		Transform2D xf(Vector2(s, 0), Vector2(0, s), Vector2(tx, ty));
		int64_t ne = lay->ents.size() / 6;
		int64_t n = count < 0 ? ne : std::min(count, ne);
		e->parts.resize(n);
		const double *g0 = lay->ents.ptr();
		for (int64_t i = 0; i < n; i++) {
			const double *g = g0 + i * 6;
			Transform2D t = xf;
			t.columns[2] = xf.xform(Vector2(g[4], g[5]));
			Part &p = e->parts[i];
			p.tex = lay->page;
			p.c32 = ci;
			p.rect = rect4((float)g[0], (float)g[1], (float)g[2], (float)g[3]);
			p.origin = lit.zero2;
			p.m16 = m16(t, 0.0, m16buf);
		}
	}
	if (e->begin_batch != batch) {
		Array b;
		b.resize(5);
		b[0] = s_begin;
		b[1] = batch;
		b[2] = (int64_t)1;
		b[3] = identity;
		b[4] = s_label_who;
		e->begin_op = b;
		e->begin_batch = batch;
	}
	ops.push_back(e->begin_op);
	ops.push_back(font_op);
	uintptr_t vid = array_id(view2);
	Dictionary none;
	int64_t n = 0;
	for (Part &p : e->parts) emit(ops, none, n, p, batch, view2, vid, false, 0);
	return batch;
}

// ---------------------------------------------------------------------------------------------------------------
// SpriteDraw.flatten by age (Visualizer._sprite with ctl {"@depth": true}, then _quads)

void DrawCore::flatten_age(int di, int frame, const Transform2D &xf, const Color &color, int64_t age, std::vector<Quad> &out) {
	Def &info = *defs[di];
	if (!info.exists) return;
	if (info.bitmap) {
		if (info.has_fr) {
			Quad q;
			q.tex_def = di;
			q.xf = xf;
			q.c = color;
			out.push_back(q);
		}
		return;
	}
	const std::vector<Act> &acts = active(info, frame);
	for (const Act &e : acts) {
		if (e.label) continue;  // (want null and the instance a label_)
		const Inst &inst = info.insts[e.idx];
		Def &child = *defs[inst.def];
		int cf = 0;
		if (child.exists && child.frames > 1 && child.no_labels) cf = (int)(age % (int64_t)child.frames);
		size_t n0 = out.size();
		flatten_age(inst.def, cf, xf * e.l, color * e.c, age, out);
		if (inst.bitmap_def && out.size() > n0) {  // (SpriteDraw._mark: depth only, no @items)
			out[n0].has_z = true;
			out[n0].z = inst.depth;
		}
	}
}

static bool same_quad(const Quad &a, const Quad &b) {
	return a.tex_def == b.tex_def && a.has_z == b.has_z && same_bits(a.z, b.z) &&
			std::memcmp(&a.xf, &b.xf, sizeof(Transform2D)) == 0 && std::memcmp(&a.c, &b.c, sizeof(Color)) == 0;
}

void DrawCore::sprite_age(Array ops, int64_t batch, Array view2, const String &def, int64_t frame, const Transform2D &xf,
		int64_t age) {
	AgeCache *c = age_cache.getptr(def);
	if (!c) {
		age_cache.insert(def, AgeCache());
		c = age_cache.getptr(def);
	}
	qbuf.clear();
	flatten_age(def_index(def), (int)frame, xf, Color(1, 1, 1, 1), age, qbuf);
	if (c->parts.size() != qbuf.size()) {
		c->parts.clear();
		c->parts.resize(qbuf.size());
		c->quads.assign(qbuf.size(), Quad());
		for (size_t i = 0; i < qbuf.size(); i++) c->quads[i].tex_def = -1;
	}
	for (size_t i = 0; i < qbuf.size(); i++) {
		const Quad &q = qbuf[i];
		if (!same_quad(c->quads[i], q)) {
			make_part(c->parts[i], q, q.has_z ? q.z : 0.0);
			c->quads[i] = q;
		}
	}
	uintptr_t vid = array_id(view2);
	Dictionary none;
	int64_t n = 0;
	for (Part &p : c->parts) emit(ops, none, n, p, batch, view2, vid, false, 0);
}
