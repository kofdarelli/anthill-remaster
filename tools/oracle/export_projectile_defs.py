"""Export the ProjectileDefinitionTable (evidence B): the original builds it in code, not from XML.

  .venv/Scripts/python.exe -B tools/oracle/export_projectile_defs.py   -> data/projectile_defs.json

Entries are 0x2c bytes: +0 type, +4 name, +8 sprite, +0xc an int (1-3), +0x10 hit effect, +0x14 cue, +0x18 effect
scale, +0x1c movement kind (0 mortar arc, 1 straight/homing, 2 timed explosion, 3 bomb, 4 burner, 5 anti-air),
+0x20 speed, +0x24 camera shake, +0x28 follow-up projectile.
"""
import json, struct, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import boot, emu, record

OUT = emu.ROOT / "data/projectile_defs.json"
g = boot.Game(); E = g.E
while not g.menus or g.frame < 300: g.step()
tab = E.r32(0x9de8d0 + 0x3689a4)  # ProjectileDefinitionTable's vector (GetType's literal pool)
f = lambda a: struct.unpack("<f", struct.pack("<I", E.r32(a)))[0]
out = {}
for p in range(E.r32(tab), E.r32(tab + 4), 0x2c):
    name = record.std_str(E, p + 4)
    out[name] = {"type": E.r32(p), "sprite": record.std_str(E, p + 8), "i0c": E.r32(p + 0xc),
                 "hit_effect": record.std_str(E, p + 0x10), "cue": record.std_str(E, p + 0x14), "effect_scale": f(p + 0x18),
                 "kind": E.r32(p + 0x1c), "speed": f(p + 0x20), "shake": f(p + 0x24), "follow_up": record.std_str(E, p + 0x28)}
    print(name, out[name], flush=True)
OUT.write_text(json.dumps(out, indent=1) + "\n", encoding="utf8")
print("wrote", OUT)
