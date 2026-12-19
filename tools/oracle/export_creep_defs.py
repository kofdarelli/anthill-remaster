"""Export the parts of each CreepDefinition that the original computes while loading (evidence B).

  .venv/Scripts/python.exe -B tools/oracle/export_creep_defs.py   -> data/creep_defs.json

CreepDefinition::Load turns names into numbers the XML does not hold directly: +0x8 the owner kind (1 = ants),
+0x1c the creep's own group bits (Group), +0x20 the groups it attacks (AttackTargetGroup, a mask: the cell
system only returns objects whose bits meet it), +0x28 the preferred target types (a vector of strings),
+0x60 the enemy search radius. FindPreferredTargetCreep and the fights read these.
"raw" holds the definition's first 0x110 bytes as they are after loading, for the fields read by offset
(CreepSimulator.cd_f32 / cd_i32 / cd_u8 in the port: +0xd, +0xe, +0x14 attack kind, +0x24, +0xa8, +0xac, +0xf8, ...).
"""
import json, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import boot, emu, record

OUT = emu.ROOT / "data/creep_defs.json"
d = json.load(open(emu.ROOT / "data/xml/GameData/creeps.json", encoding="utf8"))
names = [next((c["text"].strip() for c in r["children"] if c["tag"] == "Type"), "") for r in d["root"]["children"]]

g = boot.Game(); E = g.E
while not g.menus or g.frame < 300: g.step()
out = {}
for nm in names:
    cd = E.call("_ZN3imf20CreepDefinitionTable13GetDefinitionERKSs", boot.std_string(E, nm))[0]
    b, e = E.r32(cd + 0x28), E.r32(cd + 0x2c)
    out[nm] = {"owner": E.r32(cd + 8), "group": E.r32(cd + 0x1c), "target_mask": E.r32(cd + 0x20),
               "preferred": [record.std_str(E, a) for a in range(b, e, 4)], "search_radius": E.rf(cd + 0x60),
               "raw": list(bytes(E.uc.mem_read(cd, 0x110)))}
    print(nm, {k: v for k, v in out[nm].items() if k != 'raw'}, flush=True)
OUT.write_text(json.dumps(out, indent=1) + "\n", encoding="utf8")
print("wrote", OUT)
