"""The original's menus at work: which sprite clocks are started, stopped and moved, by whom, on which frame
(evidence B for the port's AbstractMenu module, game/draw/menu.gd).

    .venv/Scripts/python.exe -B tools/oracle/menu_probe.py level0 1500,5000 [--from 0] [--to 10700]
        -> build/oracle/menus/<level>.events.jsonl   one row per event: boot frame, level frame (-1 before), kind, ...
           build/oracle/menus/<level>_<f>.json       on chosen level frames: every drawn menu's whole sprite tree

Events (each logged when its signature was not seen on the frame before, so a call made every frame shows once):
  menu      AbstractMenu constructor: this, sprite name
  anim      SwitchMenuItem::StartAnimation(this, n) (0 idle, 1 intro, 2 outro) with the item's sprite
  update    the set of AbstractMenus updated this frame (logged when it changes)
  play/stop/goto/vis ...  Sprite::PlayAll / StopAll / ResetAll / PlayAllChildren, DoPlay, DoGotoAndPlay,
            DoGotoAndPlayOnce, DoGotoAndStop, DoLastVisibleChildPlayOnce, DoResetLastVisibleChildAnimationDone,
            DoSetVisible: node address, its definition name (+0x134), the argument, the caller
Sprite node fields as in sprite_probe.py. Ghidra's addresses are 0x10000 above the emulator's.
"""
import bisect, json, sys, time
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import boot, emu, record
from unicorn import UC_HOOK_CODE

level = sys.argv[1]
want = sorted(int(x) for x in sys.argv[2].split(",")) if len(sys.argv) > 2 and sys.argv[2][0].isdigit() else []
def opt(name, d):
    return int(sys.argv[sys.argv.index(name) + 1]) if name in sys.argv else d
to = opt("--to", want[-1] if want else 10700)
rec = [json.loads(l) for l in open(emu.ROOT / f"build/oracle/{level}.play.jsonl")]
touches = {}
for r in rec:
    if "touch" in r: touches.setdefault(r["frame"], []).append((r["touch"], [tuple(p) for p in r["points"]]))

g = boot.Game(); E = g.E
addrs = sorted(E.addr_name)
def where(a):
    i = bisect.bisect_right(addrs, a & ~1) - 1
    return E.addr_name[addrs[i]] if i >= 0 else "?"
def demangle_short(n):
    import re
    m = re.findall(r"N3imf(\d+)(\w+)", n)
    if not m: return n
    s = n.split("N3imf", 1)[1]; parts = []
    while s and s[0].isdigit():
        k = 0
        while s[k].isdigit(): k += 1
        L = int(s[:k]); parts.append(s[k:k + L]); s = s[k + L:]
    return "::".join(parts) or n
f32 = lambda a: round(record.f32(E, a), 5)
name = lambda s: record.std_str(E, s + 0x134)
lvl = [-1]
events = []; prev = set(); cur = set()
def ev(kind, *a):
    sig = (kind,) + tuple(str(x) for x in a)
    cur.add(sig)
    if sig in prev: return
    events.append([g.frame, lvl[0], kind] + list(a))
def caller():
    return demangle_short(where(E.uc.reg_read(emu.LR)))
def H(sym, fn):
    a = E.sym[sym] if isinstance(sym, str) else sym
    def h(uc, ad, s, _):
        try: fn()
        except Exception as ex: events.append([g.frame, lvl[0], "error", str(sym), str(ex)])
    E.uc.hook_add(UC_HOOK_CODE, h, begin=a, end=a)

menus = {}
def menu_ctor():
    this = E.arg(0); n = record.std_str(E, E.arg(3)); menus[this] = n; ev("menu", this, n, caller())
H("_ZN3imf12AbstractMenuC2ERKNS_16SystemComponentsERNS_13SpriteManagerERKSs", menu_ctor)
H("_ZN3imf12AbstractMenuC1ERKNS_16SystemComponentsERNS_13SpriteManagerERKSs", menu_ctor)
def anim():
    this = E.arg(0); sp = E.r32(this + 0x2c); ev("anim", this, E.arg(1), sp, name(sp), caller())
H("_ZN3imf14SwitchMenuItem14StartAnimationENS0_19SwitchAnimationEnumE", anim)
updated = []
H("_ZN3imf12AbstractMenu6UpdateERKNS_8GameTimeE", lambda: updated.append((E.arg(0), f32(E.arg(1)), E.uc.mem_read(E.arg(1) + 8, 1)[0])))
def node_ev(kind, argfn=None):
    def f():
        s = E.arg(0); ev(kind, s, name(s), argfn() if argfn else "", caller())
    return f
lab = lambda: record.std_str(E, E.arg(1))
G = 0x10000
for sym, kind, a in (("_ZN3imf6Sprite7PlayAllEv", "PlayAll", None), ("_ZN3imf6Sprite7StopAllEv", "StopAll", None),
                     ("_ZN3imf6Sprite8ResetAllEv", "ResetAll", None), ("_ZN3imf6Sprite15PlayAllChildrenEv", "PlayAllChildren", None),
                     ("_ZN3imf6Sprite11GotoAndStopERKSs", "GotoAndStop", lab),
                     (0x29c3c8 - G, "DoPlay", None), (0x29c3f8 - G, "DoGotoAndPlay", lambda: E.arg(1)),
                     (0x29d05c - G, "DoGotoAndPlayOnce", lab), (0x29d014 - G, "DoGotoAndStop", lab),
                     (0x29cca0 - G, "DoLastVisibleChildPlayOnce", None), (0x29ccd8 - G, "DoResetLastVisibleChildAnimationDone", None),
                     (0x29c39c - G, "DoSetVisible", lambda: E.arg(1) & 0xff)):
    H(sym, node_ev(kind, a))
E.uc.ctl_flush_tb()

def tree(s, depth=0):
    kids = record.vec(E, s + 0xE8)
    n = {"a": s, "name": name(s), "start": E.r32(s + 8), "end": E.r32(s + 0xC), "frame": E.r32(s + 0x70), "last": E.r32(s + 0x74),
         "time": f32(s + 0x64), "speed": f32(s + 0x84), "x": f32(s + 0x10), "y": f32(s + 0x14), "sx": f32(s + 0x20), "sy": f32(s + 0x24),
         "rgba": [f32(s + 0x2c + 4 * i) for i in range(4)],
         "flags": [E.uc.mem_read(s + o, 1)[0] for o in (0x5C, 0xE4, 0xE5, 0xE6)]}
    if depth < 12 and kids: n["kids"] = [tree(k, depth + 1) for k in kids]
    return n
drawn = []; on = [False]
H("_ZN3imf12AbstractMenu4DrawEv", lambda: on[0] and drawn.append(E.arg(0)))
E.uc.ctl_flush_tb()

out = emu.ROOT / "build/oracle/menus"; out.mkdir(parents=True, exist_ok=True)
t0 = time.time()
def step():
    global prev, cur
    updated.clear(); cur = set()
    g.step()
    ev("update", sorted((menus.get(m, hex(m)), m, dt, p) for m, dt, p in updated))
    prev = cur
while not g.menus or g.frame < 300: step()
g.start_level(level); g.sim = None
while g.state != 4 or not g.sim: step()
f = 0
while f <= to:
    lvl[0] = f
    for kind, pts in touches.get(f, []): g.touch(kind, *pts)
    step()
    if f in want:
        on[0] = True; drawn.clear()
        E.call("_ZN3imf6System4DrawEv"); on[0] = False
        info = {"frame": f, "boot": g.frame, "menus": [{"menu": m, "name": menus.get(m, ""), "root": tree(E.r32(m + 0x48)),
                                                        "drawn": E.r32(m + 0x64)} for m in drawn]}
        (out / f"{level}_{f}.json").write_text(json.dumps(info))
        print(f"frame {f}: {len(drawn)} menus ({time.time() - t0:.0f} s)", flush=True)
    f += 1
with open(out / f"{level}.events.jsonl", "w") as fh:
    for r in events: fh.write(json.dumps(r) + "\n")
print(f"{len(events)} events ({time.time() - t0:.0f} s)")
