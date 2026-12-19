"""Dump the behaviour machine graphs as the original builds them (imf::CreepSimulator's constructor), from the calls it
makes: map_list_of / push_back (transition pairs, C strings), CreateState (state name), InsertMachine (a sub-machine
inserted as a state), CreateMachine (machine name, start state). Evidence B for every machine's states and events.

    .venv/Scripts/python -B tools/oracle/dump_machines.py > build/decompiled/machine_graphs.txt
"""
import sys
sys.path.insert(0, __import__("os").path.dirname(__file__))
import boot, emu
from unicorn import UC_HOOK_CODE
from unicorn.arm_const import UC_ARM_REG_LR

log = []
ctor = "_ZN3imf14CreepSimulatorC1ERNS_9SimulatorE"


def setup(E):
    rng = [(E.sym[c], E.sym[c] + E.fsize[c]) for c in (ctor, ctor.replace("C1E", "C2E")) if E.fsize.get(c, 0) > 0]

    def s(a):
        for p in (a, ):
            try:
                b = bytes(E.uc.mem_read(p, 64)).split(b"\0")[0]
                if b and all(32 <= c < 127 for c in b): return b.decode()
            except Exception: pass
        try:                                   # a std::string (pointer to the characters)
            c = E.r32(a); n = E.r32(c - 12)
            if 0 < n < 64: return bytes(E.uc.mem_read(c, n)).decode("latin1")
        except Exception: pass
        try:                                   # a pointer to a std::string
            return s2(E.r32(a))
        except Exception: return None

    def s2(a):
        c = E.r32(a); n = E.r32(c - 12)
        if 0 < n < 64: return bytes(E.uc.mem_read(c, n)).decode("latin1")
        return None

    def hook(n):
        def f(uc, ad, sz, _):
            lr = uc.reg_read(UC_ARM_REG_LR)
            if not any(lo <= lr < hi for lo, hi in rng): return
            args = [uc.reg_read(emu.REGS[i]) for i in range(4)]
            sp = uc.reg_read(emu.SP)
            args += [E.r32(sp + 4 * i) for i in range(2)]
            log.append((n, [f"r{i}={s(a)!r}" if s(a) and all(32 <= ord(ch) < 127 for ch in s(a)) else f"r{i}" for i, a in enumerate(args)]))
        return f

    for n in E.sym:
        if E.fsize.get(n, 0) <= 0: continue
        short = None
        if "map_list_of" in n: short = "map"
        elif "generic_list" in n and "push_back" in n: short = "push"
        elif "StateCreationData11CreateState" in n: short = "CreateState"
        elif "StateCreationData13CreateMachine" in n: short = "CreateMachine"
        elif "StateCreationData13InsertMachine" in n: short = "InsertMachine"
        elif "generic_list" in n and "clERK" in n: short = "op()"
        if short:
            a = E.sym[n]; E.uc.hook_add(UC_HOOK_CODE, hook(short), begin=a, end=a)


g = boot.Game(setup=setup)
while not log and g.frame < 2000:
    g.step()
seen = 0
for n, a in log:
    print(n, " ".join(a))
    if n == "CreateMachine":
        seen += 1
        if seen > 40: break
