## imf::CreepSimulator's helpers that GDScript still calls. The creep simulation itself (the behaviour machines,
## movement, pushing, attacks; evidence C from the machine code, compared frame by frame with the oracle: see
## tests/replay.gd and tools/diff_oracle.py) runs in C++: SimCore, native/src/sim_creeps.cpp (native/SIM_API.md).
class_name CreepSim
extends RefCounted


## The loaded CreepDefinition's bytes (data/creep_defs.json "raw", tools/oracle/export_creep_defs.py).
static func def_u8(cd: Dictionary, off: int) -> int:
	var raw: Array = cd.get("raw", [])
	return int(raw[off]) if off < raw.size() else 0


static func _def_bytes(cd: Dictionary, off: int) -> PackedByteArray:
	var raw: Array = cd.get("raw", [])
	var b := PackedByteArray()
	if off + 4 <= raw.size():
		for i in 4:
			b.append(int(raw[off + i]))
	return b


static func def_i32(cd: Dictionary, off: int) -> int:
	var b := _def_bytes(cd, off)
	return b.decode_s32(0) if b.size() == 4 else 0


static func def_f32(cd: Dictionary, off: int, fallback := 0.0) -> float:
	var b := _def_bytes(cd, off)
	return b.decode_float(0) if b.size() == 4 else fallback


## Creep::TriggerAnimation: the animation machine (built in Creep::Creep) moves on a trigger its state has a way
## for: idle, walk and attack go to each other and to attack_once; attack_once goes back to idle on "done" (the
## Visualizer's trigger when the clip has played). Evidence B for idle/walk/attack (oracle log
## build/oracle/sprites/level0.anim.jsonl); attack_once's ways are read from the constructor only (evidence C).
## (The native simulation has the same machine, SimCore::trigger_animation, and reads a creep's "anim" back after the
## Visualizer's "done".)
const ANIM_WAYS := {"idle": ["walk", "attack", "attack_once"], "walk": ["idle", "attack", "attack_once"],
	"attack": ["idle", "walk", "attack_once"], "attack_once": ["done"]}


static func trigger_animation(c: Dictionary, name: String) -> void:
	var cur := String(c.get("anim", "idle"))
	if cur == name:
		return  # (no state has a way to itself)
	if name in ANIM_WAYS.get(cur, []):
		c.anim = "idle" if name == "done" else name
