// SimCore: the creep simulator (game/sim/creep_sim.gd), function for function; each keeps the GDScript's float32
// steps (sim_math.h) and its order of random draws, inputs and entity ids.
#include "sim_core.h"
#include "sim_keys.h"
#include <algorithm>
#include <godot_cpp/templates/sort_array.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

using namespace godot;
using namespace sim;

static constexpr double FAR = 1000.0;

enum Instr { IN_FOLLOW_PATH, IN_MOVE_TARGET, IN_TURN_LEFT, IN_TURN_RIGHT, IN_ATTACK, IN_SUB_GATHER, IN_WOBBLY, IN_FLY_HOME,
	IN_FLY_BOMB, IN_GATHER, IN_FIND_RESOURCE, IN_FIND_CLOSEST_HIVE, IN_FIND_CLOSEST_RESOURCE, IN_RANDOM_DIRECTOR,
	IN_FIND_ATTACKER, IN_FIND_FLEE, IN_FLEE, IN_FIND_PREFERRED, IN_FIND_NEW_PREFERRED, IN_FIND_PREFERRED_TERRITORY,
	IN_RANDOM_TERRITORY, IN_HOLD_TERRITORY, IN_IDLE, IN_SPAWN_CREEPS, IN_STRAIGHTEN, IN_MOVE_FORWARD, IN_SWITCH,
	IN_SHIELD_ATTACK, IN_SHIELD_DONE, IN_SUICIDE, IN_FACE_TARGET, IN_ATTACK_SIMULTANEOUS, IN_FLY_WOBBLY, IN_FLY_LEFT,
	IN_FLY_RIGHT, IN_FLY_TARGET, IN_FLY_ATTACK };

static int anim_of(const String &s) {
	if (s == "idle") return ANIM_IDLE;
	if (s == "walk") return ANIM_WALK;
	if (s == "attack") return ANIM_ATTACK;
	if (s == "attack_once") return ANIM_ATTACK_ONCE;
	if (s == "done") return ANIM_DONE;
	return ANIM_OTHER;
}

// CreepSim.on_creep_created (the fields GDScript merged in)
void SimCore::on_creep_created(Creep *c) {
	const CreepDef *d = c->cd;
	c->heading = 0.0;
	c->target = 0;
	c->speedmul = 1.0;
	c->anim = ANIM_IDLE;
	c->anim_speed = 1.0;
	c->fresh = true;
	if (in_update) add_pusher(c);
	c->settled = false;
	c->vstate = -1;
	c->state = -1;
	c->score_mul = 1.0;
	c->ammo = d->ammo_max;
	if (d->hive_spawner) {
		for (const SpawnDefT &t : d->spawn_defs) {
			SpawnEntry e;
			e.d = &t;
			c->spawn_defs.push_back(e);
		}
	}
	if (d->territorial) c->territory = c->pos;
}

void SimCore::add_pusher(Creep *c) {
	if ((c->cd->group & 0x15) != 0) {
		c->pi = (int)pushers.size();
		pushers.push_back(c);
		pmax_rad = maxf(pmax_rad, c->radius);
	} else {
		c->pi = -1;
	}
}

// CreepSim.update
void SimCore::creep_update(double dt) {
	pushers.clear();
	pmax_rad = 0.0;
	for (Creep *c : creeps) add_pusher(c);
	in_update = true;
	for (size_t i = 0; i < creeps.size(); i++) {
		Creep *c = creeps[i];
		if (c->fresh || !c->alive) continue;
		timers(c, dt);
		run(c, dt);
		if (c->cd->mass != 0.0 && !c->in_group) {
			V2 push = find_creep_pushing_creep(c);
			if (push.x != 0.0 || push.y != 0.0) set_position(c, V2(mla(c->pos.x, dt, push.x), mla(c->pos.y, dt, push.y)));
		}
		update_cell(c);
		for (int64_t a : c->attached_creeps) {
			Ent *sc = ent(a);
			if (sc) update_cell(sc);
		}
	}
	for (Creep *c : creeps) {
		if (c->carrying != 0 && c->cd->is_group && c->alive) {
			Ent *r = ent(c->carrying);
			if (r) {
				set_position(r, c->pos);
				update_cell(r);
			}
		}
	}
	for (Creep *c : creeps) c->fresh = false;
	in_update = false;
}

// CreepSim._timers
void SimCore::timers(Creep *c, double dt) {
	double beat = r32(dt + c->beat);
	if (beat > 0.25) {
		c->beat = 0.0;
		input(c, I_HEARTBEAT);
	} else {
		c->beat = beat;
	}
	double sb = c->statebeat;
	if (sb > 0.0) {
		sb = r32(sb - dt);
		if (sb <= 0.0) {
			c->statebeat = 0.0;
			input(c, I_STATEBEAT);
		} else {
			c->statebeat = sb;
		}
	}
	double mb = c->movebeat;
	if (mb > 0.0) {
		mb = r32(mb - dt);
		if (mb <= 0.0) {
			c->movebeat = 0.0;
			input(c, I_MOVEBEAT);
		} else {
			c->movebeat = mb;
		}
	}
	if (c->cool68 > 0.0) c->cool68 = maxf(r32(c->cool68 - dt), 0.0);
	if (c->cool70 > 0.0) c->cool70 = maxf(r32(c->cool70 - dt), 0.0);
	if (c->speedmul < 1.0) {
		double inc = 1.0;
		if (0.0 < c->speedmul) inc = add(div(0.15000000596046448, c->speedmul), 0.25);
		c->speedmul = add(c->speedmul, mul(inc, dt));
	}
	if (c->cd->owner == 1 && c->statebeat == 0.0) c->statebeat = 0.25;
}

// --- the behaviour machines ----------------------------------------------------------------------------------

void SimCore::input(Creep *c, int ev) {
	int id = inp_id[ev];
	if (rng.tracing) {
		Array a;
		a.append(c->id);
		a.append("in");
		a.append(names.strs[id]);
		trace.append(a);
	}
	if (std::find(c->pending.begin(), c->pending.end(), id) == c->pending.end()) c->pending.push_back(id);
	c->settled = false;
}

int SimCore::mstate_get(Creep *c, int path, int dflt) {
	for (const MState &m : c->mstate)
		if (m.path == path) return m.state;
	return dflt;
}

void SimCore::mstate_set(Creep *c, int path, int st) {
	for (MState &m : c->mstate)
		if (m.path == path) {
			m.state = st;
			return;
		}
	c->mstate.push_back({path, st});
}

int SimCore::path_join(int path, int st) {
	int64_t k = ((int64_t)path << 32) | (uint32_t)st;
	auto it = path_cache.find(k);
	if (it != path_cache.end()) return it->second;
	std::string s = key(names.strs[path]) + "/" + key(names.strs[st]);
	int id = names.id(s);
	if ((int)instr_of.size() < (int)names.strs.size()) instr_of.resize(names.strs.size(), -1);
	path_cache[k] = id;
	return id;
}

// CreepSim._machine_update
void SimCore::machine_update(Creep *c, int path, const MachineDef *m) {
	while (!c->pending.empty()) {
		int st = mstate_get(c, path, m->start);
		auto si = m->states.find(st);
		const StateDef *sd = si != m->states.end() ? &si->second : nullptr;
		bool fired_here = false;
		if (sd) {
			for (const auto &w : sd->order) {
				auto pi = std::find(c->pending.begin(), c->pending.end(), w.first);
				if (pi != c->pending.end()) {
					c->pending.erase(pi);
					mstate_set(c, path, w.second);
					fired_here = true;
					fired = true;
				}
			}
		}
		if (!fired_here) {
			if (sd && sd->machine) {
				auto mi = machines.find(st);
				if (mi != machines.end()) machine_update(c, path_join(path, st), &mi->second);
			}
			return;
		}
	}
}

// CreepSim.virtual_state
int SimCore::virtual_state(Creep *c) {
	int path = c->cd->machine;
	auto mi = machines.find(path);
	if (mi == machines.end()) return -1;
	const MachineDef *m = &mi->second;
	int st = mstate_get(c, path, m->start);
	while (true) {
		auto si = m->states.find(st);
		if (si == m->states.end() || !si->second.machine) return st;
		path = path_join(path, st);
		auto mj = machines.find(st);
		if (mj == machines.end()) return st;
		m = &mj->second;
		st = mstate_get(c, path, m->start);
	}
}

// CreepSim._run
void SimCore::run(Creep *c, double dt) {
	auto mi = machines.find(c->cd->machine);
	if (mi == machines.end()) return;
	const MachineDef *m = &mi->second;
	for (int i = 0; i < 9; i++) {
		if (!c->settled) {
			fired = false;
			machine_update(c, c->cd->machine, m);
			c->settled = true;
			if (fired || c->vstate < 0) c->vstate = virtual_state(c);
		}
		int s = c->vstate;
		c->state = s;
		if (rng.tracing) {
			Array a;
			a.append(c->id);
			a.append("fn");
			a.append(s < 0 ? String() : names.strs[s]);
			trace.append(a);
		}
		int r = 0;
		int ins = (s >= 0 && s < (int)instr_of.size()) ? instr_of[s] : -1;
		switch (ins) {
			case IN_FOLLOW_PATH: r = follow_path(c, dt); break;
			case IN_MOVE_TARGET: r = move_target(c, dt); break;
			case IN_TURN_LEFT: r = turn(c, dt, -1.0); break;
			case IN_TURN_RIGHT: r = turn(c, dt, 1.0); break;
			case IN_ATTACK: r = attack(c, dt); break;
			case IN_SUB_GATHER: r = sub_gather_resource(c); break;
			case IN_WOBBLY: r = wobbly_director(c, dt); break;
			case IN_FLY_HOME: r = fly_home(c, dt); break;
			case IN_FLY_BOMB: r = fly_bomb(c, dt); break;
			case IN_GATHER: r = gather_resource(c, dt); break;
			case IN_FIND_RESOURCE: r = find_resource(c, c->has_home ? c->home != 0 : false); break;
			case IN_FIND_CLOSEST_HIVE: r = find_closest_hive(c); break;
			case IN_FIND_CLOSEST_RESOURCE: r = find_closest_resource(c); break;
			case IN_RANDOM_DIRECTOR: r = random_director(c); break;
			case IN_FIND_ATTACKER: r = find_attacker(c); break;
			case IN_FIND_FLEE: r = find_enemy_to_flee_from(c); break;
			case IN_FLEE: r = flee(c); break;
			case IN_FIND_PREFERRED: r = find_preferred_enemy(c, nullptr, -1.0, I_FOUND_ENEMY, I_NOT_FOUND_ENEMY); break;
			case IN_FIND_NEW_PREFERRED: r = find_preferred_enemy(c, nullptr, -1.0, I_FOUND_NEW_ENEMY, I_NOT_FOUND_NEW_ENEMY); break;
			case IN_FIND_PREFERRED_TERRITORY: {
				V2 t = c->territory;
				r = find_preferred_enemy(c, &t, c->cd->territory_r, I_FOUND_ENEMY, I_NOT_FOUND_ENEMY);
				break;
			}
			case IN_RANDOM_TERRITORY: r = random_territory_director(c, dt); break;
			case IN_HOLD_TERRITORY: r = hold_territory(c, dt); break;
			case IN_IDLE: r = idle(c); break;
			case IN_SPAWN_CREEPS: r = spawn_creeps(c, dt); break;
			case IN_STRAIGHTEN: r = straighten_director(c, dt); break;
			case IN_MOVE_FORWARD: r = move_forward_target(c, dt); break;
			case IN_SWITCH: r = attacked_switch_to_creep(c); break;
			case IN_SHIELD_ATTACK: r = shield_attack(c); break;
			case IN_SHIELD_DONE: r = shield_done(c); break;
			case IN_SUICIDE: r = suicide(c); break;
			case IN_FACE_TARGET: r = face_target(c, dt); break;
			case IN_ATTACK_SIMULTANEOUS: r = attack_simultaneous(c, dt); break;
			case IN_FLY_WOBBLY: r = fly_wobbly_director(c); break;
			case IN_FLY_LEFT: r = fly_turn(c, dt, -1.0); break;
			case IN_FLY_RIGHT: r = fly_turn(c, dt, 1.0); break;
			case IN_FLY_TARGET: r = fly_target(c, dt); break;
			case IN_FLY_ATTACK: r = fly_attack(c, dt); break;
			default: {
				String sn = s < 0 ? String() : names.strs[s];
				if (!d_missing.has(sn)) {
					d_missing[sn] = true;
					UtilityFunctions::push_warning(String("CreepSim: instruction ") + sn + String(" not ported (") + c->cd->type + String(")"));
				}
				r = 0;
			}
		}
		if (r == 0 || !c->alive) return;
	}
}

// --- instructions ---------------------------------------------------------------------------------------------

Hive *SimCore::hive_for() {
	return (hive && hive->alive) ? hive.get() : nullptr;
}

int SimCore::find_closest_hive(Creep *c) {
	Hive *h = hive_for();
	if (h) {
		c->target = h->id;
		input(c, I_FOUND_HIVE);
	} else {
		input(c, I_NOT_FOUND_HIVE);
	}
	return 1;
}

int SimCore::find_closest_resource(Creep *c) {
	Res *best = nullptr;
	double bd = FLT_MAX_D;
	V2 cp = c->pos;
	for (Res *r : resources) {
		if (r->attached != 0 || r->cat != 0 || !r->alive) continue;
		double dx = r32(r->pos.x - cp.x);
		double dy = r32(r->pos.y - cp.y);
		double dxx = r32(dx * dx);
		double d = r32(std::sqrt(r32(dxx + r32(dy * dy))));
		if (d < bd) {
			best = r;
			bd = d;
		}
	}
	if (!best) {
		c->seeking = false;
		input(c, I_NOT_FOUND_RESOURCE);
	} else {
		c->target = best->id;
		input(c, I_FOUND_RESOURCE);
	}
	return 1;
}

int64_t SimCore::cell_key(const Ent *o) {
	return (((int64_t)o->cy * 8 + o->cx) << 40) | o->cell_seq;
}

int SimCore::find_resource(Creep *c, bool ant) {
	double reach = add(c->radius, 60.0);
	Res *found = nullptr;
	bool free_ = c->carrying == 0 && !c->resume_skip && !c->in_group;
	int64_t best_key = -1;
	if (free_) {
		for (Res *r : resources) {
			if (!r->alive || r->cat == 1) continue;
			int64_t k = cell_key(r);
			if (best_key >= 0 && k > best_key) continue;
			if (r->cat == 2 && !ant && r->rd->value < 1.0) continue;
			double dx = r32(r->pos.x - c->pos.x);
			double dy = r32(r->pos.y - c->pos.y);
			double dxx = r32(dx * dx);
			double d2 = r32(dxx + r32(dy * dy));
			if (!(d2 < r32(reach * reach))) continue;
			Ent *g = ent(r->group);
			if (g && g->ek == E_CREEP && r->rd->weight <= ((Creep *)g)->strength) continue;
			found = r;
			best_key = k;
		}
	}
	if (!found) {
		c->seeking = false;
		input(c, I_NOT_FOUND_RESOURCE);
	} else {
		bool heals = found->rd->gives_health;
		if (!ant) {
			if (heals) {
				input(c, I_NOT_FOUND_RESOURCE);
				return 1;
			}
		} else {
			Ent *home = c->has_home ? ent(c->home) : nullptr;
			if (!home) return 1;
			if (heals && std::fabs(sub(home->hp, home->maxhp)) < 0.0010000000474974513) {
				input(c, I_NOT_FOUND_RESOURCE);
				return 1;
			}
		}
		c->target = found->id;
		c->cool6c = 0.0;
		c->has_wp = false;
		input(c, I_FOUND_RESOURCE);
	}
	return 1;
}

int SimCore::find_enemy_to_flee_from(Creep *c) {
	double R = c->cd->search_radius;
	int64_t mask = c->cd->target_mask;
	bool any = c->cd->owner != 1 || !courage;
	Creep *first = nullptr;
	int64_t first_key = -1;
	V2 cp = c->pos;
	for (Creep *o : creeps) {
		if ((o->cd->group & mask) == 0 || o == c || o->fresh || !o->alive || o->zombie) continue;
		if (!any && !o->cd->scary) continue;
		double dx = r32(o->pos.x - cp.x);
		double dy = r32(o->pos.y - cp.y);
		double rr = r32(R + o->radius);
		double dxx = r32(dx * dx);
		double d2 = r32(dxx + r32(dy * dy));
		if (d2 < r32(rr * rr)) {
			int64_t k = cell_key(o);
			if (first_key < 0 || k < first_key) {
				first = o;
				first_key = k;
			}
		}
	}
	if (!first) {
		input(c, I_NOT_FOUND_ENEMY);
		return 1;
	}
	c->target = first->id;
	c->cool6c = 0.0;
	input(c, I_FOUND_ENEMY);
	return 1;
}

int SimCore::flee(Creep *c) {
	if (!c->resume_skip) {
		Trail *t = get_trail(c->trail);
		if (t) skip_path(c, t);
		c->has_wp = false;
		c->resume_skip = true;
	}
	input(c, I_DONE_FLEEING);
	return 1;
}

int SimCore::find_attacker(Creep *c) {
	if (!c->seeking && ent(c->attacker)) {
		c->target = c->attacker;
		c->cool6c = 0.0;
		input(c, I_FOUND_ATTACKER);
	} else {
		input(c, I_NOT_FOUND_ATTACKER);
	}
	return 1;
}

namespace {
struct RankCmp {
	const std::vector<String> *pref = nullptr;
	int64_t rank(const Creep *o) const {
		for (size_t i = 0; i < pref->size(); i++)
			if ((*pref)[i] == o->cd->type) return (int64_t)i;
		return (int64_t)pref->size();
	}
	bool operator()(Creep *const &a, Creep *const &b) const { return rank(a) < rank(b); }
};
} // namespace

int SimCore::find_preferred_enemy(Creep *c, const V2 *centre, double radius, int found, int not_found) {
	double R = radius < 0.0 ? c->cd->search_radius : radius;
	V2 at = centre ? *centre : c->pos;
	double q = maxf(R, 80.0);
	int64_t mask = c->cd->target_mask;
	struct K {
		int64_t k0, k1, k2, k3;
		Creep *o;
	};
	std::vector<K> cands;
	for (Creep *o : creeps) {
		if (o == c || o->fresh || !o->alive || (o->cd->group & mask) == 0) continue;
		double dx = sub(o->pos.x, at.x);
		double dy = sub(o->pos.y, at.y);
		double d2 = add(mul(dx, dx), mul(dy, dy));
		double qr = add(q, o->radius);
		if (d2 < mul(qr, qr)) {
			int64_t g = o->cd->group & mask;
			int64_t bit = 0;
			while (g > 1 && (g & 1) == 0) {
				g >>= 1;
				bit += 1;
			}
			cands.push_back({o->cy, o->cx, bit, o->cell_seq, o});
		}
	}
	std::sort(cands.begin(), cands.end(), [](const K &a, const K &b) {
		if (a.k0 != b.k0) return a.k0 < b.k0;
		if (a.k1 != b.k1) return a.k1 < b.k1;
		if (a.k2 != b.k2) return a.k2 < b.k2;
		return a.k3 < b.k3;
	});
	std::vector<Creep *> list;
	list.reserve(cands.size());
	for (auto &k : cands) list.push_back(k.o);
	if (!c->cd->preferred.empty() && !list.empty()) {
		// Array.sort_custom: the engine's introsort (not stable past 16 entries), so the same algorithm here
		SortArray<Creep *, RankCmp, false> sorter;
		sorter.compare.pref = &c->cd->preferred;
		sorter.sort(list.data(), (int64_t)list.size());
	}
	for (Creep *o : list) {
		if (o->cd->owner == 2) continue;
		if (o->cd->group == 0x80 && o->bunker_of != 0) {
			if (get_creep(o->bunker_of, true)) continue;
			o->bunker_of = 0;
		}
		Ent *tgt = ent(o->target);
		bool ok = tgt && tgt == hive.get();
		if (!ok) {
			double dx = sub(at.x, o->pos.x);
			double dy = sub(at.y, o->pos.y);
			double rr = add(o->radius, R);
			ok = add(mul(dx, dx), mul(dy, dy)) < mul(rr, rr);
		}
		if (ok) {
			c->target = o->id;
			c->cool6c = 0.0;
			input(c, found);
			return 1;
		}
	}
	input(c, not_found);
	return 1;
}

int SimCore::follow_path(Creep *c, double dt) {
	Trail *t = get_trail(c->trail);
	if (!t) return 0;
	if (!c->on_path) {
		if (!c->has_wp) resume_path(c, t);
	} else {
		if (t->retracting) skip_path(c, t);
		bool need = true;
		if (c->has_wp) {
			double dx = r32(c->pos.x - c->wp.x);
			double dy = r32(c->pos.y - c->wp.y);
			double dxx = r32(dx * dx);
			double d = r32(std::sqrt(r32(dxx + r32(dy * dy))));
			if (d >= 4.0) {
				need = false;
			} else {
				double tot = t->side.n() ? t->side.total() : 4.0;
				if (c->path_pos > tot) return_ant(c);
			}
		}
		if (need) {
			double s = add(c->path_pos, 16.0);
			c->wp = t->side.get_point(s);
			c->has_wp = true;
			c->path_pos = s;
		}
	}
	if (c->has_wp) {
		double step = mul(move_speed(c), dt);
		int r = update_position_and_rotation(c, dt, c->wp.x, c->wp.y, step, 0.0);
		if (r != 0 && !c->on_path) {
			c->has_wp = false;
			c->on_path = true;
			if (c->carrying != 0) skip_path(c, t);
		}
	}
	return 0;
}

int SimCore::gather_resource(Creep *c, double dt) {
	Ent *re = ent(c->target);
	c->on_path = false;
	if (!re || re->ek != E_RES) return done_gather(c);
	Res *r = (Res *)re;
	if (r->cat != 0) {
		double speed = move_speed(c);
		Ent *ge = ent(r->group);
		V2 p = r->pos;
		if (ge && ge->ek == E_CREEP) {
			Creep *g = (Creep *)ge;
			if (g->strength >= r->rd->weight) return done_gather(c);
			p = sub_creep_position(g, (int64_t)g->attached_creeps.size());
		}
		if (update_position_and_rotation(c, dt, p.x, p.y, mul(speed, dt), 0.0) != 0) attach_creep(c, r);
		return 0;
	}
	if (c->carrying != 0 || c->resume_skip) return done_gather(c);
	if (c->has_wp) {
		if (can_attack_object(c, r)) {
			c->has_wp = false;
			return 0;
		}
		double step = mul(move_speed(c), dt);
		if (update_position_and_rotation(c, dt, c->wp.x, c->wp.y, step, 0.0) != 0) c->has_wp = false;
		return 0;
	}
	if (attack_target(c, r, dt)) return 0;
	c->has_wp = true;
	c->wp = r->pos;
	return 0;
}

int SimCore::done_gather(Creep *c) {
	c->group = 0;
	input(c, I_DONE_GATHER);
	return 1;
}

int SimCore::sub_gather_resource(Creep *c) {
	if (ent(c->group) && c->in_group) return 0;
	c->has_wp = false;
	input(c, I_DONE_SUB_GATHER);
	return 1;
}

V2 SimCore::sub_creep_position(Creep *g, int64_t i) {
	double ws = (double)worker_strength;
	int64_t places = (int64_t)div(add(add((double)g->weight, -1.0), ws), ws);
	double t = places > 0 ? div((double)i, (double)places) : 0.0;
	const Outline *ol = g->outline;
	V2 off(0.0, 0.0);
	if (ol && ol->raw.size() >= 1) off = polygon_point_at_length(ol, g->outline_rot, mul(t, ol->length));
	return V2(add(off.x, g->pos.x), add(off.y, g->pos.y));
}

static V2 turned(const std::pair<double, double> &p, double c, double s, double ang) {
	double x = r32(p.first);
	double y = r32(p.second);
	if (ang == 0.0) return V2(x, y);
	return V2(sub(mul(x, c), mul(y, s)), add(mul(x, s), mul(y, c)));
}

V2 SimCore::polygon_point_at_length(const Outline *ol, double ang, double l) {
	double per = ol->length;
	if (l > 0.0) l = fmodf32(l, per);
	else if (l < 0.0) l = sub(per, fmodf32(l, per));
	double c = cosf32(ang);
	double s = sinf32(ang);
	V2 prev = turned(ol->raw[0], c, s, ang);
	for (size_t k = 1; k < ol->raw.size(); k++) {
		V2 cur = turned(ol->raw[k], c, s, ang);
		double dx = sub(cur.x, prev.x);
		double dy = sub(cur.y, prev.y);
		double seg = sqrt32(mla(mul(dx, dx), dy, dy));
		if (l <= seg && seg > 0.0) {
			double f = div(l, seg);
			return V2(mla(prev.x, dx, f), mla(prev.y, dy, f));
		}
		l = sub(l, seg);
		prev = cur;
	}
	return prev;
}

void SimCore::skip_path(Creep *c, const Trail *t) {
	if (c->path_pos < t->turn) c->path_pos = closest_point_on_path(t, c->pos, 0.5, 1.0);
}

void SimCore::resume_path(Creep *c, const Trail *t) {
	if (c->resume_skip) {
		skip_path(c, t);
	} else {
		bool back = c->path_pos >= t->turn;
		c->path_pos = closest_point_on_path(t, c->pos, back ? 0.5 : 0.0, back ? 1.0 : 0.5);
	}
	c->wp = t->side.get_point(c->path_pos);
	c->has_wp = true;
}

// TrailSim._closest_len
double SimCore::closest_len(const Spline &s, V2 p, double lo, double hi, double fallback) {
	double best = FLT_MAX_D;
	int64_t at = -1;
	size_t n = s.n();
	for (size_t i = 0; i < n; i++) {
		const double *e = &s.tab[i * 4];
		if (e[1] < lo || e[1] > hi) continue;
		double dx = sub(e[2], p.x);
		double dy = sub(e[3], p.y);
		double d = sqrt32(mla(mul(dx, dx), dy, dy));
		if (best > d) {
			best = d;
			at = (int64_t)i;
		}
	}
	return at >= 0 ? s.len(at) : fallback;
}

// TrailSim.closest_point_on_path
double SimCore::closest_point_on_path(const Trail *t, V2 pos, double a, double b) {
	const Spline &side = t->side;
	double tot = side.total();
	double cap = side.n() ? sub(tot, 16.0) : -16.0;
	double d0 = t->turn;
	double lo, hi;
	if (a < 0.5) {
		lo = mul(add(d0, d0), a);
	} else {
		double aa = add(a, -0.5);
		lo = mla(d0, add(aa, aa), sub(tot, d0));
	}
	if (b < 0.5) {
		hi = mul(add(d0, d0), b);
	} else {
		double bb = add(b, -0.5);
		hi = mla(d0, add(bb, bb), sub(tot, d0));
	}
	double l = closest_len(side, pos, lo, hi, 0.0);
	return cap > l ? l : cap;
}

int SimCore::wobbly_director(Creep *c, double dt) {
	if (move_inside_world(c, dt) != 0 || move_away_from_obstacle(c, dt) != 0) return 0;
	c->movebeat = next_fp_range(0.699999988079071, 1.2000000476837158);
	switch (next_int(0, 5)) {
		case 0: input(c, I_TURN_LEFT); break;
		case 1: input(c, I_TURN_RIGHT); break;
		default: input(c, I_MOVE_TARGET);
	}
	return 1;
}

int SimCore::fly_wobbly_director(Creep *c) {
	c->movebeat = next_fp_range(0.30000001192092896, 0.5);
	switch (next_int(0, 5)) {
		case 0: input(c, I_FLY_LEFT); break;
		case 1: input(c, I_FLY_RIGHT); break;
		default: input(c, I_FLY_TARGET);
	}
	return 1;
}

int SimCore::fly_turn(Creep *c, double dt, double sign) {
	double d = mul(dt, c->cd->turn_speed);
	c->angvel = sign > 0.0 ? add(c->angvel, d) : sub(c->angvel, d);
	update_flying_movement(c, dt);
	return 0;
}

void SimCore::update_flying_movement(Creep *c, double dt) {
	c->f20 = 15.0;
	if (move_inside_world(c, dt) != 0) return;
	double speed = move_speed(c);
	double k = sub(1.0, mul(dt, 0.4000000059604645));
	if (k < 0.0) k = 0.0;
	if (k > 1.0) k = 1.0;
	c->angvel = mul(k, c->angvel);
	double a = mla(c->rot, c->angvel, dt);
	double tx = mla(c->pos.x, cosf32(a), 1000.0);
	double ty = mla(c->pos.y, sinf32(a), 1000.0);
	update_position_and_rotation(c, dt, tx, ty, mul(speed, dt), 0.0);
}

int SimCore::fly_target(Creep *c, double dt) {
	Ent *t = ent(c->target);
	if (!t) {
		input(c, I_TARGET_LOST);
		update_flying_movement(c, dt);
		return 0;
	}
	V2 v = safe_normalized(sub(t->pos.x, c->pos.x), sub(t->pos.y, c->pos.y));
	if (v.x == 0.0 && v.y == 0.0) v = V2(1.0, 0.0);
	double delta = smallest_angle_delta(c->rot, get_angle(v.x, v.y));
	return fly_turn(c, dt, delta < 0.0 ? -1.0 : 1.0);
}

int SimCore::fly_attack(Creep *c, double dt) {
	V2 at(mla(c->pos.x, cosf32(c->rot), 60.0), mla(c->pos.y, sinf32(c->rot), 60.0));
	attack_target_bomb(c, at);
	input(c, I_ATTACK_DONE);
	return 1;
}

void SimCore::attack_target_bomb(Creep *c, V2 at) {
	const CreepDef *d = c->cd;
	if (d->ammo_max <= c->ammo) {
		bool any = false;
		for (Ent *o : cell_objects(at, d->splash, d->target_mask))
			if (o->alive && (o->ek != E_CREEP || (((Creep *)o)->cd->group & d->target_mask) != 0)) any = true;
		if (!any) return;
	}
	if (c->cool68 <= 0.0 && c->cool70 <= 0.0 && c->ammo > 0) {
		c->ammo -= 1;
		c->cool6c = 0.0;
		c->cool68 = d->attack_delay;
		if (c->ammo < 1) {
			c->ammo = d->ammo_max;
			c->cool70 = d->reload;
		}
		Profile pr;
		pr.def = d;
		pr.attacker = c->id;
		pr.target = 0;
		pr.aim = at;
		create_projectile(d->projectile, pr, d->attack_damage, d->splash, 1, d->damage_mask, false, c->pos, c->rot);
	}
}

int SimCore::random_territory_director(Creep *c, double dt) {
	if (move_inside_world(c, dt) != 0) return 0;
	if (!c->has_wp) {
		V2 p(0.0, 0.0);
		for (int i = 0; i < 20; i++) {
			double a = next_fp_scale(TWO_PI);
			double nx = cosf32(a);
			double ny = sinf32(a);
			double f = next_fp_scale(mul(c->cd->territory_r, 0.5));
			p = V2(mla(c->territory.x, f, nx), mla(c->territory.y, f, ny));
			if (!pf.is_overlapped(p.x, p.y)) break;
		}
		c->has_wp = true;
		c->wp = p;
		return 0;
	}
	double step = mul(move_speed(c), dt);
	if (update_position_and_rotation(c, dt, c->wp.x, c->wp.y, step, add(step, step)) == 0) return 0;
	c->has_wp = false;
	c->statebeat = next_fp_range(1.2000000476837158, 5.0);
	if (next_n(2) == 0) c->statebeat = 0.009999999776482582;
	input(c, I_AT_TARGET);
	return 1;
}

int SimCore::spawn_creeps(Creep *c, double dt) {
	double step = freeze_spawn ? 0.0 : dt;
	for (size_t ei = 0; ei < c->spawn_defs.size(); ei++) {
		SpawnEntry &e = c->spawn_defs[ei];
		e.time = add(step, e.time);
		e.timer = sub(e.timer, step);
		if (e.timer > 0.0) continue;
		if (e.d->start >= 0.0 && e.time < e.d->start) continue;
		if (e.d->end >= 0.0 && e.time > e.d->end) continue;
		e.timer = e.d->interval;
		std::vector<int64_t> alive;
		for (int64_t id : e.ids)
			if (get_creep(id)) alive.push_back(id);
		e.ids = alive;
		int64_t n = (int64_t)alive.size();
		int64_t k = next_int(e.d->min, e.d->max + 1);
		int64_t count = (n + k <= e.d->max_alive) ? k : e.d->max_alive - n;
		for (int64_t i = 0; i < count; i++) {
			Creep *nc = create_creep(e.d->type, c->pos, "");
			nc->score_mul = 0.0;
			c->spawn_defs[ei].ids.push_back(nc->id);
		}
	}
	return 0;
}

int SimCore::attacked_switch_to_creep(Creep *c) {
	if (c->statebeat > 0.0) {
		input(c, I_IN_COOLDOWN);
		return 1;
	}
	Creep *nc = create_creep(c->cd->switch_to, c->pos, "");
	nc->rot = c->rot;
	nc->statebeat = 3.0;
	nc->hp = c->hp;
	c->zombie = true;
	c->alive = false;
	return 0;
}

int SimCore::shield_attack(Creep *c) {
	if (c->cool68 > 0.0) return 0;
	Profile pr;
	pr.def = c->cd;
	pr.attacker = c->id;
	pr.target = 0;
	pr.aim = c->pos;
	damage_splash(pr, c->pos, c->cd->splash, c->cd->attack_damage, c->cd->damage_mask, 0, false);
	c->cool68 = c->cd->attack_delay;
	trigger_animation(c, anim_of(c->cd->attack_animation));
	return 0;
}

int SimCore::shield_done(Creep *c) {
	Creep *nc = create_creep(c->cd->switch_to, c->pos, "");
	nc->rot = c->rot;
	nc->hp = c->hp;
	nc->statebeat = c->cd->switch_cooldown;
	trigger_animation(nc, ANIM_IDLE);
	c->zombie = true;
	c->alive = false;
	return 0;
}

int SimCore::suicide(Creep *c) {
	kill_target(c, c);
	return 0;
}

int SimCore::face_target(Creep *c, double dt) {
	Ent *t = ent(c->target);
	if (!t) {
		input(c, I_TARGET_LOST);
		return 1;
	}
	c->heading = get_angle(sub(t->pos.x, c->pos.x), sub(t->pos.y, c->pos.y));
	if (update_target_rotation(c, dt) == 0) {
		input(c, I_FACING_TARGET);
		return 1;
	}
	return 0;
}

int SimCore::attack_simultaneous(Creep *c, double dt) {
	for (Ent *o : cell_objects(c->pos, c->cd->search_radius, c->cd->target_mask))
		if (o->ek == E_CREEP && o->alive) attack_target(c, o, dt);
	input(c, I_ATTACK_DONE);
	return 1;
}

int SimCore::straighten_director(Creep *c, double dt) {
	if (move_inside_world(c, dt) != 0) return 0;
	c->movebeat = next_fp_range(0.699999988079071, 1.2000000476837158);
	V2 d = pf.direction_internal(c->pos.x, c->pos.y, pf.lookup(c->pos.x, c->pos.y), 0);
	c->has_wp = true;
	c->wp = V2(mla(c->pos.x, d.x, 100.0), mla(c->pos.y, d.y, 100.0));
	input(c, I_MOVE_FORWARD_TARGET);
	return 1;
}

int SimCore::move_forward_target(Creep *c, double dt) {
	if (!c->has_wp) {
		update_position_and_rotation(c, dt, c->pos.x, c->pos.y, 0.0, 0.0);
		input(c, I_TARGET_LOST);
		return 0;
	}
	double vx = sub(c->wp.x, c->pos.x);
	double vy = sub(c->wp.y, c->pos.y);
	double dist = sqrt32(mla(mul(vx, vx), vy, vy));
	V2 n = safe_normalized(vx, vy);
	if (n.x == 0.0 && n.y == 0.0) n = V2(1.0, 0.0);
	double goal = get_angle(n.x, n.y);
	double k = dist < 130.0 ? mla(7.0, dist, -0.048076923936605453) : 0.75;
	double max_turn = mul(k, dt);
	double delta = smallest_angle_delta(c->rot, goal);
	double a = goal;
	if (!(max_turn > std::fabs(delta))) {
		double s = delta > 0.0 ? max_turn : (delta < 0.0 ? -max_turn : 0.0);
		a = add(s, c->rot);
	}
	double tx = mla(c->pos.x, cosf32(a), 1000.0);
	double ty = mla(c->pos.y, sinf32(a), 1000.0);
	update_position_and_rotation(c, dt, tx, ty, mul(move_speed(c), dt), 0.0);
	Ent *t = ent(c->target);
	if (!t) {
		input(c, I_TARGET_LOST);
		return 0;
	}
	if (object_within_range(c, t)) input(c, I_AT_TARGET);
	return 0;
}

int SimCore::update_bomber_movement(Creep *c, double dt, bool bombing) {
	if (!c->has_wp) return 1;
	double vx = sub(c->wp.x, c->pos.x);
	double vy = sub(c->wp.y, c->pos.y);
	double l = sqrt32(mla(mul(vx, vx), vy, vy));
	double f20 = c->f20;
	double sp;
	if (bombing) {
		double acc = mul(dt, 40.0);
		sp = add(acc, c->fly_speed);
		f20 = add(f20, acc);
	} else {
		double dec = mul(dt, -40.0);
		if (l < 150.0) f20 = add(f20, dec);
		sp = add(dec, c->fly_speed);
	}
	if (f20 < 1.0) f20 = 1.0;
	if (f20 > 13.0) f20 = 13.0;
	c->f20 = f20;
	double ms = move_speed(c);
	double v = ms;
	if (v < sp) v = sp;
	double cap = mul(ms, 1.25);
	if (v > cap) v = cap;
	c->fly_speed = v;
	if (!(l > 16.0)) return 1;
	double delta = smallest_angle_delta(c->rot, get_angle(vx, vy));
	double ang;
	if (l < 100.0) {
		double lim = mla(1.0, l, -0.008999999612569809);
		double t = mul(mul(dt, 20.0), delta);
		t = maxf(t, -lim);
		if (t <= lim) lim = t;
		ang = add(lim, c->rot);
	} else {
		double tn = mla(c->fly_turn, mul(dt, 20.0), delta);
		double keep = mls(1.0, dt, 3.0);
		if (keep < 0.0) keep = 0.0;
		tn = mul(tn, minf(keep, 1.0));
		c->fly_turn = tn;
		ang = mla(c->rot, tn, dt);
	}
	double dx = cosf32(ang);
	double dy = sinf32(ang);
	update_position_and_rotation(c, dt, mla(c->pos.x, dx, 1000.0), mla(c->pos.y, dy, 1000.0), mul(v, dt), 0.0);
	return 0;
}

int SimCore::fly_bomb(Creep *c, double dt) {
	int64_t n = carpet ? 3 : 1;
	bool done = false;
	if (c->bombs < n) {
		double dist = 0.0;
		if (c->has_wp)
			dist = sqrt32(mla(mul(sub(c->wp.x, c->pos.x), sub(c->wp.x, c->pos.x)), sub(c->wp.y, c->pos.y), sub(c->wp.y, c->pos.y)));
		if (dist < mla(50.0, (double)(n - 1 - c->bombs), 25.0)) {
			bool last = c->bombs == n - 1;
			V2 aim(mla(c->pos.x, cosf32(c->rot), 50.0), mla(c->pos.y, sinf32(c->rot), 50.0));
			double dmg = c->cd->attack_damage;
			double spl = c->cd->splash;
			if (!last) {
				dmg = mul(dmg, 0.6499999761581421);
				spl = mul(spl, 0.800000011920929);
			}
			Profile pr;
			pr.def = c->cd;
			pr.attacker = c->id;
			pr.target = 0;
			pr.aim = aim;
			create_projectile(last ? "bomber_bomb" : "bomber_bomb_small", pr, dmg, spl, 1, c->cd->damage_mask, last, c->pos, c->rot);
			c->bombs += 1;
			done = c->bombs >= n;
		}
	}
	if (!done) {
		if (update_bomber_movement(c, dt, true) == 0) return 0;
	}
	c->statebeat = 0.5;
	c->has_wp = true;
	c->wp = V2(mla(c->pos.x, cosf32(c->rot), 500.0), mla(c->pos.y, sinf32(c->rot), 500.0));
	for (Effect *e : effects) {
		if (e->id == c->cursor && e->alive) {
			c->cursor = 0;
			e->alive = false;
		}
	}
	input(c, I_DONE_BOMBING);
	return 1;
}

int SimCore::fly_home(Creep *c, double dt) {
	if (c->statebeat <= 0.0) {
		Ent *h = c->has_home ? ent(c->home) : nullptr;
		c->has_wp = true;
		c->wp = h ? h->pos : c->pos;
	}
	if (update_bomber_movement(c, dt, false) != 0) return_ant(c);
	return 0;
}

bool SimCore::object_within_range(Creep *c, Ent *t) {
	double dx = sub(t->pos.x, c->pos.x);
	double dy = sub(t->pos.y, c->pos.y);
	double dist = sqrt32(mla(mul(dx, dx), dy, dy));
	return add(t->radius, c->cd->attack_radius) >= dist;
}

int SimCore::hold_territory(Creep *c, double dt) {
	update_position_and_rotation(c, dt, c->pos.x, c->pos.y, 0.0, 0.0);
	return 0;
}

int SimCore::idle(Creep *c) {
	trigger_animation(c, ANIM_IDLE);
	return 0;
}

int SimCore::random_director(Creep *c) {
	double dt = current_dt;
	if (move_inside_world(c, dt) != 0 || move_away_from_obstacle(c, dt) != 0) return 0;
	c->movebeat = next_fp_range(0.699999988079071, 1.2000000476837158);
	if (next_int(0, 2) == 0) input(c, I_TURN_LEFT);
	else input(c, I_TURN_RIGHT);
	return 1;
}

int SimCore::turn(Creep *c, double dt, double sign) {
	double d = r32(dt * c->cd->turn_speed);
	double rot = c->rot;
	double a = sign > 0.0 ? r32(rot + d) : r32(rot - d);
	V2 cp = c->pos;
	double tx = r32(cp.x + r32(r32(gd_cos(a)) * FAR));
	double ty = r32(cp.y + r32(r32(gd_sin(a)) * FAR));
	update_position_and_rotation(c, dt, tx, ty, r32(move_speed(c) * dt), 0.0);
	return 0;
}

int SimCore::move_target(Creep *c, double dt) {
	Ent *t = ent(c->target);
	if (!t) {
		input(c, I_TARGET_LOST);
		return 1;
	}
	double goal;
	if (t->ek == E_HIVE) {
		V2 d = pf.direction_internal(c->pos.x, c->pos.y, pf.lookup(c->pos.x, c->pos.y), 0);
		goal = get_angle(d.x, d.y);
	} else {
		double nx = 1.0, ny = 0.0;
		V2 v = safe_normalized(sub(t->pos.x, c->pos.x), sub(t->pos.y, c->pos.y));
		if (v.x != 0.0 || v.y != 0.0) {
			nx = v.x;
			ny = v.y;
		}
		goal = get_angle(nx, ny);
	}
	double max_turn = mul(c->cd->rot_speed, dt);
	double delta = smallest_angle_delta(c->rot, goal);
	double a = goal;
	if (!(max_turn > std::fabs(delta))) {
		double s = delta > 0.0 ? max_turn : (delta < 0.0 ? -max_turn : 0.0);
		a = r32(s + c->rot);
	}
	double dx = r32(gd_cos(a));
	double dy = r32(gd_sin(a));
	if (can_attack_object(c, t)) {
		input(c, I_AT_TARGET);
		return 0;
	}
	if (move_away_from_obstacle(c, dt) != 0 || move_inside_world(c, dt) != 0) return 0;
	V2 cp = c->pos;
	double tx = r32(cp.x + r32(dx * FAR));
	double ty = r32(cp.y + r32(dy * FAR));
	update_position_and_rotation(c, dt, tx, ty, r32(move_speed(c) * dt), 0.0);
	return 0;
}

int SimCore::move_inside_world(Creep *c, double dt) {
	if (c->inside) return 0;
	double x0 = wx, y0 = wy;
	double x = c->pos.x, y = c->pos.y;
	if (x >= x0 && x < add(ww, x0) && y >= y0 && y < add(wh, y0)) {
		if (!pf.is_overlapped(x, y)) {
			c->inside = true;
			return 0;
		}
	}
	double tx, ty;
	Hive *h = hive_for();
	if (h) {
		tx = h->pos.x;
		ty = h->pos.y;
	} else {
		tx = mla(x0, ww, 0.5);
		ty = mla(y0, wh, 0.5);
	}
	V2 n = safe_normalized(sub(tx, x), sub(ty, y));
	update_position_and_rotation(c, dt, mla(x, n.x, FAR), mla(y, n.y, FAR), mul(move_speed(c), dt), 0.0);
	return c->inside ? 0 : 1;
}

int SimCore::move_away_from_obstacle(Creep *c, double dt) {
	const PfNode *n = pf.lookup(c->pos.x, c->pos.y);
	if (!n->blocked) return 0;
	V2 v = pf.direction_internal(c->pos.x, c->pos.y, n, 0);
	update_position_and_rotation(c, dt, mla(c->pos.x, v.x, FAR), mla(c->pos.y, v.y, FAR), mul(move_speed(c), dt), 0.0);
	return 1;
}

int SimCore::attack(Creep *c, double dt) {
	Ent *t = ent(c->target);
	c->on_path = false;
	double step = mul(move_speed(c), dt);
	if (!t) {
		input(c, I_TARGET_LOST);
		return 0;
	}
	if (t->ek == E_CREEP && ((Creep *)t)->cd->group == 0x80) {
		Creep *tc = (Creep *)t;
		double dx = sub(t->pos.x, c->pos.x);
		double dy = sub(t->pos.y, c->pos.y);
		double dist = sqrt32(mla(mul(dx, dx), dy, dy));
		if (tc->bunker_of == 0) {
			c->bunker = t->id;
			tc->bunker_of = c->id;
		} else if (c->bunker == t->id) {
			if (step >= dist) {
				Creep *nc = create_creep(c->cd->bunker_type, t->pos, "");
				nc->rot = c->rot;
				nc->bunker = t->id;
				tc->bunker_of = nc->id;
				c->bunker = 0;
				c->zombie = true;
				c->alive = false;
			}
		} else {
			input(c, I_TARGET_LOST);
			return 0;
		}
	} else if (attack_target(c, t, dt)) {
		return 0;
	} else if (c->cd->def_f32_64 <= 0.0 && c->cd->hold_in_range) {
		if (!object_within_range(c, t)) {
			input(c, I_TARGET_LOST);
			return 0;
		}
		step = 0.0;
	}
	update_position_and_rotation(c, dt, t->pos.x, t->pos.y, step, 0.0);
	return 0;
}

bool SimCore::attack_target(Creep *c, Ent *t, double dt) {
	if (!can_attack_object(c, t)) return false;
	const CreepDef *d = c->cd;
	c->has_wp = false;
	if (c->cool68 > 0.0 || c->cool70 > 0.0 || (d->ammo_max != 0 && c->ammo < 1)) return true;
	if (c->cool6c < d->warmup) {
		trigger_animation(c, anim_of(d->attack_animation));
		c->cool6c = add(c->cool6c, dt);
		return true;
	}
	trigger_animation(c, anim_of(d->attack_animation));
	c->cool6c = 0.0;
	c->cool68 = d->attack_delay;
	if (d->ammo_max != 0) {
		c->ammo -= 1;
		if (c->ammo < 1) {
			c->ammo = d->ammo_max;
			c->cool70 = d->reload;
		}
	}
	double dmg = t->ek == E_RES ? d->resource_damage : d->attack_damage;
	// Simulator::Aim draws from a copy of the randomizer
	double half = mul(d->inaccuracy, -0.5);
	Rng aim;
	aim.z = rng.z;
	aim.w = rng.w;
	double ax = add(add(half, t->pos.x), mul(aim.fp_of(aim.get_uint()), d->inaccuracy));
	double ay = add(add(half, t->pos.y), mul(aim.fp_of(aim.get_uint()), d->inaccuracy));
	if (d->attack_kind == 2) {
		double ang = c->rot;
		if (d->indirect) ang = get_angle(sub(ax, c->pos.x), sub(ay, c->pos.y));
		Profile pr;
		pr.def = d;
		pr.attacker = c->id;
		pr.target = t->id;
		pr.aim = V2(ax, ay);
		create_projectile(d->projectile, pr, d->attack_damage, d->splash, 1, d->damage_mask, false, c->pos, ang);
	} else {
		hit_target(c, t, dmg);
	}
	return true;
}

// --- shared movement --------------------------------------------------------------------------------------------

double SimCore::move_speed(Creep *c) {
	double k = 1.0;
	if (c->carrying != 0) {
		Ent *r = ent(c->carrying);
		if (r && r->ek == E_RES) k = ((Res *)r)->rd->carry_mul;
	}
	double s = r32(c->speedmul * c->cd->move_speed);
	return r32(s * k);
}

V2 SimCore::safe_normalized(double x, double y) {
	double xx = r32(x * x);
	double l = r32(std::sqrt(r32(xx + r32(y * y))));
	if (l > 0.0) return V2(r32(x / l), r32(y / l));
	return V2(0.0, 0.0);
}

void SimCore::set_position(Ent *e, V2 p) {
	e->pos = p;
}

int SimCore::update_position_and_rotation(Creep *c, double dt, double tx, double ty, double step, double stop_dist) {
	double step_in = step;
	double x = c->pos.x, y = c->pos.y;
	double vx = r32(tx - x);
	double vy = r32(ty - y);
	double vxx = r32(vx * vx);
	double l = r32(std::sqrt(r32(vxx + r32(vy * vy))));
	double dx = 0.0, dy = 0.0;
	if (l > 0.0) {
		dx = r32(vx / l);
		dy = r32(vy / l);
	}
	if (dx == 0.0 && dy == 0.0) {
		dx = r32(gd_cos(c->rot));
		dy = r32(gd_sin(c->rot));
	}
	bool has_subs = !c->attached_creeps.empty();
	if (has_subs) {
		double share = div((double)c->strength, (double)c->weight);
		if (share < 0.0) share = 0.0;
		step = mul(step, minf(share, 1.0));
	}
	int arrived = 0;
	if (l <= step) {
		set_position(c, V2(tx, ty));
		arrived = 1;
	} else if (l <= stop_dist) {
		arrived = 1;
	} else {
		double nx = r32(x + r32(step * dx));
		double ny = r32(y + r32(step * dy));
		set_position(c, V2(nx, ny));
		if (has_subs) {
			Ent *carried = ent(c->carrying);
			if (carried) carried->rot = c->rot;
			c->outline_rot = c->rot;
			for (size_t i = 0; i < c->attached_creeps.size(); i++) {
				Ent *se = ent(c->attached_creeps[i]);
				if (!se || se->ek != E_CREEP) continue;
				Creep *sc = (Creep *)se;
				set_position(sc, sub_creep_position(c, (int64_t)i));
				sc->heading = c->rot;
				sc->path_pos = c->path_pos;
			}
		}
	}
	Ent *t = ent(c->target);
	if (t && can_attack_object(c, t)) {
		V2 n = safe_normalized(sub(t->pos.x, x), sub(t->pos.y, y));
		c->heading = get_angle(n.x, n.y);
	} else {
		double a = r32(gd_atan2(dy, dx));
		if (a < 0.0) a = r32(a + TWO_PI);
		c->heading = a;
	}
	int turning = update_target_rotation(c, dt);
	for (int64_t a : c->attached_creeps) {
		Ent *se = ent(a);
		if (se && se->ek == E_CREEP) update_target_rotation((Creep *)se, dt);
	}
	double ms = c->cd->move_speed;
	int label = ANIM_IDLE;
	double aspeed = 1.0;
	if (!(ms <= 0.0 || step_in <= 0.0 || (turning == 0 && arrived != 0))) {
		label = ANIM_WALK;
		aspeed = div(step_in, mul(ms, dt));
	}
	if (c->anim != label) trigger_animation(c, label);
	c->anim_speed = aspeed;
	for (int64_t a : c->attached_creeps) {
		Ent *se = ent(a);
		if (se && se->ek == E_CREEP) {
			trigger_animation((Creep *)se, label);
			((Creep *)se)->anim_speed = aspeed;
		}
	}
	return arrived;
}

// CreepSim.trigger_animation: idle, walk and attack go to each other and to attack_once; attack_once back to idle on done
void SimCore::trigger_animation(Creep *c, int name) {
	int cur = c->anim;
	if (cur == name) return;
	bool ok = false;
	switch (cur) {
		case ANIM_IDLE: ok = name == ANIM_WALK || name == ANIM_ATTACK || name == ANIM_ATTACK_ONCE; break;
		case ANIM_WALK: ok = name == ANIM_IDLE || name == ANIM_ATTACK || name == ANIM_ATTACK_ONCE; break;
		case ANIM_ATTACK: ok = name == ANIM_IDLE || name == ANIM_WALK || name == ANIM_ATTACK_ONCE; break;
		case ANIM_ATTACK_ONCE: ok = name == ANIM_DONE; break;
	}
	if (ok) c->anim = name == ANIM_DONE ? ANIM_IDLE : name;
}

int SimCore::update_target_rotation(Creep *c, double dt) {
	double r = r32(std::fmod(c->rot, TWO_PI));
	if (r < 0.0) r = r32(r + TWO_PI);
	double heading = c->heading;
	double fa = r32(std::fmod(r, TWO_PI));
	if (fa < 0.0) fa = r32(fa + TWO_PI);
	double fb = r32(std::fmod(heading, TWO_PI));
	if (fb < 0.0) fb = r32(fb + TWO_PI);
	double dd = r32(fb - fa);
	double alt = dd > 0.0 ? r32(dd - TWO_PI) : r32(dd + TWO_PI);
	double delta = std::fabs(dd) > std::fabs(alt) ? alt : dd;
	double ad = std::fabs(delta);
	double tn = ad > 0.7853981852531433 ? r32(dt * c->cd->rot_speed_fast) : r32(dt * c->cd->rot_speed);
	if (r32(tn * 1.0099999904632568) >= ad) {
		c->rot = heading;
		return 0;
	}
	double s = delta > 0.0 ? tn : (delta < 0.0 ? -tn : 0.0);
	double nr = r32(std::fmod(r32(s + r), TWO_PI));
	if (nr < 0.0) nr = r32(nr + TWO_PI);
	c->rot = nr;
	return 1;
}

V2 SimCore::find_creep_pushing_creep(Creep *me) {
	const double K = 0.6499999761581421;
	double mx = me->pos.x, my = me->pos.y;
	double mr = mul(me->radius, K);
	double best_d = FLT_MAX_D, best_ratio = FLT_MAX_D;
	double sum_r = 0.0, px = 0.0, py = 0.0, pmass = 0.0;
	bool me_on_path = me->on_path;
	double lim = mr + pmax_rad + 1.0;
	double xlo = mx - lim, xhi = mx + lim, ylo = my - lim, yhi = my + lim;
	for (Creep *o : pushers) {
		double ox = o->pos.x, oy = o->pos.y;
		if (ox <= xlo || ox >= xhi || oy <= ylo || oy >= yhi) continue;
		if (o == me || o->in_group || (o->on_path && me_on_path) || o->zombie || !o->alive) continue;
		double orad = o->radius;
		double qx = r32(ox - mx);
		double qy = r32(oy - my);
		double reach = r32(mr + orad);
		double qxx = r32(qx * qx);
		double qyy = r32(qy * qy);
		double q2 = r32(qxx + qyy);
		if (!(q2 < r32(reach * reach))) continue;
		double orr = r32(orad * K);
		double d = r32(std::sqrt(r32(qxx + qyy)));
		double omass = o->cd->mass;
		double ratio = 0.0;
		if (omass > 0.0) ratio = r32(d / omass);
		if (ratio < best_ratio) {
			best_d = d;
			best_ratio = ratio;
			sum_r = r32(mr + orr);
			px = ox;
			py = oy;
			pmass = o->cd->mass;
		}
	}
	if (me->cd->pushed_by_hives && hive && hive->alive) {
		double hx = hive->pos.x, hy = hive->pos.y;
		double qx = r32(hx - mx);
		double qy = r32(hy - my);
		double qxx = r32(qx * qx);
		double d = r32(std::sqrt(r32(qxx + r32(qy * qy))));
		double ratio = r32(d / 7.0);
		if (ratio < best_ratio) {
			best_d = d;
			best_ratio = ratio;
			sum_r = r32(mr + 35.0);
			px = hx;
			py = hy;
			pmass = 7.0;
		}
	}
	double dx = r32(mx - px);
	double dy = r32(my - py);
	double dxx = r32(dx * dx);
	double l = r32(std::sqrt(r32(dxx + r32(dy * dy))));
	double nx = 0.0, ny = 0.0;
	if (l > 0.0) {
		ny = r32(dy / l);
		nx = r32(dx / l);
	}
	if (nx == 0.0 && ny == 0.0) nx = 1.0;
	double f = r32(best_d / sum_r);
	if (f < 0.0) f = 0.0;
	if (f > 1.0) f = 1.0;
	double m = me->cd->mass;
	double k = r32(r32(1.0 - r32(f * f)) * 40.0);
	double s1 = r32(r32(pmass + m) * m);
	double strength = r32(k * r32(pmass / s1));
	if (strength < 5.0) return V2(0.0, 0.0);
	return V2(r32(nx * strength), r32(ny * strength));
}

// CreepSim._entity: the living hive, a resource, a creep not made in this update and not dying
Ent *SimCore::ent(int64_t id) {
	if (id == 0) return nullptr;
	if (hive && hive->id == id && hive->alive) return hive.get();
	if (id < 0 || id >= (int64_t)by_id.size()) return nullptr;
	Ent *e = by_id[id];
	if (!e) return nullptr;
	if (e->ek == E_CREEP && (((Creep *)e)->fresh || e->zombie)) return nullptr;
	return e;
}

bool SimCore::can_attack_object(Creep *c, Ent *t) {
	if (!t->alive) return false;
	if (t->ek == E_CREEP && (((Creep *)t)->cd->group & c->cd->target_mask) == 0) return false;
	double dx = r32(t->pos.x - c->pos.x);
	double dy = r32(t->pos.y - c->pos.y);
	double dxx = r32(dx * dx);
	double dist = r32(std::sqrt(r32(dxx + r32(dy * dy))));
	if (r32(t->radius + c->cd->attack_radius) < dist) return false;
	if (c->cd->indirect) return true;
	double seg = r32(PI_F / c->cd->angle_segments);
	if (seg >= PI_F) return true;
	double ang = r32(gd_atan2(dy, dx));
	if (ang < 0.0) ang = r32(ang + TWO_PI);
	double fa = r32(std::fmod(c->rot, TWO_PI));
	if (fa < 0.0) fa = r32(fa + TWO_PI);
	double fb = r32(std::fmod(ang, TWO_PI));
	if (fb < 0.0) fb = r32(fb + TWO_PI);
	double dd = r32(fb - fa);
	double alt = dd > 0.0 ? r32(dd - TWO_PI) : r32(dd + TWO_PI);
	double delta = std::fabs(dd) > std::fabs(alt) ? alt : dd;
	return r32(seg + 9.999999747378752e-06) >= std::fabs(delta);
}
