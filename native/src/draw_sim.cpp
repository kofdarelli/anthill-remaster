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
	return !l.hive.is_empty() && vbool(l.hive.get(k.alive, true));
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
	return vbool(c.get(k.alive, true)) && !vbool(c.get(k.zombie, false));
}

int64_t sim_creep_carrying(const Dictionary &c, const SimKeys &k) {
	return vint(c.get(k.carrying, 0));
}

void sim_read_common(const Dictionary &d, const SimKeys &k, EntityView &e) {
	e.d = d;
	e.id = vint(d.get(k.id, 0));
	e.pos = d.get(k.pos, Vector2());
	e.rot = vnum(d.get(k.rot, 0.0));
	e.hp = vnum(d.get(k.hp, 0.0));
	e.maxhp = vnum(d.get(k.maxhp, 0.0));
	e.radius = vnum(d.get(k.radius, 0.0));
}

void sim_read_creep(const Dictionary &c, const SimKeys &k, EntityView &e) {
	sim_read_common(c, k, e);
	e.def = c.get(k.def, Dictionary());
	e.def_id = dict_id(e.def);
	e.sprite = vint(c.get(k.sprite, 0));
	e.f20 = vnum(c.get(k.f20, 0.0));
	e.anim_speed = vnum(c.get(k.anim_speed, 1.0));
}

String sim_creep_anim(const Dictionary &c, const SimKeys &k) { return vstr(c.get(k.anim, "idle")); }
String sim_creep_type(const Dictionary &c, const SimKeys &k) { return vstr(c.get(k.type, Variant())); }
bool sim_alive(const Dictionary &d, const SimKeys &k) { return vbool(d.get(k.alive, true)); }
bool sim_effect_alive(const Dictionary &d, const SimKeys &k) { return vbool(d.get(k.alive, Variant())); }

void sim_read_effect(const Dictionary &d, const SimKeys &k, EntityView &e) {
	e.d = d;
	e.id = vint(d.get(k.id, 0));
	e.pos = d.get(k.pos, Vector2());
	e.rot = vnum(d.get(k.rot, 0.0));
	e.scale = vnum(d.get(k.scale, 1.0));
	e.time = vnum(d.get(k.time, 0.0));
	e.left = vnum(d.get(k.left, 0.0));
}

String sim_effect_name(const Dictionary &d, const SimKeys &k) { return vstr(d.get(k.name, Variant())); }
int64_t sim_effect_group(const Dictionary &d, const SimKeys &k) { return vint(d.get(k.group, 0)); }
int64_t sim_effect_behavior(const Dictionary &d, const SimKeys &k) { return vint(d.get(k.behavior, 0)); }
void sim_effect_finish(Dictionary d, const SimKeys &k) { d[k.finished] = true; }

bool sim_proj_zombie(const Dictionary &p, const SimKeys &k) { return vbool(p.get(k.zombie, Variant())); }

void sim_read_proj(const Dictionary &p, const SimKeys &k, EntityView &e) {
	e.d = p;
	e.id = vint(p.get(k.id, 0));
	e.pos = p.get(k.pos, Vector2());
	e.rot = vnum(p.get(k.rot, 0.0));
	e.aim = p.get(k.aim, Vector2());
}

Dictionary sim_proj_def(const Dictionary &p, const SimKeys &k) { return p.get(k.pd, Dictionary()); }

Array sim_creep_trails(Object *trail_sim) { return trail_sim->get("creep_trails"); }

} // namespace draw
