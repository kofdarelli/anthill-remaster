"""Replay a play recording (play.py's <level>.play.jsonl) in the oracle, feeding the recorded touches on
the recorded frames, and log what the simulation does on every frame: the shared randomizer's (z, w)
after the frame, every random draw with the function that made it, and simulator-level events (trails
built, ants bought, creeps made and killed, score, tutorial steps and signals).

    .venv/Scripts/python.exe -B tools/oracle/replay_play.py level0 [frames] [--out build/oracle/level0.replay.jsonl]
        [--rec NAME]   (a recording made with play.py --out NAME: build/oracle/NAME.play.jsonl, written to
                        build/oracle/NAME.replay[_in].jsonl; no hooks of its script are replayed, so only a part
                        before an immortal hive or an owned upgrade makes a difference is faithful)

Each snapshot row of the recording is compared with the oracle's own snapshot on the same frame (the
oracle is deterministic, so they must be identical; a difference means the replay is not faithful).
Output: one line per frame {"f": frame, "rng": [z, w], "draws": [caller, ...], "ev": [[name, ...], ...],
"creeps": [...], "other": {...} (as record.py), "res": food, "score": score, "tut": tutorial step}.
Frame f is the frame number of play.py (0 = first in-game frame); the line describes the update that took
the game from f to f + 1, i.e. the state recorded in snapshot row f + 1.
"""
import bisect, json, os, struct, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import boot, emu, record
from unicorn import UC_HOOK_CODE
from unicorn.arm_const import UC_ARM_REG_LR, UC_ARM_REG_SP

level = sys.argv[1]
frames = int(sys.argv[2]) if len(sys.argv) > 2 and not sys.argv[2].startswith("--") else 10 ** 9
recname = sys.argv[sys.argv.index("--rec") + 1] if "--rec" in sys.argv else level
out = Path(sys.argv[sys.argv.index("--out") + 1]) if "--out" in sys.argv else emu.ROOT / f"build/oracle/{recname}.replay.jsonl"
rec = [json.loads(l) for l in open(emu.ROOT / f"build/oracle/{recname}.play.jsonl")]
touches, snaps = {}, {}
for r in rec:
    if "touch" in r: touches.setdefault(r["frame"], []).append((r["touch"], [tuple(p) for p in r["points"]]))
    else: snaps[r["frame"]] = r
last = max(snaps)

g = boot.Game(); E = g.E
_fn = sorted((a, n) for n, a in E.sym.items() if E.fsize.get(n, 0) > 0); _fa = [a for a, _ in _fn]
def name_of(addr):
    i = bisect.bisect_right(_fa, addr) - 1
    return _fn[i][1] if i >= 0 else hex(addr)
def f32(a): return struct.unpack("<f", struct.pack("<I", E.r32(a)))[0]
def fv(a): return [f32(a), f32(a + 4)]
def sstr(p): return record.std_str(E, p)
def vec8(a):
    b, e = E.r32(a), E.r32(a + 4)
    return [fv(p) for p in range(b, e, 8)] if 0 <= e - b < 1 << 16 else []

def vec16(a):
    b, e = E.r32(a), E.r32(a + 4)
    return [[f32(p), f32(p + 4), f32(p + 8), f32(p + 12)] for p in range(b, e, 16)] if 0 <= e - b < 1 << 18 else []
seen_trails = set()

def def_name(d):   # record.def_name without its address cache (an event hook must not fill that cache)
    return next((s for s in (sstr(d + o) for o in range(0, 0x20, 4)) if s and s.isidentifier()), f"def@{d:#x}")

cur = {"draws": [], "ev": []}; rng = [None]
def rhook(n):
    def f(uc, ad, s, _):
        if rng[0] is None: rng[0] = uc.reg_read(emu.REGS[0])
        cur["draws"].append(name_of(uc.reg_read(UC_ARM_REG_LR)))
    return f
for n in ("_ZN3imf10Randomizer6NextFpEv", "_ZN3imf10Randomizer6NextFpEf", "_ZN3imf10Randomizer6NextFpEff",
          "_ZN3imf10Randomizer4NextEii", "_ZN3imf10Randomizer4NextEi"):
    a = E.sym[n]; E.uc.hook_add(UC_HOOK_CODE, rhook(n), begin=a, end=a)

R = lambda i: E.uc.reg_read(emu.REGS[i])
def bt_len(bt):
    if not bt: return None
    b, e = E.r32(bt + 0x64), E.r32(bt + 0x68)
    return E.rf(b + ((e - b) & ~0xf) - 0xc) if e != b else -1.0
EVENTS = {
    "_ZN3imf14TrailSimulator14ConstructTrailERKSs": lambda: ["ConstructTrail", sstr(R(1)), E.r32(E.r32(R(0) + 4) + 0x80), vec8(E.r32(R(0) + 4) + 0x94)],
    "_ZN3imf14TrailSimulator15TrailMenuResultERKSs": lambda: ["TrailMenuResult", sstr(R(1))],
    "_ZN3imf14TrailSimulator10StartTrailERKNS_9fpVector2Ejf": lambda: ["StartTrail", fv(R(1)), R(2)],
    "_ZN3imf14TrailSimulator16CancelCreepTrailEPNS_10CreepTrailE": lambda: ["CancelCreepTrail", E.r32(R(1) + 0x10)],
    # with the build trail's drawn length (its last point's +4; -1 = no points): a drawn one retracts first
    "_ZN3imf14TrailSimulator16CancelBuildTrailEv": lambda: ["CancelBuildTrail", bt_len(E.r32(R(0) + 4))],
    "_ZN3imf14TrailSimulator11SelectTrailERKNS_9fpVector2EPNS_10CreepTrailE": lambda: ["SelectTrail", fv(R(1)), E.r32(R(2) + 0x10) if R(2) else 0],
    "_ZN3imf14TrailSimulator18ClearSelectedTrailEv": lambda: ["ClearSelectedTrail"],
    "_ZN3imf9Simulator9TryBuyAntERKSs": lambda: ["TryBuyAnt", sstr(R(1))],
    "_ZN3imf9Simulator11CreateCreepERKNS_15CreepDefinitionERKNS_9fpVector2ERKSs": lambda: ["CreateCreep", def_name(R(1)), fv(R(2)), sstr(R(3))],
    "_ZN3imf9Simulator10KillTargetERNS_18CreepAttackProfileERNS_10GameObjectE": lambda: ["KillTarget", E.r32(R(2) + 0x10)],
    "_ZN3imf9Simulator14CreateResourceERKNS_18ResourceDefinitionERKNS_9fpVector2EfRKSs": lambda: ["CreateResource", fv(R(2))],
    "_ZN3imf9Simulator8AddScoreENS_6Player13ScoreTypeEnumEiRKNS_9fpVector2Eb": lambda: ["AddScore", R(1), emu.s32(R(2))],
    "_ZN3imf9Simulator16CreateProjectileENS_20ProjectileDefinition14ProjectileTypeERKNS_18CreepAttackProfileERKNS_10Projectile20ProjectileAttackDataERKNS_9fpVector2Ef": lambda: ["CreateProjectile", R(1)],
    "_ZN3imf9Simulator11AttachCreepERNS_5CreepERNS_8ResourceE": lambda: ["AttachCreep", E.r32(R(1) + 0x10), E.r32(R(2) + 0x10)],
    "_ZN3imf4Hive13RegisterTrailERKSsj": lambda: ["RegisterTrail", sstr(R(1)), R(2)],
    "_ZN3imf4Hive15UnregisterTrailERKSsj": lambda: ["UnregisterTrail", sstr(R(1)), R(2)],
    "_ZN3imf14TutorialSystem6SignalERKSs": lambda: ["Signal", sstr(R(1))],
    "_ZN3imf14TutorialSystem8NewStateEv": lambda: ["NewState"],
}
def entity_hook(uc, ad, s_, _):
    # every Entity takes the next id (Entity::Entity); log what kind and which constructor made it
    cur["ev"].append(["Entity", uc.reg_read(emu.REGS[1]), name_of(uc.reg_read(UC_ARM_REG_LR))])
for n in ("_ZN3imf6EntityC1ENS0_14EntityTypeEnumE", "_ZN3imf6EntityC2ENS0_14EntityTypeEnumE"):
    if n in E.sym: E.uc.hook_add(UC_HOOK_CODE, entity_hook, begin=E.sym[n], end=E.sym[n])

def iface_hook(uc, ad, s_, _):
    # Interfaces (trail menu buttons, the selected-trail marker, ...) take entity ids too: log who makes them
    cur["ev"].append(["Interface", uc.reg_read(emu.REGS[1]), name_of(uc.reg_read(UC_ARM_REG_LR))])
for n in ("_ZN3imf9InterfaceC1ENS0_13InterfaceTypeERKSs", "_ZN3imf9InterfaceC2ENS0_13InterfaceTypeERKSs"):
    if n in E.sym: E.uc.hook_add(UC_HOOK_CODE, iface_hook, begin=E.sym[n], end=E.sym[n])

# --trace 16,17: for these creep ids, log every CreepSimulator / Simulator creep function run for them, the
# events their behaviour machine gets, and their raw 0x1a0 bytes after each frame (row "trace")
trace_ids = set(int(x) for x in sys.argv[sys.argv.index("--trace") + 1].split(",")) if "--trace" in sys.argv else set()
def creep_id_of(p):
    try: return E.r32(p + 0x10) if E.r32(p) == creep_vt[0] else None
    except Exception: return None
creep_vt = [None]
def thook(n):
    short = n.replace("_ZN3imf14CreepSimulator", "CS:").replace("_ZN3imf9Simulator", "S:")[:60]
    def f(uc, ad, s_, _):
        if creep_vt[0] is None: return
        for r in (1, 2, 3):
            cid = creep_id_of(uc.reg_read(emu.REGS[r]))
            if cid in trace_ids:
                cur["ev"].append(["T", cid, short]); return
    return f
def tihook(uc, ad, s_, _):
    m = uc.reg_read(emu.REGS[0])
    for c in trace_ptrs.values():
        if m == E.r32(c + 0x58):
            sp = E.r32(uc.reg_read(emu.REGS[1]))
            cur["ev"].append(["T", E.r32(c + 0x10), "input " + bytes(E.uc.mem_read(sp, 32)).split(b"\0")[0].decode("latin1")])
trace_ptrs = {}
if trace_ids:
    for n in E.sym:
        if (n.startswith("_ZN3imf14CreepSimulator") or (n.startswith("_ZN3imf9Simulator") and ("Creep" in n or "Target" in n or "Attach" in n))) and E.fsize.get(n, 0) > 0:
            E.uc.hook_add(UC_HOOK_CODE, thook(n), begin=E.sym[n], end=E.sym[n])
    a = E.sym["_ZN3imf15BehaviorMachine5InputERKSs"]; E.uc.hook_add(UC_HOOK_CODE, tihook, begin=a, end=a)

# --input: what the input layer hands the simulation, for porting it: the camera's first 0x80 bytes after each
# frame ("cam", floats), the GameInput TrailSimulator::Input gets ("gi", hex of 0xa0 bytes, when it changes),
# and the trail drawing calls with their points
inputs_on = "--input" in sys.argv
if inputs_on:
    EVENTS.update({
        "_ZN3imf14TrailSimulator16ActiveTrailInputERKNS_9fpVector2E": lambda: ["ActiveTrailInput", fv(R(1))],
        "_ZN3imf10BuildTrail8AddPointERKNS_9fpVector2E": lambda: ["AddPoint", fv(R(1))],
        "_ZN3imf14TrailSimulator19AddSubdividedPointsERNS_10BuildTrailERKNS_9fpVector2E": lambda: ["AddSubdividedPoints", fv(R(2))],
        "_ZN3imf10BuildTrail11ReleaseDrawEv": lambda: ["ReleaseDraw"],
        "_ZN3imf10BuildTrail10ResumeDrawEv": lambda: ["ResumeDraw"],
        "_ZN3imf10BuildTrail11RemovePointEv": lambda: ["RemovePoint"],
        "_ZN3imf14TrailSimulator12ReleaseTrailEv": lambda: ["ReleaseTrail"],
        next(n for n in E.sym if "9Simulator15CreateTrailMenu" in n): lambda: ["CreateTrailMenu", fv(R(1))],
        "_ZN3imf6Camera14SetFocusTargetERKNS_9fpVector2Ef": lambda: ["SetFocusTarget", fv(R(1)), emu.i2f(R(2))],
        "_ZN3imf14TrailSimulator29DisplaySelectedTrailInterfaceEv": lambda: ["DisplaySelectedTrailInterface"],
    })
    last_gi = [None]
    def gi_hook(uc, ad, s_, _):
        cur["gi"] = bytes(E.uc.mem_read(uc.reg_read(emu.REGS[1]), 0xa0)).hex()
    a = E.sym["_ZN3imf14TrailSimulator5InputERKNS_9GameInputE"]; E.uc.hook_add(UC_HOOK_CODE, gi_hook, begin=a, end=a)

# --ui: the buttons the input reaches (for porting their hit areas): each Button::Input (trail menu buttons, the
# selected trail's delete button; CustomGameInput, world points) and ButtonMenuItem::Input (toolbar, tutorial
# menu; GameInput, screen points) while a finger is down, lifts or taps: ["UI", kind, object, name, input bytes,
# the object's first 0x80 bytes, its polygon (Button: the one at +0x54; floats +0x00..+0x14 and the points)]
if "--ui" in sys.argv:
    def ui_hook(kind):
        def f(uc, ad, s_, _):
            this, inp = R(0), R(1)
            ib = bytes(E.uc.mem_read(inp, 0xa0 if kind == "Item" else 0x30))
            active = (ib[0] or ib[0x24] or ib[0xc] or ib[0x18]) if kind == "Button" else (ib[0x84] or ib[0x90] or ib[0x10])
            if not active: return
            nm = next((x for x in (sstr(this + o) for o in range(0x20, 0x80, 4)) if x and x.replace("_", "").isalnum()), "")
            ev = ["UI", kind, this, nm, ib.hex(), bytes(E.uc.mem_read(this, 0x80)).hex()]
            for po in ((E.r32(this + 0x54),) if kind == "Button" else (this + 0x34, E.r32(this + 0x34))):
                try: ev.append([[f32(po + o) for o in range(0, 0x14, 4)], vec8(po + 0x14)])
                except Exception: ev.append(None)
            cur["ev"].append(ev)
        return f
    for n, k in (("_ZN3imf6Button5InputERKNS_15CustomGameInputE", "Button"), ("_ZN3imf14ButtonMenuItem5InputERKNS_9GameInputE", "Item")):
        E.uc.hook_add(UC_HOOK_CODE, ui_hook(k), begin=E.sym[n], end=E.sym[n])
    # TutorialMenu::Input: its animation (0 = shown, takes input) and the label background area it tests a tap
    # (sp + 0x10) or a finger down (sp) against, read right after GetLabelBackgroundArea returns
    ti = E.sym["_ZN3imf12TutorialMenu5InputERKNS_9GameInputE"]
    sp_ = lambda: E.uc.reg_read(UC_ARM_REG_SP)
    for off, kind, so in ((0x18, "anim", None), (0x68, "tap", 0x10), (0xec, "down", 0)):
        E.uc.hook_add(UC_HOOK_CODE, (lambda kind, so: lambda uc, ad, s_, _: cur["ev"].append(
            ["TutMenu", kind, R(0)] if so is None else ["TutMenu", kind, [f32(sp_() + so + o) for o in (0, 4, 8, 12)]]))(kind, so),
            begin=ti + off, end=ti + off)
    EVENTS.update({
        "_ZN3imf14TrailSimulator15TrailMenuResultERKSs": lambda: ["TrailMenuResult", sstr(R(1))],
        "_ZN3imf7Toolbar8OnBuyAntERKNS_20ButtonActivationDataE": lambda: ["OnBuyAnt"],
        "_ZN3imf14TutorialSystem13OnNextPressedEv": lambda: ["OnNextPressed"],
    })

def ehook(fn):
    def f(uc, ad, s, _):
        try: cur["ev"].append(fn())
        except Exception as ex: cur["ev"].append(["error", str(ex)])
    return f
for n, fn in EVENTS.items():
    E.uc.hook_add(UC_HOOK_CODE, ehook(fn), begin=E.sym[n], end=E.sym[n])
E.uc.ctl_flush_tb()

# ANTHILL_OWNED (as scripts/gameplay.py): the upgrades the profile owns, SessionSystem::HasUpgrade yes for these only
if os.environ.get("ANTHILL_OWNED"):
    _owned = set(os.environ["ANTHILL_OWNED"].split(","))
    E.replace("_ZNK3imf13SessionSystem10HasUpgradeERKSs", lambda e: 1 if record.std_str(e, e.arg(1)) in _owned else 0)

# start the level exactly as play.py's Bot.start does
while not g.menus or g.frame < 300: g.step()
g.start_level(level); g.sim = None
while g.state != 4 or not g.sim: g.step()
cur["draws"].clear(); cur["ev"].clear()
tut_sys = [None]
a = E.sym["_ZN3imf14TutorialSystem6UpdateERKNS_8GameTimeE"]
E.uc.hook_add(UC_HOOK_CODE, lambda uc, ad, s, _: tut_sys.__setitem__(0, uc.reg_read(emu.REGS[0])), begin=a, end=a); E.uc.ctl_flush_tb()

tut_off = [-1]
def tut_state():
    # TutorialSystem internals for the port's tutorial: +0x8c the step's clock, +0x90 the typed-character clock,
    # +0x98/+0x9c characters shown/total, +0x40 the step's flags still waiting [name, start, +8, type]
    t = tut_sys[0]
    if not t: return None
    pend = [[record.std_str(E, a), E.rf(a + 4), E.rf(a + 8), E.r32(a + 0xc)] for a in range(E.r32(t + 0x40), E.r32(t + 0x44), 0x28)]
    return [E.rf(t + 0x8c), E.rf(t + 0x90), emu.s32(E.r32(t + 0x98)), emu.s32(E.r32(t + 0x9c)), pend]
def tut_flags():
    # TutorialSystem+0x4c: the active flags, a vector of shared_ptr<FlagWrapper> (8 bytes each); the wrapper holds a
    # float at +0 and the definition's Flag from +4 (its name string first)
    if not tut_sys[0]: return []
    b, e = E.r32(tut_sys[0] + 0x4c), E.r32(tut_sys[0] + 0x50)
    return [[record.std_str(E, E.r32(a) + 4), E.rf(E.r32(a))] for a in range(b, e, 8)]
bad = 0; f = 0; outf = open(out, "w")
def check(frame):
    global bad
    want = snaps.get(frame)
    if not want: return
    creeps, other = record.snapshot(E, g.sim)
    if creeps != want["creeps"] or other != want["other"]:
        bad += 1
        if bad <= 3:
            print(f"frame {frame}: the replay differs from the recording", flush=True)
            print("  oracle ", json.dumps([creeps, other])[:1500]); print("  recording", json.dumps([want["creeps"], want["other"]])[:1500])
check(0)
while f < min(frames, last):
    for kind, pts in touches.get(f, []):
        cur["ev"].append(["touch", kind, pts]); g.touch(kind, *pts)
    g.step()
    if tut_sys[0] and tut_off[0] < 0:   # the step name's std::string in TutorialSystem, found as play.py does
        tut_off[0] = next((o for o in range(0, 0x100, 4) if record.std_str(E, tut_sys[0] + o)), -1)
    for t in record.vec(E, g.sim + 0xa0):                # CreepTrails: dump each new one once, for the port's trail tests
        tid = E.r32(t + 0x10)
        if tid not in seen_trails:
            seen_trails.add(tid)
            cur["ev"].append(["TrailDump", tid, {"raw": bytes(E.uc.mem_read(t, 0xd8)).hex(), "input": vec8(t + 0x40),
                "control": vec8(t + 0x4c), "table": vec16(t + 0x64), "side": vec8(t + 0x94)}])
    if trace_ids:
        b_, e_ = E.r32(g.sim + 0x4c), E.r32(g.sim + 0x50)
        for p in range(b_, e_, 4):
            c = E.r32(p); cid = E.r32(c + 0x10)
            if creep_vt[0] is None: creep_vt[0] = E.r32(c)
            if cid in trace_ids: trace_ptrs[cid] = c
        for cid, c in list(trace_ptrs.items()):
            if E.r32(c + 0x10) != cid: del trace_ptrs[cid]; continue
            cur["ev"].append(["TS", cid, bytes(E.uc.mem_read(c, 0x1a0)).hex()])
    creeps, other = record.snapshot(E, g.sim)
    player = E.r32(g.sim + 0x18)
    row = {"f": f, "rng": [E.r32(rng[0] + 8), E.r32(rng[0] + 4)] if rng[0] else None, "draws": cur["draws"][:], "ev": cur["ev"][:],
           "creeps": creeps, "other": other, "res": emu.s32(E.r32(player)),
           "score": emu.s32(E.call("_ZNK3imf6Player13GetTotalScoreEv", player)[0]),
           "tut": record.std_str(E, tut_sys[0] + tut_off[0]) if tut_sys[0] and tut_off[0] >= 0 else "",
           "flags": tut_flags(), "tsys": tut_state(),
           # TrailSimulator (Simulator+0x30): +4 the build trail, +8 the selected trail (entity ids, 0 = none)
           "trs": [E.r32(E.r32(E.r32(g.sim + 0x30) + o) + 0x10) if E.r32(E.r32(g.sim + 0x30) + o) else 0 for o in (4, 8)]}
    if inputs_on:
        cam = E.r32(g.world + 0x5c)
        row["cam"] = [E.rf(cam + o) for o in range(0, 0x80, 4)]
        gi = cur.pop("gi", None)
        if gi is not None and gi != last_gi[0]:
            row["gi"] = gi; last_gi[0] = gi
    if f == 0:
        # CellSystem (Simulator+0x28): +4/+8 cell size, +0xc/+0x10 columns/rows, +0x14/+0x18 origin, +0x24 the
        # padding added to query radii
        cs = E.r32(g.sim + 0x28)
        row["cells"] = [E.rf(cs + 4), E.rf(cs + 8), E.r32(cs + 0xc), E.r32(cs + 0x10), E.rf(cs + 0x14), E.rf(cs + 0x18), E.rf(cs + 0x24)]
    outf.write(json.dumps(row, separators=(",", ":")) + "\n")
    cur["draws"].clear(); cur["ev"].clear()
    f += 1
    check(f)
outf.close()
print(json.dumps({"frames": f, "snapshots_differing": bad, "out": str(out)}))
