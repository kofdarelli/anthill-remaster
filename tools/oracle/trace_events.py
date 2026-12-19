"""Trace every creep of a level in the oracle at once: machine inputs, CreepSimulator / Simulator calls with a creep
argument, projectiles, hits, kills and every random draw with its caller, per frame. Used to port the remaining AI
machines (the machine graphs are built in code that Ghidra cannot decompile, so their transitions are read from here).

    .venv/Scripts/python -B tools/oracle/trace_events.py level4 3000 build/oracle/level4.events.jsonl [--from 1200] [--ids 12,15]

One JSON line per frame label L (the update that recording row L follows, as tools/oracle/trace_creep.py):
  {"f": L, "ev": [[creep id or -1, what, detail], ...], "rng": [z, w]}
`what` is "in" (BehaviorMachine::Input: detail the event; nested machines are named by the creep that owns them when
known), "fn" (a CreepSimulator / Simulator function called with a creep in r1..r3), or "rand" (detail: draw kind and
caller). With --ids only those creeps' entries are kept (random draws are always kept).
"""
import bisect, json, sys
sys.path.insert(0, __import__("os").path.dirname(__file__))
import boot, emu
from unicorn import UC_HOOK_CODE
from unicorn.arm_const import UC_ARM_REG_LR

level, frames, out = sys.argv[1], int(sys.argv[2]), sys.argv[3]
start = int(sys.argv[sys.argv.index("--from") + 1]) if "--from" in sys.argv else 0
only = {int(x) for x in sys.argv[sys.argv.index("--ids") + 1].split(",")} if "--ids" in sys.argv else None
g = boot.Game(); E = g.E
while not g.menus or g.frame < 300:
    g.step()
_fn = sorted((a, n) for n, a in E.sym.items() if E.fsize.get(n, 0) > 0)
_fa = [a for a, _ in _fn]


def name_of(addr):
    i = bisect.bisect_right(_fa, addr) - 1
    return _fn[i][1] if i >= 0 else hex(addr)


def short(n):
    for p in ("_ZN3imf14CreepSimulator", "_ZN3imf9Simulator", "_ZN3imf10PathFinder", "_ZN3imf10Randomizer"):
        if n.startswith(p):
            n = n[len(p):]
            break
    i = 0
    while i < len(n) and n[i].isdigit(): i += 1
    k = int(n[:i]) if i else 0
    return n[i:i + k] if k else n


base = [0]; on = [False]; cur = []; creeps = {}; machines = {}
def label(): return g.frame - base[0]


def keep(cid): return only is None or cid in only


def fhook(n):
    def f(uc, ad, s, _):
        if not on[0]: return
        for r in (1, 2, 3):
            v = uc.reg_read(emu.REGS[r])
            if v in creeps:
                if keep(creeps[v]): cur.append([creeps[v], "fn", short(n)])
                return
        if "Projectile" in n or "DamageSplash" in n or "KillTarget" in n or "HitTarget" in n or "CreateCreep" in n:
            cur.append([-1, "fn", short(n)])
    return f


def rhook(n):
    def f(uc, ad, s, _):
        if on[0]: cur.append([-1, "rand", n + " " + short(name_of(uc.reg_read(UC_ARM_REG_LR)))])
    return f


def ihook(uc, ad, s_, _):
    if not on[0]: return
    m = uc.reg_read(emu.REGS[0]); sp = E.r32(uc.reg_read(emu.REGS[1]))
    ev = bytes(E.uc.mem_read(sp, 40)).split(b"\0")[0].decode("latin1")
    cid = machines.get(m, -1)
    if cid == -1:                       # find the creep that holds this machine (its own or a nested one)
        for c, i in creeps.items():
            raw = bytes(E.uc.mem_read(c, 0x194))
            if m.to_bytes(4, "little") in raw:
                cid = machines[m] = i
                break
    if cid == -1 or keep(cid): cur.append([cid, "in", ev if cid != -1 else f"{ev} @{m:#x}"])


names = [s for s in E.sym if s.startswith("_ZN3imf14CreepSimulator") or s.startswith("_ZN3imf10PathFinder")
         or (s.startswith("_ZN3imf9Simulator") and any(k in s for k in ("Creep", "Projectile", "Target", "Splash", "Attack",
                                                                           "Aim", "Group", "Airstrike", "Resource", "Hive")))]
for n in names:
    if E.fsize.get(n, 0) > 0:
        a = E.sym[n]; E.uc.hook_add(UC_HOOK_CODE, fhook(n), begin=a, end=a)
for n in ("_ZN3imf10Randomizer6NextFpEv", "_ZN3imf10Randomizer6NextFpEf", "_ZN3imf10Randomizer6NextFpEff",
          "_ZN3imf10Randomizer4NextEii", "_ZN3imf10Randomizer4NextEi"):
    a = E.sym[n]; E.uc.hook_add(UC_HOOK_CODE, rhook(n[18:]), begin=a, end=a)
a = E.sym["_ZN3imf15BehaviorMachine5InputERKSs"]; E.uc.hook_add(UC_HOOK_CODE, ihook, begin=a, end=a)
E.uc.ctl_flush_tb()
base[0] = g.frame + 15
g.start_level(level)
rng = E.r32(E.sym["_ZN3imf9MathTools11pRandomizerE"])
with open(out, "w") as fo:
    while label() < frames:
        on[0] = label() >= start - 1
        g.step()
        if g.sim:
            # rebuilt every frame: creeps are pooled objects, a new creep may take a dead one's (or the menu world's) memory
            S = g.sim; b, e = E.r32(S + 0x4c), E.r32(S + 0x50)
            now = {E.r32(p): E.r32(E.r32(p) + 0x10) for p in range(b, e, 4)}
            if now != creeps:
                creeps.clear(); creeps.update(now); machines.clear()
                for c, cid in now.items():
                    machines[E.r32(c + 0x58)] = cid  # nested machines are found by the events they get
        if on[0] and cur:
            fo.write(json.dumps({"f": label() - 1, "ev": cur, "rng": [E.r32(rng + 8), E.r32(rng + 4)]}, separators=(",", ":")) + "\n")
        cur.clear()
print("done", label())
