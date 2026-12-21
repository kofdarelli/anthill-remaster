// SimCore: setup, definitions, the mirrors, the GDScript API, and the simulator-level parts of the update
// (game/sim/simulator.gd, the creep-trail part of trail_sim.gd). Each function names the GDScript it follows; the
// arithmetic is that GDScript's, step for step (sim_math.h).
#include "sim_core.h"
#include "sim_keys.h"
#include <algorithm>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

using namespace godot;
using namespace sim;

Keys *Keys::k = nullptr;

static const char *INPUT_NAMES[I_COUNT] = {"heartbeat", "statebeat", "movebeat", "foundHive", "notFoundHive",
	"foundResource", "notFoundResource", "foundEnemy", "notFoundEnemy", "doneFleeing", "foundAttacker", "notFoundAttacker",
	"foundNewEnemy", "notFoundNewEnemy", "doneGatherResource", "doneSubGatherResource", "subGatherResource", "turnLeft",
	"turnRight", "moveTarget", "flyLeft", "flyRight", "flyTarget", "targetLost", "attackDone", "atTarget", "inCooldown",
	"facingTarget", "moveForwardTarget", "doneBombing", "wasAttacked", "hasAttacker"};

// --- helpers ------------------------------------------------------------------------------------------------

// GameData.num: the key's value as a float32; the default (also float32) when missing or empty.
static double num(const Dictionary &d, const char *k, double dflt) {
	String key(k);
	if (!d.has(key)) return r32(dflt);
	Variant v = d[key];
	if (v.get_type() == Variant::STRING || v.get_type() == Variant::STRING_NAME) {
		String s = v;
		return s != "" ? r32(s.to_float()) : r32(dflt);
	}
	return r32((double)v);
}

static String sget(const Dictionary &d, const char *k, const char *dflt) {
	return String(d.get(String(k), String(dflt)));
}

static Variant vec(const V2 &p) { return Variant(Vector2((real_t)p.x, (real_t)p.y)); }
static V2 v2of(const Vector2 &p) { return V2(p.x, p.y); }

int64_t CreepDef::def_i32(int off) const {
	if (off + 4 > (int)raw.size()) return 0;
	uint32_t u = (uint32_t)raw[off] | ((uint32_t)raw[off + 1] << 8) | ((uint32_t)raw[off + 2] << 16) | ((uint32_t)raw[off + 3] << 24);
	return (int64_t)(int32_t)u;
}

double CreepDef::def_f32(int off, double fallback) const {
	if (off + 4 > (int)raw.size()) return fallback;
	uint32_t u = (uint32_t)raw[off] | ((uint32_t)raw[off + 1] << 8) | ((uint32_t)raw[off + 2] << 16) | ((uint32_t)raw[off + 3] << 24);
	float f;
	memcpy(&f, &u, 4);
	return (double)f;
}

// --- the spline and the path finder ---------------------------------------------------------------------------

// Spline2D._search
int Spline::search(double l) const {
	int nn = (int)n();
	int lo = 0, hi = nn;
	if (len(nn - 1) == 0.0) return 0;
	bool asc = len(0) <= len(nn - 1);
	while (hi - lo > 1) {
		int mid = (lo + hi) >> 1;
		bool ge = l >= len(mid);
		if (ge == asc) lo = mid;
		else hi = mid;
	}
	return lo;
}

// Spline2D.get_point
V2 Spline::get_point(double l) const {
	size_t nn = n();
	if (!(len(0) < l)) return V2(tab[2], tab[3]);
	if (l >= len(nn - 1)) return V2(tab[(nn - 1) * 4 + 2], tab[(nn - 1) * 4 + 3]);
	int lo = search(l);
	const double *a = &tab[lo * 4];
	const double *b = &tab[(lo + 1) * 4];
	double d = sub(b[1], a[1]);
	if (!(d > 0.0)) return first;
	double u = sub(l, a[1]);
	double v = sub(b[1], l);
	double x = div(mla(mul(v, a[2]), u, b[2]), d);
	double y = div(mla(mul(v, a[3]), u, b[3]), d);
	return V2(x, y);
}

// PathFinder.lookup
const PfNode *PathFinder::lookup(double x, double y) const {
	int i = 0;
	while (nodes[i].kids[0] >= 0) {
		const PfNode &n = nodes[i];
		if (x < n.cx) i = y < n.cy ? n.kids[0] : n.kids[2];
		else i = y < n.cy ? n.kids[1] : n.kids[3];
	}
	return &nodes[i];
}

// PathFinder.direction_internal
V2 PathFinder::direction_internal(double x, double y, const PfNode *node, int64_t goal) const {
	double dx = 0.0, dy = 0.0;
	bool have = false;
	for (auto &d : node->dirs) {
		if (d.first == goal) {
			dx = d.second.first;
			dy = d.second.second;
			have = dx != 0.0 || dy != 0.0;
			break;
		}
	}
	if (!have) {
		auto it = goals.find(goal);
		double gx = it != goals.end() ? it->second.first : x;
		double gy = it != goals.end() ? it->second.second : y;
		dx = r32(gx - x);
		dy = r32(gy - y);
	}
	double dxx = r32(dx * dx);
	double l = r32(std::sqrt(r32(dxx + r32(dy * dy))));
	if (l <= 0.0) return V2(1.0, 0.0);
	double nx = r32(dx / l);
	double ny = r32(dy / l);
	if (nx == 0.0 && ny == 0.0) return V2(1.0, 0.0);
	return V2(nx, ny);
}

// --- setup ----------------------------------------------------------------------------------------------------

SimCore::SimCore() {}

SimCore::~SimCore() {
	for (Creep *c : creeps) delete c;
	for (Res *r : resources) delete r;
	for (Effect *e : effects) delete e;
	for (Floater *f : floaters) delete f;
	for (Projectile *p : projectiles) delete p;
	for (Projectile *p : new_projectiles) delete p;
	for (Ent *e : graveyard) delete e;
	for (Projectile *p : dead_projectiles) delete p;
}

void SimCore::setup(Object *simulator, Object *level, Object *game, Object *p_rng, Dictionary refs, Callable p_signal) {
	Keys::init();
	sim_obj = simulator;
	rng_obj = p_rng;
	signal_cb = p_signal;
	a_creeps = refs["creeps"];
	a_resources = refs["resources"];
	a_effects = refs["effects"];
	a_floaters = refs["floaters"];
	a_projectiles = refs["projectiles"];
	a_new_projectiles = refs["new_projectiles"];
	a_events = refs["events"];
	a_hive_warnings = refs["hive_warnings"];
	a_projectile_cues = refs["projectile_cues"];
	a_score_parts = refs["score_parts"];
	d_creep_by_id = refs["creep_by_id"];
	d_res_by_id = refs["res_by_id"];
	d_owned = refs["owned"];
	d_out = refs["out"];
	d_missing = refs["missing_instructions"];
	load_defs(level, game);
}

static const char *INSTR_NAMES[] = {"FollowPath", "MoveTarget", "TurnLeft", "TurnRight", "Attack", "SubGatherResource",
	"WobblyDirector", "FlyHome", "FlyBomb", "GatherResource", "FindResource", "FindClosestHive", "FindClosestResource",
	"RandomDirector", "FindAttacker", "FindEnemyToFleeFrom", "Flee", "FindPreferredEnemy", "FindNewPreferredEnemy",
	"FindPreferredEnemyInTerritory", "RandomTerritoryDirector", "HoldTerritory", "Idle", "SpawnCreeps",
	"StraightenDirector", "MoveForwardTarget", "AttackedSwitchToCreep", "ShieldAttack", "ShieldDone", "Suicide",
	"FaceTarget", "AttackSimultaneous", "FlyWobblyDirector", "FlyLeft", "FlyRight", "FlyTarget", "FlyAttack", nullptr};

void SimCore::load_defs(Object *level, Object *game) {
	game_creeps = game->get("creeps");
	game_resources = game->get("resources");
	Dictionary creep_defs = game->get("creep_defs");
	Dictionary bodies = game->get("bodies");
	Dictionary pdefs_d = game->get("projectile_defs");
	Dictionary machines_d = game->get("machines");
	Array upgrades = game->get("upgrades");
	courage = upgrades.has(String("worker_upgrade2"));
	carpet = upgrades.has(String("bomber_upgrade1"));
	default_cd = Dictionary();
	default_cd["owner"] = 0;
	default_cd["group"] = 0;
	default_cd["target_mask"] = 0;
	default_cd["preferred"] = Array();
	default_cd["search_radius"] = 0.0;
	// the names the creep code sends or looks up
	for (int i = 0; i < I_COUNT; i++) inp_id[i] = names.id(std::string(INPUT_NAMES[i]));
	for (int i = 0; INSTR_NAMES[i]; i++) names.id(std::string(INSTR_NAMES[i]));
	instr_of.assign(names.strs.size(), -1);
	for (int i = 0; INSTR_NAMES[i]; i++) instr_of[names.find(INSTR_NAMES[i])] = i;
	// behaviour machines (already in the original's hash order: GameData.load_all)
	Array mk = machines_d.keys();
	for (int i = 0; i < mk.size(); i++) {
		String mn = mk[i];
		Dictionary m = machines_d[mn];
		MachineDef md;
		md.start = names.id(String(m["start"]));
		Dictionary states = m["states"];
		Array sk = states.keys();
		for (int j = 0; j < sk.size(); j++) {
			String sn = sk[j];
			Dictionary sd = states[sn];
			StateDef st;
			st.machine = String(sd.get("kind", "")) == "machine";
			Array order = sd.get("order", Array());
			for (int k = 0; k < order.size(); k++) {
				Array w = order[k];
				st.order.push_back({names.id(String(w[0])), names.id(String(w[1]))});
			}
			md.states[names.id(sn)] = st;
		}
		machines[names.id(mn)] = std::move(md);
	}
	// outlines (data/bodies.json "_outlines")
	Dictionary ols = bodies.get("_outlines", Dictionary());
	Array ok = ols.keys();
	for (int i = 0; i < ok.size(); i++) {
		String kind = ok[i];
		Variant ov = ols[kind];
		if (ov.get_type() != Variant::DICTIONARY) continue;
		Dictionary od = ov;
		auto o = std::make_unique<Outline>();
		Array pts = od.get("points", Array());
		for (int k = 0; k < pts.size(); k++) {
			Array p = pts[k];
			o->raw.push_back({(double)p[0], (double)p[1]});
		}
		o->length = (double)od.get("length", 0.0);
		o->dict = ov;
		outlines[key(kind)] = std::move(o);
	}
	// creeps
	Array ck = game_creeps.keys();
	for (int i = 0; i < ck.size(); i++) {
		String type = ck[i];
		Dictionary d = game_creeps[type];
		auto cd = std::make_unique<CreepDef>();
		CreepDef &D = *cd;
		D.type = type;
		D.def = d;
		Variant cdv = creep_defs.get(type, Variant());
		D.cd = cdv.get_type() == Variant::DICTIONARY ? (Dictionary)cdv : default_cd;
		D.owner = (int64_t)D.cd.get("owner", 0);
		D.group = (int64_t)D.cd.get("group", 0);
		D.target_mask = (int64_t)D.cd.get("target_mask", 0);
		D.search_radius = (double)D.cd.get("search_radius", 0.0);
		Array pref = D.cd.get("preferred", Array());
		for (int k = 0; k < pref.size(); k++) D.preferred.push_back(String(pref[k]));
		Array raw = D.cd.get("raw", Array());
		for (int k = 0; k < raw.size(); k++) D.raw.push_back((uint8_t)(int64_t)raw[k]);
		auto u8 = [&](int off) { return off < (int)D.raw.size() ? D.raw[off] : 0; };
		String owner_s = sget(d, "Owner", "");
		D.owner_ants = owner_s == "ants";
		D.is_group = d.has("IsGroup");
		D.is_ant = D.owner_ants && !D.is_group;
		Variant sp = d.get("Sprites", Variant());
		D.sprites = (sp.get_type() == Variant::ARRAY && ((Array)sp).size() > 0) ? ((Array)sp).size() : 1;
		D.health = num(d, "Health", 1.0);
		D.radius = num(d, "BaseRadius", 0.0);
		D.warmup = num(d, "AttackWarmupTime", 0.0);
		D.move_speed = num(d, "MoveSpeed", 0.0);
		D.turn_speed = num(d, "MoveRotationSpeed", 0.4);
		D.rot_speed = num(d, "RotationSpeed", 3.0);
		D.rot_speed_fast = num(d, "RotationSpeedFast", mul(num(d, "RotationSpeed", 3.0), 2.200000047683716));
		D.attack_radius = num(d, "AttackRadius", 0.0);
		D.attack_damage = num(d, "AttackDamage", 0.0);
		D.attack_delay = num(d, "AttackDelayTime", 0.5);
		D.resource_damage = num(d, "ResourceDamage", 0.0);
		D.inaccuracy = num(d, "AttackInaccuracy", 0.0);
		D.mass = num(d, "Mass", 0.0);
		D.machine_name = sget(d, "AIMachine", "");
		D.machine = names.id(D.machine_name);
		D.pushed_by_hives = sget(d, "AvoidHive", "true") != "false";
		D.no_damage = u8(0x5) != 0;
		D.ignore_attackers = u8(0xc) != 0;
		D.hold_in_range = u8(0xd) != 0;
		D.indirect = u8(0xe) != 0;
		D.no_aggro = u8(0xf) != 0;
		D.attack_kind = D.def_i32(0x14);
		D.damage_mask = D.def_i32(0x24);
		D.angle_segments = num(d, "AttackAngleSegments", D.def_f32(0xf0, 8.0));
		D.ammo_max = (int64_t)num(d, "Ammo", 0.0);
		D.reload = num(d, "ReloadTime", 0.0);
		D.splash = num(d, "DamageSplashRadius", 0.0);
		D.projectile = sget(d, "Projectile", "");
		D.slow_effect = num(d, "SlowEffect", 0.0);
		D.slow_min = D.def_f32(0x104, 0.2);
		D.hive_spawner = D.machine_name == "HiveSpawner";
		D.territorial = D.machine_name == "TerritorialCreep";
		if (D.hive_spawner) {
			Variant sdv = d.get("SpawnDefinitions", Array());
			if (sdv.get_type() == Variant::ARRAY) {
				Array sd = sdv;
				for (int k = 0; k < sd.size(); k++) {
					if (Variant(sd[k]).get_type() != Variant::DICTIONARY) continue;
					Dictionary so = sd[k];
					PackedStringArray cnt = String(so.get("Count", "1")).split("|");
					SpawnDefT t;
					t.type = String(so.get("Type", ""));
					t.min = cnt[0].to_int();
					t.max = cnt[cnt.size() - 1].to_int();
					t.max_alive = String(so.get("MaxCount", "1")).to_int();
					t.interval = r32(String(so.get("SpawnInterval", "0")).to_float());
					t.start = r32(String(so.get("StartTime", "-1")).to_float());
					t.end = r32(String(so.get("EndTime", "-1")).to_float());
					D.spawn_defs.push_back(t);
				}
			}
		}
		D.territory_r = num(d, "TerritoryRadius", 0.0);
		D.backup_radius = num(d, "BackupRadius", 0.0);
		D.evasion = num(d, "EvasionChance", 0.0);
		{
			String at = sget(d, "AttackType", "normal");
			D.attack_type = at == "acid" ? 1 : at == "bomb" ? 2 : at == "bite" ? 3 : 0;
			String dt = sget(d, "DefenseType", "normal");
			D.defense_type = dt == "armored" ? 1 : dt == "shell" ? 2 : dt == "base" ? 3 : 0;
		}
		D.score_on_kill = (int64_t)num(d, "ScoreOnKill", 0.0);
		D.death_x_damage = num(d, "DeathExplosionDamage", 0.0);
		Variant xm = d.get("DeathExplosionDamageGroup", Variant());
		D.death_x_mask = (xm.get_type() == Variant::INT || xm.get_type() == Variant::FLOAT) ? (int64_t)xm : D.def_i32(0xdc);
		D.death_x_type = sget(d, "DeathExplosionType", "");
		D.death_x_radius = num(d, "DeathExplosionRadius", 0.0);
		D.death_x_shake = num(d, "DeathExplosionShake", 0.0);
		D.death_resource = sget(d, "DeathResource", "");
		D.death_effect = sget(d, "DeathEffect", "");
		D.remains_effect = sget(d, "RemainsEffect", "");
		D.death_effect_scale = num(d, "DeathEffectScale", 1.0);
		D.attack_animation = sget(d, "AttackAnimation", "attack");
		D.switch_to = sget(d, "AttackedSwitchToCreep", "");
		D.switch_cooldown = num(d, "SwitchToCreepCoolDown", 0.0);
		D.bunker_type = sget(d, "BunkerType", "");
		D.scary = sget(d, "Scary", "false") == "true";
		D.def_f32_64 = D.def_f32(0x64, 0.0);
		D.min_spawn = num(d, "MinSpawnTime", 0.0);
		cdefs[key(type)] = std::move(cd);
	}
	// resources
	Array rk = game_resources.keys();
	for (int i = 0; i < rk.size(); i++) {
		String kind = rk[i];
		Dictionary d = game_resources[kind];
		auto rd = std::make_unique<ResDef>();
		ResDef &R = *rd;
		R.kind = kind;
		R.def = d;
		R.health = num(d, "Health", 0.0);
		R.radius = num(d, "BaseRadius", 0.0);
		R.pool = d.has("PoolAmount");
		R.score = num(d, "Score", 0.0);
		R.vps = num(d, "ValuePerSecond", 0.0);
		R.value = num(d, "Value", 0.0);
		R.weight = (int64_t)num(d, "Weight", 0.0);
		R.carry_mul = num(d, "CarrySpeedMultiplier", 1.0);
		R.gives_health = sget(d, "GivesHealth", "false") == "true";
		R.pool_type = sget(d, "PoolResourceType", "");
		if (bodies.has(kind)) {
			Dictionary b = bodies[kind];
			R.has_body = true;
			R.body_updates = (int64_t)b["updates"];
			Array parts = b["parts"];
			for (int k = 0; k < parts.size(); k++) {
				Array p = parts[k];
				R.parts.push_back({String(p[0]), (double)p[1], (double)p[2], (double)p[3]});
			}
		}
		auto ol = outlines.find(key(kind));
		R.outline = ol != outlines.end() ? ol->second.get() : nullptr;
		rdefs[key(kind)] = std::move(rd);
	}
	// projectiles
	Array pk = pdefs_d.keys();
	for (int i = 0; i < pk.size(); i++) {
		String name = pk[i];
		Dictionary pd = pdefs_d[name];
		auto p = std::make_unique<ProjDef>();
		p->pd = pd;
		p->kind = (int64_t)pd.get("kind", 0);
		p->speed = (double)pd.get("speed", 0.0);
		p->shake = (double)pd.get("shake", 0.0);
		p->effect_scale = (double)pd.get("effect_scale", 1.0);
		p->cue = String(pd.get("cue", ""));
		p->hit_effect = String(pd.get("hit_effect", ""));
		p->follow_up = String(pd.get("follow_up", ""));
		pdefs[key(name)] = std::move(p);
	}
	worker_strength = 1;
	if (game_creeps.has("worker")) worker_strength = (int64_t)num(game_creeps["worker"], "Strength", 1.0);
	// the level: the world area and the path finder's tree
	Dictionary areas = level->get("areas");
	if (areas.has("worldarea")) {
		Rect2 w = areas["worldarea"];
		wx = w.position.x;
		wy = w.position.y;
		ww = w.size.x;
		wh = w.size.y;
	}
	Dictionary geo = level->get("geo");
	Dictionary tree = geo.get("pathfinder_tree", Dictionary());
	Array nodes = tree.get("nodes", Array());
	pf.nodes.resize(nodes.size());
	for (int i = 0; i < nodes.size(); i++) {
		Dictionary n = nodes[i];
		PfNode &N = pf.nodes[i];
		Variant bl = n.get("blocked", 0);
		N.blocked = bl.get_type() == Variant::BOOL ? (bool)bl : ((double)bl != 0.0);
		if (n.has("kids")) {
			Array c = n["c"];
			N.cx = (double)c[0];
			N.cy = (double)c[1];
			Array kids = n["kids"];
			for (int k = 0; k < 4; k++) N.kids[k] = (int)(int64_t)kids[k];
		}
		if (n.has("dirs")) {
			Dictionary dirs = n["dirs"];
			Array dk = dirs.keys();
			for (int k = 0; k < dk.size(); k++) {
				Array v = dirs[dk[k]];
				int64_t g = dk[k].get_type() == Variant::STRING ? String(dk[k]).to_int() : (int64_t)dk[k];
				N.dirs.push_back({g, {(double)v[0], (double)v[1]}});
			}
		}
	}
	if (pf.nodes.empty()) pf.nodes.resize(1);
	Dictionary goals = tree.get("goals", Dictionary());
	Array gk = goals.keys();
	for (int i = 0; i < gk.size(); i++) {
		Array g = goals[gk[i]];
		int64_t gi = gk[i].get_type() == Variant::STRING ? String(gk[i]).to_int() : (int64_t)gk[i];
		pf.goals[gi] = {(double)g[0], (double)g[1]};
	}
	instr_of.resize(names.strs.size(), -1);
}

const CreepDef *SimCore::cdef(const String &type) {
	auto it = cdefs.find(key(type));
	if (it == cdefs.end()) {
		UtilityFunctions::push_error("SimCore: unknown creep type ", type);
		return nullptr;
	}
	return it->second.get();
}

const ResDef *SimCore::rdef(const String &kind) {
	auto it = rdefs.find(key(kind));
	if (it == rdefs.end()) {
		UtilityFunctions::push_error("SimCore: unknown resource type ", kind);
		return nullptr;
	}
	return it->second.get();
}

const ProjDef *SimCore::pdef(const String &name) {
	auto it = pdefs.find(key(name));
	return it == pdefs.end() ? nullptr : it->second.get();
}

// --- entry, the randomizer, the mirrors -------------------------------------------------------------------------

SimCore::Entry::Entry(SimCore *p) : s(p) {
	if (s->depth++ == 0) {
		s->rng_in();
		s->read_back();
	}
}

SimCore::Entry::~Entry() {
	if (--s->depth == 0) {
		s->sync_mirrors();
		s->rng_out();
		for (Ent *e : s->graveyard) delete e;
		s->graveyard.clear();
		for (Projectile *p : s->dead_projectiles) delete p;
		s->dead_projectiles.clear();
	}
}

void SimCore::rng_in() {
	rng.z = (int64_t)rng_obj->get(Keys::k->z);
	rng.w = (int64_t)rng_obj->get(Keys::k->w);
	rng.draws = (int64_t)rng_obj->get(Keys::k->draws);
	Variant tr = rng_obj->get(Keys::k->trace);
	rng.tracing = tr.get_type() == Variant::ARRAY;
	trace = rng.tracing ? (Array)tr : Array();
}

void SimCore::rng_out() {
	rng_obj->set(Keys::k->z, rng.z);
	rng_obj->set(Keys::k->w, rng.w);
	rng_obj->set(Keys::k->draws, rng.draws);
}

uint32_t SimCore::get_uint() {
	if (rng.tracing) {
		Array a;
		a.append(-1);
		a.append("rand");
		a.append("draw");
		trace.append(a);
	}
	return rng.get_uint();
}

// What GDScript writes into the mirrors between the calls: the hive's health (SetHiveHealth, the tests' immortal
// hive), an effect's end (the Visualizer: finished), a played attack_once ("done": CreepSim.trigger_animation).
void SimCore::read_back() {
	if (hive) {
		double hp = (double)hive->mirror[Keys::k->hp];
		if (hp != hive->sh_hp) {
			hive->hp = hp;
			hive->sh_hp = hp;
		}
	}
	for (Effect *e : effects)
		if (!e->finished && e->behavior == 0) e->finished = (bool)e->mirror[Keys::k->finished];
	for (Creep *c : creeps) {
		if (c->anim == ANIM_ATTACK_ONCE) {
			String a = c->mirror[Keys::k->anim];
			if (a == "idle") {
				c->anim = ANIM_IDLE;
				c->sh_anim = ANIM_IDLE;
			}
		}
	}
}

static const char *ANIM_STR[] = {"idle", "walk", "attack", "attack_once", "done", "?"};

void SimCore::sync_creep(Creep *c) {
	Dictionary &m = c->mirror;
	const Keys &k = *Keys::k;
	if (c->pos != c->sh_pos) { m[k.pos] = vec(c->pos); c->sh_pos = c->pos; }
	if (c->rot != c->sh_rot) { m[k.rot] = c->rot; c->sh_rot = c->rot; }
	if (c->hp != c->sh_hp) { m[k.hp] = c->hp; c->sh_hp = c->hp; }
	if (c->heading != c->sh_heading) { m[k.heading] = c->heading; c->sh_heading = c->heading; }
	if (c->target != c->sh_target) { m[k.target] = c->target; c->sh_target = c->target; }
	if (c->state != c->sh_state) { m[k.state] = c->state < 0 ? String() : names.strs[c->state]; c->sh_state = c->state; }
	if (c->anim != c->sh_anim) { m[k.anim] = Keys::k->anim_names[c->anim]; c->sh_anim = c->anim; }
	if (c->anim_speed != c->sh_anim_speed) { m[k.anim_speed] = c->anim_speed; c->sh_anim_speed = c->anim_speed; }
	if (c->speedmul != c->sh_speedmul) { m[k.speedmul] = c->speedmul; c->sh_speedmul = c->speedmul; }
	if (c->f20 != c->sh_f20) { m[k.f20] = c->f20; c->sh_f20 = c->f20; }
	if (c->cool68 != c->sh_cool68) { m[k.cool68] = c->cool68; c->sh_cool68 = c->cool68; }
	if (c->carrying != c->sh_carrying) { m[k.carrying] = c->carrying; c->sh_carrying = c->carrying; }
	if (c->trail != c->sh_trail) { m[k.trail] = c->trail; c->sh_trail = c->trail; }
	if (c->fresh != c->sh_fresh) { m[k.fresh] = c->fresh; c->sh_fresh = c->fresh; }
	if (c->zombie != c->sh_zombie) { m[k.zombie] = c->zombie; c->sh_zombie = c->zombie; }
	if (c->alive != c->sh_alive) { m[k.alive] = c->alive; c->sh_alive = c->alive; }
	if (c->killed != c->sh_killed) { m[k.killed] = c->killed; c->sh_killed = c->killed; }
}

void SimCore::sync_res(Res *r) {
	Dictionary &m = r->mirror;
	const Keys &k = *Keys::k;
	if (r->pos != r->sh_pos) { m[k.pos] = vec(r->pos); r->sh_pos = r->pos; }
	if (r->rot != r->sh_rot) { m[k.rot] = r->rot; r->sh_rot = r->rot; }
	if (r->hp != r->sh_hp) { m[k.hp] = r->hp; r->sh_hp = r->hp; }
	if (r->alive != r->sh_alive) { m[k.alive] = r->alive; r->sh_alive = r->alive; }
	if (r->zombie != r->sh_zombie) { m[k.zombie] = r->zombie; r->sh_zombie = r->zombie; }
	if (r->group != r->sh_group) { m[k.group] = r->group; r->sh_group = r->group; }
}

void SimCore::sync_hive() {
	if (!hive) return;
	if (hive->hp != hive->sh_hp) { hive->mirror[Keys::k->hp] = hive->hp; hive->sh_hp = hive->hp; }
	if (hive->alive != hive->sh_alive) { hive->mirror[Keys::k->alive] = hive->alive; hive->sh_alive = hive->alive; }
}

void SimCore::sync_effect(Effect *e) {
	if (e->left != e->sh_left) { e->mirror[Keys::k->left] = e->left; e->sh_left = e->left; }
	if (e->alive != e->sh_alive) { e->mirror[Keys::k->alive] = e->alive; e->sh_alive = e->alive; }
}

void SimCore::sync_floater(Floater *f) {
	f->mirror[Keys::k->pos] = vec(f->pos);
	f->mirror[Keys::k->left] = f->left;
}

void SimCore::sync_projectile(Projectile *p) {
	if (p->pos != p->sh_pos) { p->mirror[Keys::k->pos] = vec(p->pos); p->sh_pos = p->pos; }
	if (p->rot != p->sh_rot) { p->mirror[Keys::k->rot] = p->rot; p->sh_rot = p->rot; }
	if (p->zombie != p->sh_zombie) { p->mirror[Keys::k->zombie] = p->zombie; p->sh_zombie = p->zombie; }
}

void SimCore::sync_mirrors() {
	sync_hive();
	for (Creep *c : creeps) sync_creep(c);
	for (Res *r : resources) sync_res(r);
	for (Ent *e : graveyard) {
		if (e->ek == E_CREEP) sync_creep((Creep *)e);
		else if (e->ek == E_RES) sync_res((Res *)e);
	}
	for (Effect *e : effects) sync_effect(e);
	for (Effect *e : dead_effects) { sync_effect(e); delete e; }
	dead_effects.clear();
	for (Floater *f : floaters) sync_floater(f);
	for (Floater *f : dead_floaters) delete f;
	dead_floaters.clear();
	for (Projectile *p : projectiles) sync_projectile(p);
	for (Projectile *p : new_projectiles) sync_projectile(p);
	for (Projectile *p : dead_projectiles) sync_projectile(p);
}

// --- ids and lookups -----------------------------------------------------------------------------------------

int64_t SimCore::new_id() {
	next_id += 1;
	return next_id - 1;
}

void SimCore::register_id(Ent *e) {
	if ((int64_t)by_id.size() <= e->id) by_id.resize(e->id + 64, nullptr);
	by_id[e->id] = e;
}

// Simulator.entity: the hive (alive or not), a creep (any), a resource.
Ent *SimCore::entity(int64_t id) {
	if (id == 0) return nullptr;
	if (hive && hive->id == id) return hive.get();
	if (id < 0 || id >= (int64_t)by_id.size()) return nullptr;
	return by_id[id];
}

Creep *SimCore::creep_of(int64_t id) {
	Ent *e = (id > 0 && id < (int64_t)by_id.size()) ? by_id[id] : nullptr;
	return e && e->ek == E_CREEP ? (Creep *)e : nullptr;
}

Res *SimCore::res_of(int64_t id) {
	Ent *e = (id > 0 && id < (int64_t)by_id.size()) ? by_id[id] : nullptr;
	return e && e->ek == E_RES ? (Res *)e : nullptr;
}

// Simulator.get_creep
Creep *SimCore::get_creep(int64_t id, bool ex) {
	Creep *c = creep_of(id);
	if (!c || c->zombie || !c->alive || (c->fresh && !ex)) return nullptr;
	return c;
}

void SimCore::signal_tutorial(const String &s) {
	signal_cb.call(s);
}

// --- creation -------------------------------------------------------------------------------------------------

Dictionary SimCore::create_hive(Vector2 pos) {
	Entry en(this);
	hive = std::make_unique<Hive>();
	Hive &h = *hive;
	h.ek = E_HIVE;
	h.id = new_id();
	h.pos = v2of(pos);
	h.radius = 60.0;
	h.hp = 1500.0;
	h.maxhp = 1500.0;
	Dictionary m;
	m["id"] = h.id;
	m["pos"] = vec(h.pos);
	m["radius"] = 60.0;
	m["hp"] = 1500.0;
	m["maxhp"] = 1500.0;
	m["type"] = 1;
	m["goal"] = 0;
	m["alive"] = true;
	m["trails"] = Dictionary();
	m["timers"] = Dictionary();
	m["next"] = Dictionary();
	h.mirror = m;
	h.sh_hp = 1500.0;
	h.sh_alive = true;
	return m;
}

// Simulator.update_cell
void SimCore::update_cell(Ent *c) {
	int cx = (int)std::floor(c->pos.x / 256.0);
	int cy = (int)std::floor(c->pos.y / 256.0);
	cx = cx < 0 ? 0 : (cx > 4 ? 4 : cx);
	cy = cy < 0 ? 0 : (cy > 3 ? 3 : cy);
	if (c->cx != cx || c->cy != cy) {
		c->cx = cx;
		c->cy = cy;
		cell_counter += 1;
		c->cell_seq = cell_counter;
	}
}

// Simulator.create_creep + CreepSim.on_creep_created
Creep *SimCore::create_creep(const String &type, V2 pos, const String &name) {
	const CreepDef *d = cdef(type);
	if (!d) return nullptr;
	Creep *c = new Creep();
	c->ek = E_CREEP;
	c->cd = d;
	c->id = new_id();
	c->name = name;
	c->pos = pos;
	c->rot = 0.0;
	c->hp = d->health;
	c->maxhp = d->health;
	c->radius = d->radius;
	if (d->is_ant) {
		c->has_home = true;
		c->home = hive ? hive->id : 0;
		d_out[type] = (int64_t)d_out.get(type, 0) + 1;
	}
	creeps.push_back(c);
	register_id(c);
	update_cell(c);
	on_creep_created(c);
	c->sprite = next_n(d->sprites);
	// the mirror
	const Keys &k = *Keys::k;
	Dictionary m;
	m[k.id] = c->id;
	m[k.type] = type;
	m[k.def] = d->def;
	m[k.name] = name;
	m[k.pos] = vec(c->pos);
	m[k.rot] = c->rot;
	m[k.hp] = c->hp;
	m[k.maxhp] = c->maxhp;
	m[k.radius] = c->radius;
	if (c->has_home) m[k.home] = c->home;
	m[k.heading] = c->heading;
	m[k.target] = c->target;
	m[k.cool68] = c->cool68;
	m[k.speedmul] = c->speedmul;
	m[k.machine] = d->machine_name;
	m[k.state] = String();
	m[k.anim] = k.anim_names[ANIM_IDLE];
	m[k.anim_speed] = 1.0;
	m[k.fresh] = true;
	m[k.trail] = 0;
	m[k.carrying] = 0;
	m[k.f20] = 0.0;
	m[k.cd] = d->cd;
	m[k.sprite] = c->sprite;
	c->mirror = m;
	c->sh_pos = c->pos;
	c->sh_rot = c->rot;
	c->sh_hp = c->hp;
	c->sh_heading = c->heading;
	c->sh_target = c->target;
	c->sh_state = -1;
	c->sh_anim = ANIM_IDLE;
	c->sh_anim_speed = 1.0;
	c->sh_speedmul = 1.0;
	c->sh_f20 = 0.0;
	c->sh_cool68 = 0.0;
	c->sh_carrying = 0;
	c->sh_trail = 0;
	c->sh_fresh = true;
	a_creeps.append(m);
	d_creep_by_id[c->id] = m;
	return c;
}

// Simulator.create_resource
Res *SimCore::create_resource(const String &type, V2 pos, double rot, const String &rname) {
	const ResDef *rd = rdef(type);
	if (!rd) return nullptr;
	Res *r = new Res();
	r->ek = E_RES;
	r->rd = rd;
	r->id = new_id();
	r->name = rname;
	r->pos = pos;
	r->rot = rot;
	r->radius = rd->radius;
	r->cat = 0;
	if (!rd->pool) r->cat = (rd->score < 1.0 && rd->vps <= 0.0) ? 1 : 2;
	r->hp = rd->health;
	r->maxhp = rd->health;
	if (rd->has_body) {
		r->has_body_age = true;
		r->body_age = (resources_done && current_dt > 0.0) ? 1 : 0;
	}
	resources.push_back(r);
	register_id(r);
	update_cell(r);
	const Keys &k = *Keys::k;
	Dictionary m;
	m[k.id] = r->id;
	m[k.kind] = type;
	m[k.name] = rname;
	m[k.pos] = vec(r->pos);
	m[k.rot] = r->rot;
	m[k.radius] = r->radius;
	m[k.type] = 2;
	m[k.cat] = r->cat;
	m[k.hp] = r->hp;
	m[k.maxhp] = r->maxhp;
	m[k.attached] = 0;
	m[k.alive] = true;
	r->mirror = m;
	r->sh_pos = r->pos;
	r->sh_rot = r->rot;
	r->sh_hp = r->hp;
	r->sh_alive = true;
	a_resources.append(m);
	d_res_by_id[r->id] = m;
	return r;
}

// Simulator.create_effect
Effect *SimCore::create_effect(const String &name, V2 pos, double rot, int64_t group, int64_t behavior, double time, double scale) {
	Effect *e = new Effect();
	e->id = new_id();
	e->name = name;
	e->pos = pos;
	e->rot = rot;
	e->group = group;
	e->behavior = behavior;
	e->left = time;
	e->time = time;
	e->scale = scale;
	const Keys &k = *Keys::k;
	Dictionary m;
	m[k.id] = e->id;
	m[k.name] = name;
	m[k.pos] = vec(pos);
	m[k.rot] = rot;
	m[k.group] = group;
	m[k.behavior] = behavior;
	m[k.left] = time;
	m[k.time] = time;
	m[k.scale] = scale;
	m[k.finished] = false;
	m[k.alive] = true;
	e->mirror = m;
	e->sh_left = time;
	effects.push_back(e);
	a_effects.append(m);
	return e;
}

// Simulator.create_floater
void SimCore::create_floater(const String &text, V2 pos, double scale) {
	Floater *f = new Floater();
	f->id = new_id();
	f->pos = pos;
	f->left = 1.5;
	const Keys &k = *Keys::k;
	Dictionary m;
	m[k.id] = f->id;
	m[k.text] = text;
	m[k.pos] = vec(pos);
	m[k.scale] = scale;
	m[k.left] = 1.5;
	m[k.time] = 1.5;
	f->mirror = m;
	floaters.push_back(f);
	a_floaters.append(m);
}

// Simulator.create_projectile
Projectile *SimCore::create_projectile(const String &pname, const Profile &profile, double damage, double splash, int64_t falloff,
		int64_t mask, bool direct, V2 pos, double angle) {
	const ProjDef *pd = pdef(pname);
	if (!pd) {
		UtilityFunctions::push_warning(String("unknown projectile ") + pname);
		return nullptr;
	}
	Projectile *p = new Projectile();
	p->id = new_id();
	p->pd = pd;
	p->pos = pos;
	p->rot = angle;
	p->profile = profile;
	p->target = profile.target;
	p->aim = profile.aim;
	p->damage = damage;
	p->splash = splash;
	p->falloff = falloff;
	p->mask = mask;
	p->direct = direct;
	const Keys &k = *Keys::k;
	Dictionary m;
	m[k.id] = p->id;
	m[k.pd] = pd->pd;
	m[k.pos] = vec(pos);
	m[k.rot] = angle;
	m[k.target] = p->target;
	m[k.aim] = vec(p->aim);
	m[k.zombie] = false;
	p->mirror = m;
	p->sh_pos = pos;
	p->sh_rot = angle;
	new_projectiles.push_back(p);
	a_new_projectiles.append(m);
	return p;
}

// --- the GDScript API --------------------------------------------------------------------------------------------

Dictionary SimCore::create_creep_gd(String type, Vector2 pos, String name) {
	Entry en(this);
	Creep *c = create_creep(type, v2of(pos), name);
	return c ? c->mirror : Dictionary();
}

Dictionary SimCore::create_resource_gd(String type, Vector2 pos, double rot, String name) {
	Entry en(this);
	Res *r = create_resource(type, v2of(pos), rot, name);
	return r ? r->mirror : Dictionary();
}

// Simulator._update_spawn_system, one due entry: a resource with a whole-radian angle, or a creep (a bunker creep
// gets its bunker under it)
void SimCore::spawn_entry(bool res, String type, double x, double y, String name) {
	Entry en(this);
	if (res) {
		double rot = (double)next_int(0, 6);
		create_resource(type, V2(x, y), rot, name);
	} else {
		Creep *c = create_creep(type, V2(x, y), name);
		if (c && c->cd->owner == 3) {
			Creep *b = create_creep("bunker", V2(x, y), "");
			if (b) {
				c->bunker = b->id;
				b->bunker_of = c->id;
				b->has_bunker_of = true;
			}
		}
	}
}

Dictionary SimCore::create_effect_gd(String name, Vector2 pos, double rot, int64_t group, int64_t behavior, double time, double scale) {
	Entry en(this);
	return create_effect(name, v2of(pos), rot, group, behavior, time, scale)->mirror;
}

void SimCore::create_floater_gd(String text, Vector2 pos, double scale) {
	Entry en(this);
	create_floater(text, v2of(pos), scale);
}

void SimCore::try_order_airstrike_gd(Vector2 target) {
	Entry en(this);
	try_order_airstrike(v2of(target));
}

void SimCore::destroy_zombies_gd() {
	Entry en(this);
	destroy_zombies();
}

// TrailSim.construct_trail hands the CreepTrail over: what the ants read of it.
void SimCore::add_trail(Dictionary t) {
	auto tr = std::make_unique<Trail>();
	tr->id = (int64_t)t["id"];
	tr->kind = String(t["kind"]);
	tr->hive = (int64_t)t["hive"];
	tr->turn = (double)t["turn"];
	tr->heading = (double)t["heading"];
	tr->dict = t;
	Object *main = t["main"];
	tr->main_total = (double)main->call("total_length");
	Object *side = t["side"];
	Array tab = side->get("table");
	for (int i = 0; i < tab.size(); i++) {
		Array e = tab[i];
		for (int k = 0; k < 4; k++) tr->side.tab.push_back((double)e[k]);
	}
	Array pts = side->get("points");
	if (pts.size() > 0) tr->side.first = v2of(pts[0]);
	trail_by_id[tr->id] = tr.get();
	trails.push_back(std::move(tr));
}

void SimCore::set_trail_retracting(int64_t id) {
	Trail *t = get_trail(id);
	if (t) t->retracting = true;
}

Trail *SimCore::get_trail(int64_t id) {
	auto it = trail_by_id.find(id);
	return it == trail_by_id.end() ? nullptr : it->second;
}

// The middle of Simulator.update: the hive's ants, the creeps (CreepSim.update), the creep trails' retraction.
void SimCore::update_a(double dt, int64_t p_update_count, bool p_freeze_spawn) {
	Entry en(this);
	update_count = p_update_count;
	freeze_spawn = p_freeze_spawn;
	update_hive_spawning(dt);
	creep_update(dt);
	retract_creep_trails(dt);
}

// Simulator.update after TrailSim.update: the resources, the effects, the projectiles.
void SimCore::update_b(double dt) {
	Entry en(this);
	update_resources(dt);
	resources_done = true;
	update_effects(dt);
	for (size_t i = 0; i < projectiles.size(); i++) update_projectile(projectiles[i], dt);
	for (Projectile *p : new_projectiles) {
		projectiles.push_back(p);
		a_projectiles.append(p->mirror);
	}
	new_projectiles.clear();
	a_new_projectiles.clear();
}

// Simulator._update_tutorial_effects (the flag looked up by the caller)
void SimCore::update_tutorial_effects(bool on, String name, Vector2 pos) {
	Entry en(this);
	if (!on) {
		for (auto &te : tutorial_effects) {
			for (size_t i = 0; i < effects.size(); i++) {
				if (effects[i]->id == te.second) {
					Effect *e = effects[i];
					e->alive = false;
					effects.erase(effects.begin() + i);
					a_effects.remove_at(i);
					dead_effects.push_back(e);
					break;
				}
			}
		}
		tutorial_effects.clear();
	} else if (tutorial_effects.empty()) {
		Effect *e = create_effect(name, v2of(pos), 0.0, 2, 1, -1.0);
		tutorial_effects.push_back({name, e->id});
	}
}

// --- the simulator's update parts ----------------------------------------------------------------------------

// Simulator.boost_order: boost::unordered_map's order for string keys
static std::vector<String> boost_order(const Array &keys, int64_t buckets) {
	struct T {
		int64_t b, i;
		String k;
	};
	std::vector<T> tagged;
	for (int i = 0; i < keys.size(); i++) {
		String k = keys[i];
		CharString u = k.utf8();
		int64_t seed = 0;
		for (int j = 0; j < u.length(); j++) {
			int64_t c = (uint8_t)u.get_data()[j];
			seed = (seed ^ ((c + 0x9e3779b9LL + ((seed << 6) & 0xffffffffLL) + (seed >> 2)) & 0xffffffffLL)) & 0xffffffffLL;
		}
		tagged.push_back({seed % buckets, -(int64_t)i, k});
	}
	std::sort(tagged.begin(), tagged.end(), [](const T &a, const T &b) { return a.b != b.b ? a.b < b.b : a.i < b.i; });
	std::vector<String> out;
	for (auto &t : tagged) out.push_back(t.k);
	return out;
}

// TrailSim.total_trail_length
double SimCore::total_trail_length(const String &kind) {
	Dictionary tr = hive->mirror[Keys::k->trails];
	Array ids = tr.get(kind, Array());
	double sum = 0.0;
	int64_t n = 0;
	for (int i = 0; i < ids.size(); i++) {
		Trail *t = get_trail((int64_t)ids[i]);
		if (!t) continue;
		n += 1;
		double l = t->main_total;
		sum = add(sum, add(l, l));
	}
	if (n != 0) sum = div(sum, (double)n);
	return sum;
}

// Simulator._update_hive_spawning
void SimCore::update_hive_spawning(double dt) {
	if (!hive || !hive->alive) return;
	Dictionary trd = hive->mirror[Keys::k->trails];
	for (const String &kind : boost_order(trd.keys(), 11)) {
		Array ids = trd[kind];
		if (ids.is_empty()) continue;
		double length = total_trail_length(kind);
		std::string ks = key(kind);
		auto ti = hive->timers.find(ks);
		double timer = add(ti != hive->timers.end() ? ti->second : 0.0, dt);
		const CreepDef *d = cdef(kind);
		double speed = d->move_speed;
		double min_spawn = d->min_spawn;
		int64_t owned_n = (int64_t)d_owned.get(kind, 0);
		double interval = div(div(length, speed), (double)owned_n);
		double n = (double)ids.size();
		double lo = div(min_spawn, n);
		if (interval < lo) interval = lo;
		double hi = div(5.0, n);
		if (hi < interval) interval = hi;
		if (interval <= timer) {
			if ((int64_t)d_out.get(kind, 0) < owned_n) {
				auto ni = hive->next.find(ks);
				int64_t i = ni != hive->next.end() ? ni->second : 0;
				if (i < ids.size()) {
					Trail *t = get_trail((int64_t)ids[i]);
					if (t && !t->retracting) {
						Creep *c = create_creep(kind, hive->pos, "");
						c->trail = t->id;
						c->on_path = true;
						c->rot = t->heading;
						c->heading = t->heading;
					}
				}
				hive->next[ks] = (i + 1) % ids.size();
				timer = sub(timer, interval);
			} else {
				timer = interval;
			}
		}
		hive->timers[ks] = timer;
	}
}

// TrailSim._retract_creep_trails
void SimCore::retract_creep_trails(double dt) {
	for (auto &tp : trails) {
		Trail *t = tp.get();
		if (!t->retracting || t->gone) continue;
		double length = t->main_total;
		double f = clampd(mul(add(length, -100.0), 0.00041666667675599456), 0.0, 1.0);
		double dur = mla(0.20000000298023224, f, 0.699999988079071);
		t->retract_time = add(dt, t->retract_time);
		double k = clampd(div(t->retract_time, dur), 0.0, 1.0);
		t->shown = mul(length, mul(sub(1.0, k), sub(1.0, k)));
		t->dict[Keys::k->retract_time] = t->retract_time;
		t->dict[Keys::k->shown] = t->shown;
		if (dur <= t->retract_time) {
			bool walked = false;
			for (Creep *c : creeps) {
				if (c->alive && c->trail == t->id) {
					walked = true;
					break;
				}
			}
			if (!walked) {
				t->gone = true;
				t->dict[Keys::k->gone] = true;
			}
		}
	}
}

// Simulator._update_resources
void SimCore::update_resources(double dt) {
	struct Part {
		String type;
		V2 pos;
		double rot;
		String name;
	};
	std::vector<Part> parts;
	std::vector<Res *> list = resources;
	for (Res *r : list) {
		if (!r->has_body_age || dt <= 0.0) continue;
		r->body_age += 1;
		if (r->body_age < r->rd->body_updates) continue;
		double c = cosf32(r->rot);
		double s = sinf32(r->rot);
		for (const BodyPart &p : r->rd->parts) {
			double x = add(r->pos.x, sub(mul(c, p.x), mul(s, p.y)));
			double y = add(r->pos.y, add(mul(s, p.x), mul(c, p.y)));
			double pr = fmodf32(add(r->rot, p.a), TWO_PI);
			if (pr < 0.0) pr = add(pr, TWO_PI);
			parts.push_back({p.type, V2(x, y), pr, r->name});
		}
		remove_resource(r);
	}
	for (Part &p : parts) {
		if (game_resources.has(p.type)) {
			create_resource(p.type, p.pos, p.rot, p.name);
			Array xy;
			xy.append(p.pos.x);
			xy.append(p.pos.y);
			Array ev;
			ev.append("CreateResource");
			ev.append(xy);
			event(ev);
		}
	}
}

// Simulator._remove_resource
void SimCore::remove_resource(Res *r) {
	r->alive = false;
	for (size_t i = 0; i < resources.size(); i++) {
		if (resources[i] == r) {
			resources.erase(resources.begin() + i);
			a_resources.remove_at(i);
			graveyard.push_back(r);
			break;
		}
	}
	if (r->id < (int64_t)by_id.size() && by_id[r->id] == r) {
		by_id[r->id] = nullptr;
		d_res_by_id.erase(r->id);
	}
	if (r->name != "") signal_tutorial(r->name + String("_dead"));
}

// Simulator._update_effects
void SimCore::update_effects(double dt) {
	std::vector<Effect *> list = effects;
	for (Effect *e : list) {
		if (e->finished && e->behavior == 0) e->alive = false;
		if (e->alive && 0.0 < e->left) {
			double l = sub(e->left, dt);
			if (0.0 < l) e->left = l;
			else e->alive = false;
		}
		if (!e->alive) {
			for (size_t i = 0; i < effects.size(); i++) {
				if (effects[i] == e) {
					effects.erase(effects.begin() + i);
					a_effects.remove_at(i);
					dead_effects.push_back(e);
					break;
				}
			}
		}
	}
	std::vector<Floater *> fl = floaters;
	for (Floater *f : fl) {
		double l = sub(f->left, dt);
		f->pos = V2(f->pos.x, sub(f->pos.y, mul(5.0, dt)));
		if (0.0 < l) {
			f->left = l;
		} else {
			for (size_t i = 0; i < floaters.size(); i++) {
				if (floaters[i] == f) {
					floaters.erase(floaters.begin() + i);
					a_floaters.remove_at(i);
					sync_floater(f);
					dead_floaters.push_back(f);
					break;
				}
			}
		}
	}
}

// Simulator.destroy_zombies
void SimCore::destroy_zombies() {
	std::vector<Creep *> list = creeps;
	for (Creep *c : list) {
		if (!c->zombie) continue;
		for (size_t i = 0; i < creeps.size(); i++) {
			if (creeps[i] == c) {
				creeps.erase(creeps.begin() + i);
				a_creeps.remove_at(i);
				break;
			}
		}
		by_id[c->id] = nullptr;
		d_creep_by_id.erase(c->id);
		c->alive = false;
		graveyard.push_back(c);
		if (c->name != "") signal_tutorial(c->name + String("_dead"));
		if (c->has_home) {
			String t = c->cd->type;
			d_out[t] = (int64_t)d_out.get(t, 0) - 1;
			int64_t o = (int64_t)d_owned.get(t, 0) - 1;
			d_owned[t] = o > 0 ? o : 0;
		}
	}
	std::vector<Res *> rl = resources;
	for (Res *r : rl)
		if (r->zombie) remove_resource(r);
	size_t j = 0;
	Array keep;
	for (size_t i = 0; i < projectiles.size(); i++) {
		Projectile *p = projectiles[i];
		if (p->zombie) {
			dead_projectiles.push_back(p);
		} else {
			projectiles[j++] = p;
			keep.append(p->mirror);
		}
	}
	projectiles.resize(j);
	a_projectiles.clear();
	a_projectiles.append_array(keep);
}

// Simulator.attach_creep
void SimCore::attach_creep(Creep *c, Res *r) {
	{
		Array ev;
		ev.append("AttachCreep");
		ev.append(c->id);
		ev.append(r->id);
		event(ev);
	}
	Ent *ge = entity(r->group);
	Creep *g = ge && ge->ek == E_CREEP ? (Creep *)ge : nullptr;
	int64_t weight = r->rd->weight;
	if (!ge) {
		g = create_creep("worker_group", r->pos, "");
		Array xy;
		xy.append(r->pos.x);
		xy.append(r->pos.y);
		Array ev;
		ev.append("CreateCreep");
		ev.append("worker_group");
		ev.append(xy);
		ev.append("");
		event(ev);
		r->group = g->id;
		g->weight = weight;
		g->resume_skip = true;
		g->rot = r->rot;
		g->outline = r->rd->outline;
		g->outline_rot = 0.0;
	}
	if (!g) return;
	if (g->strength < weight) {
		c->in_group = true;
		c->group = g->id;
		g->attached_creeps.push_back(c->id);
		if (g->strength == 0) {
			g->trail = c->trail;
			g->path_pos = c->path_pos;
		}
		int64_t s = g->strength + worker_strength;
		g->strength = s > 0 ? s : 0;
		g->target = 0;
		g->carrying = r->id;
		input(c, I_SUB_GATHER);
	}
}

// Simulator.add_score
void SimCore::add_score(int64_t type, int64_t amount, bool show, V2 at) {
	score += amount;
	a_score_parts[type] = (int64_t)a_score_parts[type] + amount;
	Array ev;
	ev.append("AddScore");
	ev.append(type);
	ev.append(amount);
	event(ev);
	if (show) create_floater(String::num_int64(amount), at);
}

// Simulator.return_ant
void SimCore::return_ant(Creep *c) {
	Ent *home = c->has_home ? entity(c->home) : nullptr;
	Ent *ce = entity(c->carrying);
	if (ce && ce->ek == E_RES) {
		Res *carried = (Res *)ce;
		const ResDef *rd = carried->rd;
		signal_tutorial(rd->kind + String("_collected"));
		int64_t value = (int64_t)rd->value;
		int64_t sc = (int64_t)rd->score;
		Ent *h = home ? home : hive.get();
		V2 at = h ? h->pos : c->pos;
		if (rd->gives_health) {
			if (h && std::fabs(sub(h->hp, h->maxhp)) >= 0.0010000000474974513) {
				double hp = add((double)value, h->hp);
				if (hp < 0.0) hp = 0.0;
				h->hp = hp <= h->maxhp ? hp : h->maxhp;
			}
		} else if (rd->vps > 0.0) {
			food_per_second = add(food_per_second, rd->vps);
			food_generators += 1;
			add_score(1, sc, true, at);
		} else {
			food += value;
			add_score(value > 0 ? 1 : 3, sc, sc > 1, at);
		}
		carried->zombie = true;
	}
	if (home) {
		String t = c->cd->type;
		d_owned[t] = (int64_t)d_owned.get(t, 0) + 1;
	}
	std::vector<int64_t> att = c->attached_creeps;
	for (int64_t a : att) {
		Ent *ac = entity(a);
		if (ac && ac->ek == E_CREEP) return_ant((Creep *)ac);
	}
	c->zombie = true;
}

// Simulator.disband_group
void SimCore::disband_group(Creep *g) {
	Array ev;
	ev.append("DisbandGroup");
	ev.append(g->id);
	event(ev);
	for (int64_t a : g->attached_creeps) {
		Creep *ac = get_creep(a);
		if (!ac) continue;
		ac->in_group = false;
		input(ac, I_DONE_SUB_GATHER);
		ac->has_wp = false;
	}
	g->alive = false;
	g->zombie = true;
	Ent *re = entity(g->carrying);
	if (re && re->ek == E_RES && ((Res *)re)->group == g->id) ((Res *)re)->group = 0;
}

// Simulator.hit_target
void SimCore::hit_target(Creep *attacker, Ent *t, double damage, const CreepDef *adef) {
	if (t->ek == E_CREEP) {
		if (t->alive) hit_creep(attacker, (Creep *)t, damage, (!adef && attacker) ? attacker->cd : adef);
		return;
	}
	if (!t->alive) return;
	if (t->ek == E_RES && attacker && attacker->alive && attacker->cd->owner != 1) {
		Creep *cg = get_creep(((Res *)t)->group);
		if (cg) {
			disband_group(cg);
			return;
		}
		attacker->seeking = true;
	}
	if (damage <= 0.0) return;
	if (t->ek == E_RES && attacker && attacker->has_home && ((Res *)t)->cat != 1) {
		Res *r = (Res *)t;
		if (r->cat == 2) {
			attach_creep(attacker, r);
			return;
		}
		double left = sub(r->hp, damage);
		if (left > 0.0) {
			Res *pr = create_resource(r->rd->pool_type, attacker->pos, 0.0, "");
			Array xy;
			xy.append(pr->pos.x);
			xy.append(pr->pos.y);
			Array ev;
			ev.append("CreateResource");
			ev.append(xy);
			event(ev);
			attach_creep(attacker, pr);
			r->hp = left;
		} else {
			r->zombie = true;
		}
		return;
	}
	double hp = sub(t->hp, damage);
	if (hp <= 0.0) {
		kill_target(attacker, t);
		return;
	}
	t->hp = hp;
	if (t == hive.get()) {
		double f = div(1.0, t->maxhp);
		double a = mul(f, 2.5);
		double ratio = div(sub(mul(damage, f), a), sub(mul(f, 100.0), a));
		ratio = clampd(ratio, 0.0, 1.0);
		double v = mla(1.25, ratio, 3.75);
		if (camera_shake < v) camera_shake = v;
		a_hive_warnings.append(mul(damage, f));
	}
	if (attacker) attacker->seeking = true;
}

// Simulator.kill_target
void SimCore::kill_target(Creep *attacker, Ent *t) {
	{
		Array ev;
		ev.append("KillTarget");
		ev.append(t->id);
		event(ev);
	}
	t->hp = 0.0;
	if (t == hive.get()) {
		t->alive = false;
		hive_destroyed_update = update_count;
	} else if (t->ek == E_CREEP) {
		Creep *tc = (Creep *)t;
		const CreepDef *td = tc->cd;
		tc->killed = true;
		tc->alive = false;
		if (attacker && attacker->cd->owner_ants) {
			int64_t sc = (int64_t)add(mul((double)td->score_on_kill, tc->score_mul), 0.5);
			add_score(0, sc, sc > 0, tc->pos);
		}
		double xd = td->death_x_damage;
		if (xd > 0.0) {
			Profile pr;
			pr.def = td;
			pr.attacker = tc->id;
			pr.target = 0;
			pr.aim = tc->pos;
			Projectile *xp = create_projectile(td->death_x_type, pr, xd, td->death_x_radius, 0, td->death_x_mask, false, tc->pos, 0.0);
			if (xp) xp->timer = 0.07000000029802322;
		}
		double xs = td->death_x_shake;
		if (xs > 0.0 && camera_shake < xs) camera_shake = xs;
		if (td->death_resource != "" && game_resources.has(td->death_resource)) {
			Res *b = create_resource(td->death_resource, tc->pos, tc->rot, "");
			Array xy;
			xy.append(b->pos.x);
			xy.append(b->pos.y);
			Array ev;
			ev.append("CreateResource");
			ev.append(xy);
			event(ev);
		}
		if (td->death_effect != "") {
			double a = next_fp_scale(6.2831854820251465);
			create_effect(td->death_effect, tc->pos, a, 2, 0, -1.0, td->death_effect_scale);
		}
		if (td->remains_effect != "") {
			double a = next_fp_scale(6.2831854820251465);
			create_effect(td->remains_effect, tc->pos, a, 0, 1, 90.0);
		}
		tc->zombie = true;
	} else {
		if (t->ek == E_RES) create_effect("deathsplat", t->pos, next_fp_scale(6.2831854820251465), 2, 0, -1.0);
		t->alive = false;
		remove_resource((Res *)t);
	}
}

// Simulator._hit_creep
void SimCore::hit_creep(Creep *attacker, Creep *t, double damage, const CreepDef *adef) {
	const CreepDef *td = t->cd;
	double ev = td->evasion;
	if (ev > 0.0) {
		if (next_fp() <= ev) {
			create_floater("game_evasion", t->pos);
			damage = 0.0;
		}
	}
	if (td->no_damage) return;
	int atk = adef ? adef->attack_type : 0;
	int dfn = td->defense_type;
	double mult = (atk == dfn && atk != 0) ? 0.5 : 1.0;
	double left = sub(t->hp, mul(mult, damage));
	input(t, I_WAS_ATTACKED);
	if (attacker && attacker->alive && (td->target_mask & attacker->cd->group) != 0) {
		if (!td->ignore_attackers && !attacker->cd->no_aggro) {
			input(t, I_HAS_ATTACKER);
			t->attacker = attacker->id;
			if (td->backup_radius > 0.0) call_for_backup(t);
		}
		if (attacker->cd->owner != 1) {
			Creep *cg = get_creep(t->group);
			if (cg) disband_group(cg);
		}
	}
	if (damage > 0.0) {
		if (left <= 0.0) {
			kill_target(attacker, t);
		} else {
			t->hp = left;
			if (td->owner != 2) create_effect("fightsplat", t->pos, next_fp_scale(6.2831854820251465), 2, 0, -1.0);
			if (attacker) {
				double s = sub(t->speedmul, attacker->cd->slow_effect);
				t->speedmul = minf(maxf(s, td->slow_min), 1.0);
			}
		}
	}
}

// Simulator.cell_objects
std::vector<Ent *> SimCore::cell_objects(V2 at, double R, int64_t mask) {
	struct F {
		int64_t k0, k1, k2, k3;
		Ent *o;
	};
	std::vector<F> found;
	auto near = [&](Ent *o) {
		double dx = sub(o->pos.x, at.x);
		double dy = sub(o->pos.y, at.y);
		double rr = add(R, o->radius);
		return add(mul(dx, dx), mul(dy, dy)) < mul(rr, rr);
	};
	if ((mask & 0x40) != 0 && hive && hive->alive && near(hive.get())) {
		int hx = (int)std::floor(hive->pos.x / 256.0), hy = (int)std::floor(hive->pos.y / 256.0);
		hx = hx < 0 ? 0 : (hx > 4 ? 4 : hx);
		hy = hy < 0 ? 0 : (hy > 3 ? 3 : hy);
		found.push_back({hy, hx, 6, -1, hive.get()});
	}
	if ((mask & 0x20) != 0)
		for (Res *r : resources)
			if (r->alive && !r->zombie && near(r)) found.push_back({r->cy, r->cx, 5, r->cell_seq, r});
	for (Creep *c : creeps) {
		if (c->fresh || !c->alive || c->zombie) continue;
		int64_t g = c->cd->group & mask;
		if (g == 0 || !near(c)) continue;
		int64_t bit = 0;
		while (g > 1 && (g & 1) == 0) {
			g >>= 1;
			bit += 1;
		}
		found.push_back({c->cy, c->cx, bit, c->cell_seq, c});
	}
	std::sort(found.begin(), found.end(), [](const F &a, const F &b) {
		if (a.k0 != b.k0) return a.k0 < b.k0;
		if (a.k1 != b.k1) return a.k1 < b.k1;
		if (a.k2 != b.k2) return a.k2 < b.k2;
		return a.k3 < b.k3;
	});
	std::vector<Ent *> out;
	out.reserve(found.size());
	for (auto &f : found) out.push_back(f.o);
	return out;
}

// Simulator.damage_splash
void SimCore::damage_splash(const Profile &profile, V2 at, double R, double damage, int64_t mask, int64_t falloff, bool direct) {
	Creep *attacker = get_creep(profile.attacker);
	for (Ent *o : cell_objects(at, R, mask)) {
		if (o->id == profile.attacker) continue;
		double dx = sub(o->pos.x, at.x);
		double dy = sub(o->pos.y, at.y);
		double dist = sqrt32(mla(mul(dx, dx), dy, dy));
		double e = mla(dist, o->radius, -0.20000000298023224);
		if (e < 0.0) e = 0.0;
		double share = sub(1.0, div(e, R));
		double f = 0.0;
		if (falloff == 0) f = damage;
		else if (falloff == 1) f = mul(damage, minf(maxf(share, 0.0), 1.0));
		if (direct && dist <= 6.5 && o->ek == E_CREEP && !((Creep *)o)->bullseye) {
			((Creep *)o)->bullseye = true;
			f = mul(f, 3.0);
			create_floater("game_bullseye", o->pos);
		}
		hit_target(attacker, o, f, profile.def);
	}
}

// Simulator._update_projectile
void SimCore::update_projectile(Projectile *p, double dt) {
	if (p->zombie) return;
	const ProjDef *pd = p->pd;
	int64_t kind = pd->kind;
	Ent *tgt = entity(p->target);
	if (kind == 1 && tgt) {
		p->at = tgt->pos;
	} else if (kind == 5) {
		if (tgt) {
			double vx = sub(tgt->pos.x, p->pos.x);
			double vy = sub(tgt->pos.y, p->pos.y);
			p->t50 = sub(p->t50, dt);
			double d = sqrt32(mla(mul(vx, vx), vy, vy));
			if (p->t50 <= 0.0) {
				p->t50 = 0.20000000298023224;
				p->t54 = next_int(0, 6);
			}
			double lim = mul(dt, 2.5);
			double turn;
			if (d < 100.0) {
				p->t54 = 10;
				turn = smallest_angle_delta(p->rot, get_angle(vx, vy));
			} else if (p->t54 == 0) {
				turn = mul(lim, -0.1666666716337204);
			} else if (p->t54 == 1) {
				turn = mul(lim, 0.1666666716337204);
			} else {
				turn = smallest_angle_delta(p->rot, get_angle(vx, vy));
			}
			turn = minf(maxf(turn, -lim), lim);
			double a = add(turn, p->rot);
			p->at = V2(mla(p->pos.x, d, cosf32(a)), mla(p->pos.y, d, sinf32(a)));
		}
	} else {
		p->at = p->aim;
	}
	double step = mul(dt, pd->speed);
	double vx = sub(p->at.x, p->pos.x);
	double vy = sub(p->at.y, p->pos.y);
	double dist = sqrt32(mla(mul(vx, vx), vy, vy));
	double dx = 0.0, dy = 0.0;
	if (dist > 0.0) {
		dx = div(vx, dist);
		dy = div(vy, dist);
	}
	if (dx == 0.0 && dy == 0.0) dx = 1.0;
	bool arrived = false;
	if (kind == 2) {
		p->timer = sub(p->timer, dt);
		arrived = !(p->timer > 0.0);
	} else if (kind == 4) {
		p->timer = sub(p->timer, dt);
		p->t50 = sub(p->t50, dt);
		bool fired_ = p->t50 <= 0.0;
		if (fired_) {
			p->t50 = 0.4000000059604645;
			damage_splash(p->profile, p->at, p->splash, p->damage, p->mask, p->falloff, p->direct);
		}
		if (p->timer <= 0.0) {
			p->zombie = true;
		} else {
			p->pos = V2(mla(p->pos.x, step, dx), mla(p->pos.y, step, dy));
			p->rot = get_angle(dx, dy);
		}
		if (fired_ && pd->hit_effect != "")
			create_effect(pd->hit_effect, p->at, next_fp_scale(6.2831854820251465), 1, 0, -1.0, pd->effect_scale);
		return;
	} else if (kind == 5) {
		arrived = dist <= maxf(10.0, mul(step, 1.2000000476837158));
	} else {
		arrived = step >= dist;
	}
	if (!arrived) {
		p->pos = V2(mla(p->pos.x, step, dx), mla(p->pos.y, step, dy));
		p->rot = get_angle(dx, dy);
		return;
	}
	if (p->splash > 0.0) damage_splash(p->profile, p->at, p->splash, p->damage, p->mask, p->falloff, p->direct);
	else if (tgt) hit_target(get_creep(p->profile.attacker), tgt, p->damage, p->profile.def);
	if (pd->shake > 0.0 && camera_shake < pd->shake) camera_shake = pd->shake;
	if (pd->cue != "") a_projectile_cues.append(pd->cue);
	if (pd->follow_up != "") {
		Projectile *fu = create_projectile(pd->follow_up, p->profile, 4.0, p->splash, 0, p->mask, false, p->at, 0.0);
		if (fu) fu->timer = 2.5;
	}
	p->zombie = true;
	if (pd->hit_effect != "") create_effect(pd->hit_effect, p->at, next_fp_scale(6.2831854820251465), 1, 0, -1.0, pd->effect_scale);
}

// Simulator._call_for_backup
void SimCore::call_for_backup(Creep *t) {
	double R = t->cd->backup_radius;
	for (Creep *o : creeps) {
		if (!o->alive || o->zombie || (o->cd->group & t->cd->group) == 0) continue;
		if (o->cd->backup_radius <= 0.0) continue;
		double dx = sub(o->pos.x, t->pos.x);
		double dy = sub(o->pos.y, t->pos.y);
		double rr = add(R, o->radius);
		if (!(add(mul(dx, dx), mul(dy, dy)) < mul(rr, rr))) continue;
		int64_t cur = o->target;
		if (hive && cur == hive->id && !can_attack_object(t, hive.get())) {
			o->target = t->target;
			cur = o->target;
		}
		if (cur == 0) o->target = t->target;
	}
}

// Simulator.try_order_airstrike
void SimCore::try_order_airstrike(V2 target) {
	if (!hive || !hive->alive) return;
	if (!((int64_t)d_out.get("bomber", 0) < (int64_t)d_owned.get("bomber", 0))) return;
	signal_tutorial("sent_bomber");
	Creep *c = create_creep("bomber", hive->pos, "");
	if (!c) return;
	c->has_wp = true;
	c->wp = target;
	double vx = sub(target.x, c->pos.x);
	double vy = sub(target.y, c->pos.y);
	double a;
	if (sqrt32(mla(mul(vx, vx), vy, vy)) < 100.0) a = get_angle(vx, vy);
	else a = next_fp_range(0.0, 6.2831854820251465);
	c->heading = a;
	c->rot = a;
	Effect *e = create_effect("bombcursor", target, 0.0, 2, 1, -1.0);
	c->cursor = e->id;
}

// --- batch reads for the drawing side -------------------------------------------------------------------------

PackedFloat32Array SimCore::creep_batch() const {
	PackedFloat32Array out;
	out.resize(creeps.size() * 8);
	float *w = out.ptrw();
	for (size_t i = 0; i < creeps.size(); i++) {
		const Creep *c = creeps[i];
		w[i * 8 + 0] = (float)c->id;
		w[i * 8 + 1] = (float)c->pos.x;
		w[i * 8 + 2] = (float)c->pos.y;
		w[i * 8 + 3] = (float)c->rot;
		w[i * 8 + 4] = (float)c->anim;
		w[i * 8 + 5] = (float)c->anim_speed;
		w[i * 8 + 6] = (float)c->f20;
		w[i * 8 + 7] = (float)((c->alive ? 1 : 0) | (c->zombie ? 2 : 0) | (c->fresh ? 4 : 0));
	}
	return out;
}

PackedFloat32Array SimCore::resource_batch() const {
	PackedFloat32Array out;
	out.resize(resources.size() * 5);
	float *w = out.ptrw();
	for (size_t i = 0; i < resources.size(); i++) {
		const Res *r = resources[i];
		w[i * 5 + 0] = (float)r->id;
		w[i * 5 + 1] = (float)r->pos.x;
		w[i * 5 + 2] = (float)r->pos.y;
		w[i * 5 + 3] = (float)r->rot;
		w[i * 5 + 4] = (float)r->hp;
	}
	return out;
}

// --- bindings ---------------------------------------------------------------------------------------------------

void SimCore::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "simulator", "level", "game", "rng", "refs", "signal_tutorial"), &SimCore::setup);
	ClassDB::bind_method(D_METHOD("create_hive", "pos"), &SimCore::create_hive);
	ClassDB::bind_method(D_METHOD("create_creep", "type", "pos", "name"), &SimCore::create_creep_gd);
	ClassDB::bind_method(D_METHOD("create_resource", "type", "pos", "rot", "name"), &SimCore::create_resource_gd);
	ClassDB::bind_method(D_METHOD("spawn_entry", "res", "type", "x", "y", "name"), &SimCore::spawn_entry);
	ClassDB::bind_method(D_METHOD("create_effect", "name", "pos", "rot", "group", "behavior", "time", "scale"), &SimCore::create_effect_gd);
	ClassDB::bind_method(D_METHOD("create_floater", "text", "pos", "scale"), &SimCore::create_floater_gd);
	ClassDB::bind_method(D_METHOD("new_id"), &SimCore::new_id);
	ClassDB::bind_method(D_METHOD("add_trail", "trail"), &SimCore::add_trail);
	ClassDB::bind_method(D_METHOD("set_trail_retracting", "id"), &SimCore::set_trail_retracting);
	ClassDB::bind_method(D_METHOD("update_a", "dt", "update_count", "freeze_spawn"), &SimCore::update_a);
	ClassDB::bind_method(D_METHOD("update_b", "dt"), &SimCore::update_b);
	ClassDB::bind_method(D_METHOD("update_tutorial_effects", "on", "name", "pos"), &SimCore::update_tutorial_effects);
	ClassDB::bind_method(D_METHOD("destroy_zombies"), &SimCore::destroy_zombies_gd);
	ClassDB::bind_method(D_METHOD("try_order_airstrike", "target"), &SimCore::try_order_airstrike_gd);
	ClassDB::bind_method(D_METHOD("creep_batch"), &SimCore::creep_batch);
	ClassDB::bind_method(D_METHOD("resource_batch"), &SimCore::resource_batch);
#define PROP(name, type)                                                                         \
	ClassDB::bind_method(D_METHOD("get_" #name), &SimCore::get_##name);                          \
	ClassDB::bind_method(D_METHOD("set_" #name, "v"), &SimCore::set_##name);                     \
	ADD_PROPERTY(PropertyInfo(Variant::type, #name), "set_" #name, "get_" #name);
	PROP(food, INT)
	PROP(score, INT)
	PROP(camera_shake, FLOAT)
	PROP(food_per_second, FLOAT)
	PROP(food_generators, INT)
	PROP(next_id, INT)
	PROP(hive_destroyed_update, INT)
	PROP(current_dt, FLOAT)
	PROP(resources_done, BOOL)
#undef PROP
	ClassDB::bind_method(D_METHOD("get_cell_counter"), &SimCore::get_cell_counter);
}
