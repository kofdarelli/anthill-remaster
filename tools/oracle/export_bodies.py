"""Export what a dead bug's body resource does, measured in the original (evidence B).

  .venv/Scripts/python.exe -B tools/oracle/export_bodies.py   -> data/bodies.json

A "<bug>_body" resource (the DeathResource in creeps.xml) has no hit points: it lies there while its sprite
plays once, and when the animation ends the Visualizer hands its child sprites back to the simulation
(Visualizer::UpdateGameObjects fills Resource+0x58 with SubParts: child sprite name, position, angle), and
Simulator::UpdateResource turns each child that names a resource definition into a resource
(CreateResource) and removes the body. The drawing side decides when and where, so the port takes both
from here: for each body type, the number of simulation updates from CreateResource to the update that
makes the parts, and each part's offset in the body's own frame (x, y for rotation 0) and its angle
relative to the body. The tool creates every body at rotation 0 and at rotation 1 rad and checks that the
second is the first rotated.
"""
import json, math, struct, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import boot, emu, record
from unicorn import UC_HOOK_CODE

OUT = emu.ROOT / "data/bodies.json"
names = []
d = json.load(open(emu.ROOT / "data/xml/GameData/resources.json", encoding="utf8"))
for r in d["root"]["children"]:
    t = next((c["text"].strip() for c in r["children"] if c["tag"] == "Type"), "")
    if t.endswith("_body"): names.append(t)

g = boot.Game(); E = g.E
while not g.menus or g.frame < 300: g.step()
g.start_level("level11"); g.sim = None             # level 11 has no tutorial: the simulation runs freely
while g.state != 4 or not g.sim: g.step()
for _ in range(120): g.step()                       # past the loading hold (dt = 0)
S = g.sim
made = []
# where a ResourceDefinition keeps its type name (found on a known definition)
probe = E.call("_ZN3imf23ResourceDefinitionTable13GetDefinitionERKSs", boot.std_string(E, "aphid"))[0]
NAME_OFF = next(o for o in range(0, 0x40, 4) if record.std_str(E, probe + o) == "aphid")
def hook(uc, a, s, _):
    p = uc.reg_read(emu.REGS[2])
    made.append((record.std_str(E, uc.reg_read(emu.REGS[1]) + NAME_OFF), E.rf(p), E.rf(p + 4), emu.i2f(uc.reg_read(emu.REGS[3]))))
a = E.sym["_ZN3imf9Simulator14CreateResourceERKNS_18ResourceDefinitionERKNS_9fpVector2EfRKSs"]
E.uc.hook_add(UC_HOOK_CODE, hook, begin=a, end=a); E.uc.ctl_flush_tb()


def run(name, x, y, rot):
    rd = E.call("_ZN3imf23ResourceDefinitionTable13GetDefinitionERKSs", boot.std_string(E, name))[0]
    res = E.call("_ZN3imf9Simulator14CreateResourceERKNS_18ResourceDefinitionERKNS_9fpVector2EfRKSs", S, rd,
                 E.put(struct.pack("<ff", x, y)), rot, boot.std_string(E, ""))[0]
    rid = E.r32(res + 0x10); made.clear()
    for n in range(1, 2000):
        g.step()
        if not [o for o in record.vec(E, S + 0x70) if E.r32(o + 0x10) == rid]:
            return n, [(m[0], m[1] - x, m[2] - y, m[3] - rot) for m in made]
    raise RuntimeError(f"{name}: the body never went away")


out = {}
for nm in names:
    n0, parts0 = run(nm, 0.0, 0.0, 0.0)
    n1, parts1 = run(nm, 0.0, 0.0, 1.0)
    ok = n0 == n1 and len(parts0) == len(parts1)
    c, s_ = math.cos(1.0), math.sin(1.0)
    for p0, p1 in zip(parts0, parts1):
        ok = ok and abs(p0[1] * c - p0[2] * s_ - p1[1]) < 1e-3 and abs(p0[1] * s_ + p0[2] * c - p1[2]) < 1e-3
    out[nm] = {"updates": n0, "parts": [[p[0], p[1], p[2], p[3]] for p in parts0], "rotates": ok}
    print(nm, n0, len(parts0), "rotation check", ok, flush=True)

# Every resource's outline (Resource+0x64, a Polygon: +0 position, +8 scale, +0x10 angle, +0x14 the points
# in the resource's own frame, +0x20 the same moved by position/scale/angle, +0x2c the length round it).
# AttachCreep copies it into the worker_group, and GetSubCreepPositionInGroup spreads the carriers along it.
def outline(res):
    pg = E.r32(res + 0x64)
    if not pg:
        return None
    def pts(o):
        b, e = E.r32(pg + o), E.r32(pg + o + 4)
        return [[E.rf(q), E.rf(q + 4)] for q in range(b, e, 8)]
    return {"points": pts(0x14), "scale": [E.rf(pg + 8), E.rf(pg + 12)], "length": E.rf(pg + 0x2c)}


outlines = {}
all_names = [next((c["text"].strip() for c in r["children"] if c["tag"] == "Type"), "") for r in d["root"]["children"]]
for nm in all_names:
    rd = E.call("_ZN3imf23ResourceDefinitionTable13GetDefinitionERKSs", boot.std_string(E, nm))[0]
    res = E.call("_ZN3imf9Simulator14CreateResourceERKNS_18ResourceDefinitionERKNS_9fpVector2EfRKSs", S, rd,
                 E.put(struct.pack("<ff", 0.0, 0.0)), 0.0, boot.std_string(E, ""))[0]
    outlines[nm] = outline(res)
    print(nm, outlines[nm], flush=True)
out["_outlines"] = outlines
OUT.write_text(json.dumps(out, indent=1) + "\n", encoding="utf8")
print("wrote", OUT)
