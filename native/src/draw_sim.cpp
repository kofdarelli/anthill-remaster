#include "draw_sim.h"

namespace draw {

void SimKeys::init() {
	const char *names[] = { "id", "pos", "rot", "alive", "zombie", "carrying", "def", "sprite", "type", "anim",
		"anim_speed", "f20", "hp", "maxhp", "radius", "kind", "name", "group", "behavior", "scale", "time", "left",
		"finished", "pd", "aim", "i0c", "Sprite", "Sprites", "DrawGroup", "HeightPriority", "SpriteScale", "Owner",
		"SpritePlayOnce", "SpriteFixedRotation", "main", "gone", "retracting", "shown", "table" };
	Variant *dst[] = { &id, &pos, &rot, &alive, &zombie, &carrying, &def, &sprite, &type, &anim, &anim_speed, &f20,
		&hp, &maxhp, &radius, &kind, &name, &group, &behavior, &scale, &time, &left, &finished, &pd, &aim, &i0c, &Sprite,
		&Sprites, &DrawGroup, &HeightPriority, &SpriteScale, &Owner, &SpritePlayOnce, &SpriteFixedRotation, &main,
		&gone, &retracting, &shown, &table };
	for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) *dst[i] = String(names[i]);
	d_i0 = (int64_t)0;
	d_f0 = 0.0;
	d_f1 = 1.0;
	d_v0 = Vector2();
	d_true = true;
	d_false = false;
	d_idle = String("idle");
	d_dict = Dictionary();
	d_str = String();
	d_ground = String("ground");
	d_sfalse = String("false");
	s_true = String("true");
}

void sim_lists(Object *sim, SimLists &out) {
	out.hive = sim->get("hive");
	out.resources = sim->get("resources");
	out.creeps = sim->get("creeps");
	out.effects = sim->get("effects");
	out.projectiles = sim->get("projectiles");
	out.new_projectiles = sim->get("new_projectiles");
	Object *game = sim->get("game");
	out.res_defs = game->get("resources");
}

bool sim_hive_drawn(const SimLists &l, const SimKeys &k) {
	return !l.hive.is_empty() && vbool(l.hive.get(k.alive, k.d_true));
}

double sim_num(const Dictionary &d, const Variant &key, double def) {
	if (!d.has(key)) return (float)def;
	Variant v = d.get(key, Variant());
	if (v.get_type() == Variant::STRING) {
		String s = v;
		return !s.is_empty() ? (double)(float)s.to_float() : (double)(float)def;
	}
	return (float)vnum(v);
}

bool sim_creep_live(const Dictionary &c, const SimKeys &k) {
	return vbool(c.get(k.alive, k.d_true)) && !vbool(c.get(k.zombie, k.d_false));
}

int64_t sim_creep_carrying(const Dictionary &c, const SimKeys &k) {
	return vint(c.get(k.carrying, k.d_i0));
}

void sim_read_common(const Dictionary &d, const SimKeys &k, EntityView &e) {
	e.d = d;
	e.id = vint(d.get(k.id, k.d_i0));
	e.pos = d.get(k.pos, k.d_v0);
	e.rot = vnum(d.get(k.rot, k.d_f0));
	e.hp = vnum(d.get(k.hp, k.d_f0));
	e.maxhp = vnum(d.get(k.maxhp, k.d_f0));
	e.radius = vnum(d.get(k.radius, k.d_f0));
}

void sim_read_creep(const Dictionary &c, const SimKeys &k, EntityView &e) {
	sim_read_common(c, k, e);
	e.def = c.get(k.def, k.d_dict);
	e.def_id = dict_id(e.def);
	e.sprite = vint(c.get(k.sprite, k.d_i0));
	e.f20 = vnum(c.get(k.f20, k.d_f0));
	e.anim_speed = vnum(c.get(k.anim_speed, k.d_f1));
}

String sim_creep_anim(const Dictionary &c, const SimKeys &k) { return vstr(c.get(k.anim, k.d_idle)); }
String sim_creep_type(const Dictionary &c, const SimKeys &k) { return vstr(c.get(k.type, k.d_nil)); }
bool sim_alive(const Dictionary &d, const SimKeys &k) { return vbool(d.get(k.alive, k.d_true)); }
bool sim_effect_alive(const Dictionary &d, const SimKeys &k) { return vbool(d.get(k.alive, k.d_nil)); }

void sim_read_effect(const Dictionary &d, const SimKeys &k, EntityView &e) {
	e.d = d;
	e.id = vint(d.get(k.id, k.d_i0));
	e.pos = d.get(k.pos, k.d_v0);
	e.rot = vnum(d.get(k.rot, k.d_f0));
	e.scale = vnum(d.get(k.scale, k.d_f1));
	e.time = vnum(d.get(k.time, k.d_f0));
	e.left = vnum(d.get(k.left, k.d_f0));
}

String sim_effect_name(const Dictionary &d, const SimKeys &k) { return vstr(d.get(k.name, k.d_nil)); }
int64_t sim_effect_group(const Dictionary &d, const SimKeys &k) { return vint(d.get(k.group, k.d_i0)); }
int64_t sim_effect_behavior(const Dictionary &d, const SimKeys &k) { return vint(d.get(k.behavior, k.d_i0)); }
void sim_effect_finish(Dictionary d, const SimKeys &k) { d[k.finished] = true; }

bool sim_proj_zombie(const Dictionary &p, const SimKeys &k) { return vbool(p.get(k.zombie, k.d_nil)); }

void sim_read_proj(const Dictionary &p, const SimKeys &k, EntityView &e) {
	e.d = p;
	e.id = vint(p.get(k.id, k.d_i0));
	e.pos = p.get(k.pos, k.d_v0);
	e.rot = vnum(p.get(k.rot, k.d_f0));
	e.aim = p.get(k.aim, k.d_v0);
}

Dictionary sim_proj_def(const Dictionary &p, const SimKeys &k) { return p.get(k.pd, k.d_dict); }

Array sim_creep_trails(Object *trail_sim) { return trail_sim->get("creep_trails"); }

void sim_res_def(const SimLists &l, const Dictionary &r, const SimKeys &k, ResDef &out, bool flags) {
	Dictionary rd = l.res_defs.get(r.get(k.kind, k.d_nil), k.d_dict);
	out.sprite = vstr(rd.get(k.Sprite, k.d_str));
	if (flags) {
		out.play_once = vstr(rd.get(k.SpritePlayOnce, k.d_sfalse)) == k.s_true;
		out.fixed_rotation = vstr(rd.get(k.SpriteFixedRotation, k.d_sfalse)) == k.s_true;
	}
}

double sim_carrier_prio(const Dictionary &carrier, const SimKeys &k) {
	return sim_num(Dictionary(carrier.get(k.def, k.d_dict)), k.HeightPriority, 0.0);
}

void sim_creep_def(const Dictionary &d, int64_t sprite, const SimKeys &k, CreepDefView &out) {
	out.sprite = vstr(d.get(k.Sprite, k.d_str));
	Variant list = d.get(k.Sprites, k.d_nil);
	if (list.get_type() == Variant::ARRAY) {
		Array la = list;
		int64_t ls = la.size();
		if (ls > 0) {
			int64_t ix = sprite % ls;
			if (ix < 0) ix += ls;  // (GDScript's negative index)
			out.sprite = vstr(la[ix]);
		}
	}
	out.draw_group = vstr(d.get(k.DrawGroup, k.d_ground));
	out.prio = sim_num(d, k.HeightPriority, 0.0);
}

double sim_creep_scale(const Dictionary &d, const SimKeys &k) { return sim_num(d, k.SpriteScale, 1.0); }
String sim_creep_owner(const Dictionary &d, const SimKeys &k) { return vstr(d.get(k.Owner, k.d_str)); }

void sim_proj_view(const Dictionary &pd, const SimKeys &k, String &sprite, int64_t &group, int64_t &kind) {
	sprite = vstr(pd.get(k.sprite, k.d_nil));
	group = vint(pd.get(k.i0c, k.d_i0));
	kind = vint(pd.get(k.kind, k.d_i0));
}

bool sim_read_trail(const Dictionary &tr, const SimKeys &k, TrailView &out) {
	out.main = tr.get(k.main, k.d_nil);
	if (out.main.get_type() != Variant::OBJECT) return false;
	out.spline = out.main;
	if (!out.spline) return false;
	if (vbool(tr.get(k.gone, k.d_false))) return false;
	Array table = out.spline->get(k.table);
	double total = 0.0;
	if (!table.is_empty()) {
		Array last = table[table.size() - 1];
		total = vnum(last[1]);
	}
	out.shown = vbool(tr.get(k.retracting, k.d_nil)) ? vnum(tr.get(k.shown, total)) : total;
	out.id = vint(tr.get(k.id, k.d_i0));
	out.kind = vstr(tr.get(k.kind, k.d_nil));
	return true;
}

} // namespace draw
