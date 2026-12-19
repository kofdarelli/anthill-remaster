"""Dump the behaviour machine graphs as the original builds them (imf::CreepSimulator's constructor). Hooks the calls it
makes: generic_list -> unordered_map<string, string> conversions (a state's transitions: input -> next state, read
from the list's deque), StateCreationData::CreateState (an instruction state), InsertMachine (a sub-machine as a
state), CreateMachine (machine name, start state, its states so far). Evidence B for every machine's graph.

    .venv/Scripts/python -B tools/oracle/dump_machines.py      # writes data/machines.json, prints a listing
"""
import json, sys
sys.path.insert(0, __import__("os").path.dirname(__file__))
import boot, emu
from unicorn import UC_HOOK_CODE
from unicorn.arm_const import UC_ARM_REG_LR

ctor = "_ZN3imf14CreepSimulatorC1ERNS_9SimulatorE"
log = []


def setup(E):
    def cstr(a):
        b = bytes(E.uc.mem_read(a, 64)).split(b"\0")[0]
        return b.decode("latin1")

    def stdstr(p):
        c = E.r32(p); n = E.r32(c - 12)
        return bytes(E.uc.mem_read(c, n)).decode("latin1")

    def deque_pairs(this, value_is_std):
        out = []
        cur, first, last, node = (E.r32(this + 8 + 4 * i) for i in range(4))
        fcur, _, _, fnode = (E.r32(this + 0x18 + 4 * i) for i in range(4))
        while True:
            end = fcur if node == fnode else last
            for p in range(cur, end, 8):
                out.append([cstr(E.r32(p)), stdstr(p + 4) if value_is_std else cstr(E.r32(p + 4))])
            if node == fnode: break
            node += 4; first = E.r32(node); cur = first; last = first + 512
        return out

    names = {
        "_ZNK5boost13assign_detail12generic_listISt4pairIPKcS4_EEcvT_INS_13unordered_mapISsSsNS_4hashISsEESt8equal_toISsESaIS2_IKSsSsEEEEEEv": ("conv", False),
        "_ZNK5boost13assign_detail12generic_listISt4pairIPKcSsEEcvT_INS_13unordered_mapISsSsNS_4hashISsEESt8equal_toISsESaIS2_IKSsSsEEEEEEv": ("conv", True)}
    for n in E.sym:
        if "StateCreationData11CreateState" in n: names[n] = ("state", None)
        elif "StateCreationData13CreateMachine" in n: names[n] = ("machine", None)
        elif "StateCreationData13InsertMachine" in n: names[n] = ("insert", None)

    def hook(kind, std):
        def f(uc, ad, sz, _):
            r = [uc.reg_read(emu.REGS[i]) for i in range(4)]
            if kind == "conv": log.append(["conv", deque_pairs(r[1], std)])
            elif kind == "state": log.append(["state", stdstr(r[1])])
            elif kind == "insert": log.append(["insert", stdstr(E.r32(r[1]))])   # shared_ptr -> StateCreationData (name first)
            elif kind == "machine": log.append(["machine", stdstr(r[1]), stdstr(r[2])])
        return f

    for n, (k, std) in names.items():
        if E.fsize.get(n, 0) > 0:
            a = E.sym[n]; E.uc.hook_add(UC_HOOK_CODE, hook(k, std), begin=a, end=a)
    lo = E.sym[ctor]; hi = lo + E.fsize[ctor]
    def start(uc, ad, sz, _): log.append(["ctor"])
    E.uc.hook_add(UC_HOOK_CODE, start, begin=lo, end=lo)


g = boot.Game(setup=setup)
while not any(e[0] == "ctor" for e in log) and g.frame < 3000:
    g.step()
# the first constructor run: from its "ctor" marker to the last machine (HiveSpawner)
i = next(k for k, e in enumerate(log) if e[0] == "ctor")
seq = []
for e in log[i + 1:]:
    seq.append(e)
    if e[0] == "machine" and e[1] == "HiveSpawner": break
machines = {}; pending = []; trans = None
for e in seq:
    if e[0] == "conv": trans = e[1]
    elif e[0] in ("state", "insert"):
        pending.append({"name": e[1], "kind": "instruction" if e[0] == "state" else "machine", "transitions": trans or []})
        trans = None
    elif e[0] == "machine":
        machines[e[1]] = {"start": e[2], "states": pending}; pending = []
for n, m in machines.items():
    print(f"{n} (start {m['start']})")
    for s in m["states"]:
        print(f"  {s['name']}{' [machine]' if s['kind'] == 'machine' else ''}: " + ", ".join(f"{a} -> {b}" for a, b in s["transitions"]))
out = emu.ROOT / "data/machines.json"
out.write_text(json.dumps({"source": "imf::CreepSimulator::CreepSimulator, hooked in the oracle (tools/oracle/dump_machines.py)",
                           "machines": machines}, indent=1) + "\n", encoding="utf-8")
