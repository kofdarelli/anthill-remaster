"""The original's sprite clocks: per frame, each creep's animation state (Creep+0x164, the label its sprite shows) and
animation speed (Creep+0x134); on chosen frames, the tree of every sprite SpriteVisualizer::DrawSprite draws, with
each node's clock (evidence B for the port's SpriteClock).

    .venv/Scripts/python.exe -B tools/oracle/sprite_probe.py level0 300,1500,5000,10400
        -> build/oracle/sprites/<level>.anim.jsonl   one row per creep whose label changed: frame, id, def, label
           build/oracle/sprites/<level>_<f>.json     the drawn sprite trees of frame f

A Sprite node (imf::Sprite): +0x08/+0x0c start/end frame in its parent, +0x10/+0x14 position, +0x28 rotation,
+0x5c visible, +0x64 time, +0x68 frame duration (1 / FrameRate), +0x70 frame, +0x74 last frame (largest child end),
+0x84 speed, +0xe4 playing, +0xe5 done, +0xe6 stop at the end, +0xe8 children (vector), +0x134 definition name.
"""
import json, sys, time
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import boot, emu, record
from unicorn import UC_HOOK_CODE

level = sys.argv[1]
want = sorted(int(x) for x in sys.argv[2].split(","))
rec = [json.loads(l) for l in open(emu.ROOT / f"build/oracle/{level}.play.jsonl")]
touches = {}
for r in rec:
    if "touch" in r: touches.setdefault(r["frame"], []).append((r["touch"], [tuple(p) for p in r["points"]]))

g = boot.Game(); E = g.E
f32 = lambda a: round(record.f32(E, a), 5)
def node(s, depth=0):
    kids = record.vec(E, s + 0xE8)
    n = {"name": record.std_str(E, s + 0x134), "start": E.r32(s + 8), "end": E.r32(s + 0xC), "frame": E.r32(s + 0x70),
         "last": E.r32(s + 0x74), "time": f32(s + 0x64), "speed": f32(s + 0x84),
         "flags": [E.uc.mem_read(s + o, 1)[0] for o in (0x5C, 0xE4, 0xE5, 0xE6)]}
    if depth == 0: n.update(x=f32(s + 0x10), y=f32(s + 0x14), rot=f32(s + 0x28))
    if depth < 6 and kids: n["kids"] = [node(k, depth + 1) for k in kids]
    return n
drawn = []; on = [False]
a = E.sym["_ZN3imf16SpriteVisualizer10DrawSpriteERNS_6SpriteERNS_13ITextureBatchE"] if "_ZN3imf16SpriteVisualizer10DrawSpriteERNS_6SpriteERNS_13ITextureBatchE" in E.sym else None
if a is None:
    a = next(v for k, v in E.sym.items() if "SpriteVisualizer10DrawSprite" in k)
def h(uc, ad, s, _):
    if on[0]: drawn.append((uc.reg_read(emu.REGS[0]), E.where(uc.reg_read(emu.LR)).split("+")[0]))
E.uc.hook_add(UC_HOOK_CODE, h, begin=a, end=a); E.uc.ctl_flush_tb()

while not g.menus or g.frame < 300: g.step()
g.start_level(level); g.sim = None
while g.state != 4 or not g.sim: g.step()
out = emu.ROOT / "build/oracle/sprites"; out.mkdir(parents=True, exist_ok=True)
anim = open(out / f"{level}.anim.jsonl", "w"); last = {}; t0 = time.time()
f = 0
while f <= want[-1]:
    for kind, pts in touches.get(f, []): g.touch(kind, *pts)
    g.step()
    for c in record.vec(E, g.sim + 0x4C):
        if not E.uc.mem_read(c + 0xC, 1)[0]: continue
        cid = E.r32(c + 0x10); lab = record.std_str(E, c + 0x164)
        if last.get(cid) != lab:
            anim.write(json.dumps({"frame": f, "id": cid, "def": record.def_name(E, E.r32(c + 0x138)), "label": lab}) + "\n")
            last[cid] = lab
    if f in want:
        on[0] = True; drawn.clear()
        E.call("_ZN3imf6System4DrawEv"); on[0] = False
        creeps = {}
        for c in record.vec(E, g.sim + 0x4C):
            if E.uc.mem_read(c + 0xC, 1)[0]:
                creeps[E.r32(c + 0x10)] = {"label": record.std_str(E, c + 0x164), "speed": f32(c + 0x134), "x": f32(c + 0x14), "y": f32(c + 0x18)}
        info = {"frame": f, "creeps": creeps, "drawn": [dict(node(s), caller=w) for s, w in drawn]}
        (out / f"{level}_{f}.json").write_text(json.dumps(info))
        print(f"frame {f}: {len(drawn)} sprites ({time.time() - t0:.0f} s)", flush=True)
    f += 1
anim.close()
