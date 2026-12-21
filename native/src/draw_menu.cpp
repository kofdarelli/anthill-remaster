#include "draw_menu.h"
#include "draw_math.h"

#include <godot_cpp/core/class_db.hpp>

using namespace godot;
using namespace draw;

void DrawMenu::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_anim"), &DrawMenu::get_anim);
	ClassDB::bind_method(D_METHOD("get_outro_done"), &DrawMenu::get_outro_done);
	ClassDB::bind_method(D_METHOD("get_origin"), &DrawMenu::get_origin);
	ClassDB::bind_method(D_METHOD("set_origin", "p"), &DrawMenu::set_origin);
	ClassDB::bind_method(D_METHOD("get_on_update"), &DrawMenu::get_on_update);
	ClassDB::bind_method(D_METHOD("set_on_update", "c"), &DrawMenu::set_on_update);
	ADD_PROPERTY(PropertyInfo(Variant::INT, "anim"), "", "get_anim");
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "outro_done"), "", "get_outro_done");
	ADD_PROPERTY(PropertyInfo(Variant::VECTOR2, "origin"), "set_origin", "get_origin");
	ADD_PROPERTY(PropertyInfo(Variant::CALLABLE, "on_update"), "set_on_update", "get_on_update");
	ClassDB::bind_method(D_METHOD("switch_visible"), &DrawMenu::switch_visible);
	ClassDB::bind_method(D_METHOD("start_animation", "n"), &DrawMenu::start_animation);
	ClassDB::bind_method(D_METHOD("exit"), &DrawMenu::exit);
	ClassDB::bind_method(D_METHOD("update", "dt"), &DrawMenu::update);
	ClassDB::bind_method(D_METHOD("set_visible", "item", "v"), &DrawMenu::set_visible);
	ClassDB::bind_method(D_METHOD("set_pos", "item", "p"), &DrawMenu::set_pos);
	ClassDB::bind_method(D_METHOD("goto_and_stop", "item", "label"), &DrawMenu::goto_and_stop);
	ClassDB::bind_method(D_METHOD("goto_and_play", "item", "f"), &DrawMenu::goto_and_play);
	ClassDB::bind_method(D_METHOD("items_do_play", "item"), &DrawMenu::items_do_play);
	ClassDB::bind_method(D_METHOD("arrow_show", "item", "show"), &DrawMenu::arrow_show);
	ClassDB::bind_method(D_METHOD("item_color", "item"), &DrawMenu::item_color);
	ClassDB::bind_method(D_METHOD("item_box", "item"), &DrawMenu::item_box);
	ClassDB::bind_method(D_METHOD("draw_ops", "ops", "batch", "view2", "items", "skip", "has_bar", "bar_rect", "share", "bar_col"), &DrawMenu::draw_ops);
	ClassDB::bind_method(D_METHOD("label_ops", "ops", "batch", "view2", "item", "font", "text", "align", "count", "s"), &DrawMenu::label_ops);
}

// ---------------------------------------------------------------------------------------------------------------
// SpriteClock's tree look-ups and steps (sprite_clock.gd)

static void find_all(Clock &n, const String &name, std::vector<Clock *> &out) {
	for (Clock &k : n.kids) {
		if (k.named(name)) out.push_back(&k);
		find_all(k, name, out);
	}
}

static void find_prefix(Clock &n, const String &prefix, std::vector<Clock *> &out) {
	for (Clock &k : n.kids) {
		if (k.name_begins(prefix)) out.push_back(&k);
		find_prefix(k, prefix, out);
	}
}

static void set_visible_tree(Clock &n, bool v) {
	n.visible = v;
	for (Clock &k : n.kids) set_visible_tree(k, v);
}

static Clock *last_child_at_frame(Clock &n) {
	for (int i = (int)n.kids.size() - 1; i >= 0; i--) {
		Clock &k = n.kids[i];
		if (k.start <= n.frame && n.frame <= k.end) return &k;
	}
	return nullptr;
}

static Clock *first_child_in_order(Clock &n) {
	for (Clock &k : n.kids)
		if (k.start <= n.frame && n.frame <= k.end) return &k;
	return nullptr;
}

static void play_once(Clock &n) {
	n.once = true;
	n.done = false;
	n.frame = 0;
	n.playing = true;
	n.time = 0.0;
}

static void do_play(Clock &n) {
	n.playing = true;
	n.once = false;
	if (n.done) {
		n.done = false;
		n.frame = 0;
		n.time = 0.0;
	}
}

static void goto_and_play_node(Clock &n, int64_t f) {
	if (f < 0) f = 0;
	if (f > n.last) f = n.last;
	n.once = false;
	n.frame = (int)f;
	n.playing = true;
	n.time = f32_mul((double)f, n.dur);
}

// ---------------------------------------------------------------------------------------------------------------
// GameMenu (menu.gd)

void DrawMenu::init(DrawCore *p_core, const String &def, const String &format) {
	core = Ref<DrawCore>(p_core);
	s_quad = String("quad");
	int di = core->def_index(def);
	core->make_clock(root, di, nullptr);
	int f = core->label_frame(di, format);
	if (f < 0) {
		sw = &root;
	} else {
		hold(root, f);
		sw = first_child_in_order(root);
		if (!sw) sw = &root;
	}
	sw->all_kids = true;
	std::vector<Clock *> anims;
	find_prefix(*sw, core->lit.animation, anims);
	for (Clock *n : anims) do_play(*n);
	core->update_clock(root, 0.0);
	sw->visible = false;
}

static const char *const LABELS[] = { "idle", "intro", "outro" };

void DrawMenu::switch_start(int n) {
	anim = n;
	sw->visible = true;
	int f = core->label_frame(sw->def, LABELS[n]);
	if (f >= 0) hold(*sw, f);
	if (n == INTRO || n == OUTRO) {
		Clock *c = last_child_at_frame(*sw);
		if (c) play_once(*c);
	}
}

void DrawMenu::start_animation(int64_t n) {
	switch_start((int)n);
	outro_done = false;
	if (on_update.is_valid()) on_update.call(0.0);
	else update(0.0);
}

void DrawMenu::exit() {
	if (anim != OUTRO) start_animation(OUTRO);
}

void DrawMenu::update(double dt) {
	core->update_clock(root, dt);
	Clock *c = last_child_at_frame(*sw);
	if (c && c->done) {
		c->done = false;
		if (anim == INTRO) switch_start(IDLE);
		else if (anim == OUTRO) outro_done = true;
	}
}

const std::vector<Clock *> &DrawMenu::items(const String &item) {
	auto *f = items_c.getptr(item);
	if (f) return *f;
	std::vector<Clock *> v;
	find_all(*sw, item, v);
	items_c.insert(item, v);
	return *items_c.getptr(item);
}

void DrawMenu::set_visible(const String &item, bool v) {
	for (Clock *n : items(item)) set_visible_tree(*n, v);
}

void DrawMenu::set_pos(const String &item, const Vector2 &p) {
	for (Clock *n : items(item)) {
		n->ov |= OV_POS;
		n->opos = p;
	}
}

void DrawMenu::goto_and_stop(const String &item, const String &label) {
	for (Clock *n : items(item)) {
		int f = core->label_frame(n->def, label);
		if (f >= 0) hold(*n, f);
	}
}

void DrawMenu::goto_and_play(const String &item, int64_t f) {
	for (Clock *n : items(item)) goto_and_play_node(*n, f);
}

void DrawMenu::items_do_play(const String &item) {
	for (Clock *n : items(item)) do_play(*n);
}

void DrawMenu::arrow_show(const String &item, bool show) {
	for (Clock *n : items(item)) {
		if (show && !n->visible) {
			set_visible_tree(*n, true);
			goto_and_play_node(*n, 0);
		} else if (!show) {
			set_visible_tree(*n, false);
		}
	}
}

// ---------------------------------------------------------------------------------------------------------------
// item_state, item_box, item_color

void DrawMenu::collect_chains(Clock *node, std::vector<Link> &path, const String &item, std::vector<std::vector<Link>> &out) {
	for (int i = 0; i < (int)node->kids.size(); i++) {
		Clock *k = &node->kids[i];
		path.push_back(Link{ node, k, i });
		if (k->named(item)) out.push_back(path);
		else collect_chains(k, path, item, out);
		path.pop_back();
	}
}

const std::vector<std::vector<DrawMenu::Link>> &DrawMenu::chains(const String &item) {
	auto *f = chains_c.getptr(item);
	if (f) return *f;
	std::vector<std::vector<Link>> out;
	std::vector<Link> path;
	collect_chains(sw, path, item, out);
	chains_c.insert(item, out);
	return *chains_c.getptr(item);
}

// _local(inst, key, at): the instance's transform at its key, at `at` instead of its own position
static Transform2D local_at(const InstState &st, const Vector2 &at) {
	const double *r = st.raw;
	Vector2 pos = at + Vector2(r[9], r[10]);
	Vector2 sc(r[3] * r[12], r[4] * r[13]);
	return xf_rssp(r[2] + r[11], sc, 0.0, pos);
}

Transform2D DrawMenu::base_xf() {
	if (sw == &root) return xf_rp(0.0, origin);
	for (int i = 0; i < (int)root.kids.size(); i++)
		if (&root.kids[i] == sw) {
			const InstState &st = core->inst_state(core->def_at(root.def), root.frame, i);
			return xf_rp(0.0, origin) * local_at(st, Vector2(st.raw[0], st.raw[1]));
		}
	return xf_rp(0.0, origin);
}

DrawMenu::State DrawMenu::item_state(const String &item, bool vis) {
	State r;
	const auto &cs = chains(item);
	if (cs.empty()) return r;
	Transform2D base = base_xf();
	for (const auto &chain : cs) {
		Transform2D xf = base;
		Color col(1, 1, 1, 1);
		bool ok = true;
		Clock *last = nullptr;
		for (const Link &l : chain) {
			Clock *node = l.node;
			Clock *k = l.kid;
			if ((vis && !k->visible) || node->frame < k->start || node->frame > k->end) {
				ok = false;
				break;
			}
			const InstState &st = core->inst_state(core->def_at(node->def), node->frame, l.idx);
			if (vis && !st.visible) {
				ok = false;
				break;
			}
			if (!(k->ov & OV_POS)) xf = xf * st.l;
			else xf = xf * local_at(st, k->opos);
			col = col * st.c;
			last = k;
		}
		if (ok) {
			r.ok = true;
			r.xf = xf;
			r.col = col;
			r.node = last;
			return r;
		}
	}
	return r;
}

Color DrawMenu::item_color(const String &item) {
	State st = item_state(item, true);
	if (!st.ok || !sw->visible) return Color(0, 0, 0, 0);
	return st.col;
}

Rect2 DrawMenu::item_box(const String &item) {
	State st = item_state(item, false);
	if (!st.ok) return Rect2();
	const std::vector<Vector2> &pts = core->bounds_points(core->def_at(st.node->def));
	if (pts.size() < 3) return Rect2(st.xf.columns[2], Vector2());
	Rect2 r(st.xf.xform(pts[0]), Vector2());
	for (const Vector2 &q : pts) r = r.expand(st.xf.xform(q));
	return r;
}

// ---------------------------------------------------------------------------------------------------------------
// AbstractMenu::Draw (SpriteDraw.flatten_live with ctl {"@depth": true, ["@items": true], [skip: false]})

void DrawMenu::flatten_live(Clock &node, const Transform2D &xf, const Color &color, bool items_flag, const String &skip,
		bool under_item, std::vector<Quad> &out) {
	Def &info = core->def_at(node.def);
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
	int frame = node.frame;
	dc_nodes.push_back({ &node, frame });
	const std::vector<Act> &acts = core->active_all(info, frame);
	for (const Act &e : acts) {
		const Inst &inst = info.insts[e.idx];
		Clock &kid = node.kids[e.idx];
		if (!skip.is_empty() && inst.name == skip) continue;  // (ctl names it false)
		dc_kids.push_back(KidSnap{ &kid, kid.visible, kid.ov, kid.opos, kid.orot, kid.oscale, kid.otint });
		if (!kid.visible) continue;
		Transform2D local;
		Color c;
		const InstState &st = core->inst_state(info, frame, e.idx);
		if (kid.ov == 0) {
			local = st.l;
			c = color * st.c;
		} else {
			const double *r = st.raw;
			Vector2 base = (kid.ov & OV_POS) ? kid.opos : Vector2(r[0], r[1]);
			Vector2 pos = base + Vector2(r[9], r[10]);
			double rot = ((kid.ov & OV_ROT) ? kid.orot : r[2]) + r[11];
			Vector2 sc(r[3] * r[12], r[4] * r[13]);
			if (kid.ov & OV_SCALE) sc = Vector2((double)kid.oscale.x * r[12], (double)kid.oscale.y * r[13]);
			double rgba[4] = { r[5], r[6], r[7], r[8] };
			if (kid.ov & OV_TINT) {
				rgba[0] = kid.otint.r;
				rgba[1] = kid.otint.g;
				rgba[2] = kid.otint.b;
				rgba[3] = kid.otint.a;
			}
			c = color * Color(rgba[0] * r[14], rgba[1] * r[15], rgba[2] * r[16], rgba[3] * r[17]);
			local = xf_rssp(rot, sc, 0.0, pos);
		}
		bool ui = under_item || inst.name.begins_with(core->lit.button_) || inst.name.begins_with(core->lit.progress_);
		size_t n0 = out.size();
		flatten_live(kid, xf * local, c, items_flag, skip, ui, out);
		if (inst.bitmap_def && out.size() > n0) {  // (SpriteDraw._mark)
			out[n0].has_z = true;
			out[n0].z = inst.depth;
			if (items_flag && ui) out[n0].flags = 4;
		}
	}
}

void DrawMenu::emit(Array &ops, Part &p, int64_t batch, const Array &view, uintptr_t vid) {
	if (p.op_batch != batch || p.op_view != vid || p.op.get_type() == Variant::NIL) {
		Array op;
		op.resize(9);
		op[0] = s_quad;
		op[1] = batch;
		op[2] = p.tex;
		op[3] = p.c32;
		op[4] = p.rect;
		op[5] = p.origin;
		op[6] = p.flags;
		op[7] = p.m16;
		op[8] = view;
		p.op = op;
		p.op_batch = batch;
		p.op_view = vid;
		p.view_ref = view;
	}
	ops.push_back(p.op);
}

static bool same_xf(const Transform2D &a, const Transform2D &b) { return std::memcmp(&a, &b, sizeof(Transform2D)) == 0; }

static Variant rect_array(double x, double y, double w, double h) {
	PackedFloat64Array p;
	p.resize(4);
	double *d = p.ptrw();
	d[0] = x;
	d[1] = y;
	d[2] = w;
	d[3] = h;
	return Array(p);
}

void DrawMenu::draw_ops(Array ops, int64_t batch, Array view2, bool items_flag, const String &skip, bool has_bar,
		const Rect2 &bar_rect, double share, const Color &bar_col) {
	if (!sw->visible) return;
	Transform2D base = base_xf();
	bool hold_ok = dc_valid && dc_items == items_flag && dc_skip == skip && same_xf(dc_base, base);
	if (hold_ok)
		for (auto &v : dc_nodes)
			if (v.first->frame != v.second) {
				hold_ok = false;
				break;
			}
	if (hold_ok)
		for (const KidSnap &k : dc_kids) {
			const Clock &c = *k.k;
			if (c.visible != k.visible || c.ov != k.ov || (c.ov & OV_POS && !(same_bits(c.opos.x, k.opos.x) && same_bits(c.opos.y, k.opos.y))) ||
					(c.ov & OV_ROT && !same_bits(c.orot, k.orot)) ||
					(c.ov & OV_SCALE && !(same_bits(c.oscale.x, k.oscale.x) && same_bits(c.oscale.y, k.oscale.y))) ||
					(c.ov & OV_TINT && std::memcmp(&c.otint, &k.otint, sizeof(Color)) != 0)) {
				hold_ok = false;
				break;
			}
		}
	if (!hold_ok) {
		dc_nodes.clear();
		dc_kids.clear();
		dc_quads.clear();
		flatten_live(*sw, base, Color(1, 1, 1, 1), items_flag, skip, false, dc_quads);
		dc_parts.clear();
		dc_parts.resize(dc_quads.size());
		for (size_t i = 0; i < dc_quads.size(); i++) {
			const Quad &q = dc_quads[i];
			const Def &d = core->def_at(q.tex_def);
			Part &p = dc_parts[i];
			p.tex = d.tex;
			p.rect = d.rect;
			p.origin = d.origin;
			p.c32 = c32(q.c);
			p.flags = q.flags;
			p.m16 = m16(q.xf, q.has_z ? q.z : 0.0);
		}
		dc_valid = true;
		dc_items = items_flag;
		dc_skip = skip;
		dc_base = base;
	}
	uintptr_t vid = array_id(view2);
	for (size_t i = 0; i < dc_parts.size(); i++) {
		const Quad &q = dc_quads[i];
		if (has_bar && core->def_at(q.tex_def).rect_r == bar_rect) {
			// the wave bar: cut to the wave's share, coloured
			Part p = dc_parts[i];
			Vector2 sz(bar_rect.size.x * share, bar_rect.size.y);
			p.rect = rect_array(bar_rect.position.x, bar_rect.position.y, sz.x, sz.y);
			p.c32 = c32(q.c * bar_col);
			p.op = Variant();
			emit(ops, p, batch, view2, vid);
			continue;
		}
		emit(ops, dc_parts[i], batch, view2, vid);
	}
}

// ---------------------------------------------------------------------------------------------------------------
// Labels (Visualizer._label_at, BmFont.draw)

std::shared_ptr<DrawMenu::Layout> DrawMenu::layout(LabelCache &c, const String &font, const String &text, const Rect2 &box, int64_t align) {
	if (c.lay && c.align == align && std::memcmp(&c.box, &box, sizeof(Rect2)) == 0 && c.text == text && c.font == font) return c.lay;
	Array a = core->helper()->call("_nat_layout", font, text, box, align);
	auto l = std::make_shared<Layout>();
	l->ents = a[0];
	l->bounds = a[1];
	l->page = a[2];
	c.lay = l;
	c.font = font;
	c.text = text;
	c.box = box;
	c.align = align;
	return l;
}

void DrawMenu::label_ops(Array ops, int64_t batch, Array view2, const String &item, const String &font, const String &text,
		int64_t align, int64_t count, double s) {
	Rect2 box = item_box(item);
	Color color = item_color(item);
	LabelCache *c = labels_c.getptr(item);
	if (!c) {
		labels_c.insert(item, LabelCache());
		c = labels_c.getptr(item);
	}
	std::shared_ptr<Layout> lay = layout(*c, font, text, box, align);
	const Rect2 &lb = lay->bounds;
	double tx = f32_add(f32_add(f32_sub(f32_mul(lb.size.x, 0.5), lb.position.x), box.position.x), f32_mul(f32_mul(lb.size.x, -0.5), s));
	double ty = f32_add(f32_add(f32_sub(f32_mul(lb.size.y, 0.5), lb.position.y), box.position.y), f32_mul(f32_mul(lb.size.y, -0.5), s));
	int64_t ci = c32(color);
	if (!(c->p_lay == lay && c->p_count == count && c->p_c32 == ci && same_bits(c->p_tx, tx) && same_bits(c->p_ty, ty) && same_bits(c->p_s, s))) {
		Transform2D xf(Vector2(s, 0), Vector2(0, s), Vector2(tx, ty));
		int64_t ne = lay->ents.size() / 6;
		int64_t n = count < 0 ? ne : std::min(count, ne);
		c->parts.clear();
		c->parts.resize(n);
		const double *e = lay->ents.ptr();
		for (int64_t i = 0; i < n; i++) {
			const double *g = e + i * 6;
			Transform2D t = xf;
			t.columns[2] = xf.xform(Vector2(g[4], g[5]));
			Part &p = c->parts[i];
			p.tex = lay->page;
			p.c32 = ci;
			p.rect = rect_array((float)g[0], (float)g[1], (float)g[2], (float)g[3]);
			p.origin = core->lit.zero2;
			p.m16 = m16(t, 0.0);
		}
		c->p_lay = lay;
		c->p_count = count;
		c->p_c32 = ci;
		c->p_tx = tx;
		c->p_ty = ty;
		c->p_s = s;
	}
	uintptr_t vid = array_id(view2);
	for (Part &p : c->parts) emit(ops, p, batch, view2, vid);
}
