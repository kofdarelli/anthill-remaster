"""Trace one creep of a level in the oracle: the events its behaviour machine gets, which CreepSimulator / PathFinder / Simulator creep functions
run for it on each frame, the random draws made on that frame (with the caller), and its raw 0x140-byte
state and the shared randomizer's (z, w) after every frame.

    .venv/Scripts/python -B tools/oracle/trace_creep.py level11 19 1500 build/oracle/level11.creep19.json

Frame labels are level frames minus one (label L = the update that recording row L follows); see
docs/PORT.md. Used to port the creep AI one instruction function at a time.
"""
import sys, json
sys.path.insert(0, __import__("os").path.dirname(__file__))
import boot, emu
from unicorn import UC_HOOK_CODE
from unicorn.arm_const import UC_ARM_REG_LR

level, cid, frames, out = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
g = boot.Game(); E = g.E
while not g.menus or g.frame < 300:
    g.step()
base = [None]
calls = []; target = [None]
import bisect
_fn = sorted((a, n) for n, a in E.sym.items() if E.fsize.get(n, 0) > 0)
_fa = [a for a, _ in _fn]
def name_of(addr):
    i = bisect.bisect_right(_fa, addr) - 1
    return _fn[i][1] if i >= 0 else hex(addr)
def label():
    return g.frame - base[0]
def hook(n):
    def f(uc, ad, s, _):
        if target[0] is None:
            return
        for r in (1, 2, 3):
            if uc.reg_read(emu.REGS[r]) == target[0]:
                calls.append([label(), n]); return
    return f
rng = [None]
def rhook(n):
    def f(uc, ad, s, _):
        if rng[0] is None and n == "r6NextFpEv":
            rng[0] = uc.reg_read(emu.REGS[0])
        if target[0] is not None:
            lr = uc.reg_read(UC_ARM_REG_LR)
            calls.append([label(), "rand " + n, name_of(lr)])
    return f
names = [s for s in E.sym if s.startswith("_ZN3imf14CreepSimulator") or s.startswith("_ZN3imf10PathFinder")
         or (s.startswith("_ZN3imf9Simulator") and "Creep" in s)]
for n in names:
    if E.fsize.get(n, 0) > 0:
        a = E.sym[n]; E.uc.hook_add(UC_HOOK_CODE, hook(n), begin=a, end=a)
for n in ("_ZN3imf10Randomizer6NextFpEv", "_ZN3imf10Randomizer6NextFpEf", "_ZN3imf10Randomizer6NextFpEff",
          "_ZN3imf10Randomizer4NextEii", "_ZN3imf10Randomizer4NextEi"):
    a = E.sym[n]; E.uc.hook_add(UC_HOOK_CODE, rhook(n[18:]), begin=a, end=a)
def ihook(uc, ad, s_, _):
    if target[0] is not None and uc.reg_read(emu.REGS[0]) == E.r32(target[0] + 0x58):
        sp = E.r32(uc.reg_read(emu.REGS[1]))
        calls.append([label(), "input " + bytes(E.uc.mem_read(sp, 32)).split(b"\0")[0].decode("latin1")])
a = E.sym["_ZN3imf15BehaviorMachine5InputERKSs"]; E.uc.hook_add(UC_HOOK_CODE, ihook, begin=a, end=a)
E.uc.ctl_flush_tb()
base[0] = g.frame + 15  # matches the level-frame labels used for creep 9 (g.frame - 315 with the level started at 300)
g.start_level(level)
states = []
while label() < frames:
    g.step()
    if g.sim and target[0] is None:
        S = g.sim; b, e = E.r32(S + 0x4c), E.r32(S + 0x50)
        for p in range(b, e, 4):
            c = E.r32(p)
            if E.r32(c + 0x10) == cid:
                target[0] = c
    if target[0]:
        states.append([label(), bytes(E.uc.mem_read(target[0], 0x140)).hex(),
                       [E.r32(rng[0] + 8), E.r32(rng[0] + 4)] if rng[0] else None])
json.dump({"calls": calls, "states": states}, open(out, "w"))
print(len(calls), len(states))
