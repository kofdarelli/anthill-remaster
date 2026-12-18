"""List what imf::CreepSimulator's constructor does, in order: the strings it builds, the member functions it
takes the address of, and the functions it calls. That constructor is where the 19 AI machines (HiveHunter,
Worker, ...) are assembled from named states, so this listing is the machine table in the original's own
order. Ghidra could not decompile it (67 kB), hence this small linear pass over the machine code.

  .venv/Scripts/python.exe -B tools/machines.py [symbol] > build/decompiled/machines.txt
"""
import re, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent / "oracle")); import emu
from capstone import Cs, CS_ARCH_ARM, CS_MODE_ARM

E = emu.Emu()
sys.path.insert(0, str(Path(__file__).parent)); import disasm  # noqa: E402  (reuses its Emu for PLT names)
disasm.E = E


def cstr(a):
    try:
        b = bytes(E.uc.mem_read(a, 80)).split(b"\0")[0]
        return b.decode("ascii") if b and all(32 <= c < 127 for c in b) else None
    except Exception: return None


def main():
    name = sys.argv[1] if len(sys.argv) > 1 else "_ZN3imf14CreepSimulatorC1ERNS_9SimulatorE"
    a, n = E.sym[name], E.fsize[name]
    lit = {}  # register -> literal value loaded from the pool
    cs = Cs(CS_ARCH_ARM, CS_MODE_ARM); cs.skipdata = True  # literal pools sit between the code
    for i in cs.disasm(bytes(E.uc.mem_read(a, n)), a):
        ops = i.op_str
        m = re.match(r"(r\d+|ip|lr|sb|sl|fp), \[pc, #(0x[0-9a-f]+|\d+)\]", ops)
        if i.mnemonic == "ldr" and m:
            v = E.r32(i.address + 8 + int(m[2], 0)); lit[m[1]] = v
            fn = E.addr_name.get(v & ~1)
            if fn: print(f"{i.address:8x}  &{fn}")
            continue
        m = re.match(r"(r\d+|ip|lr|sb|sl|fp), pc, (r\d+|ip|lr|sb|sl|fp)$", ops)
        if i.mnemonic == "add" and m and m[2] in lit:
            s = cstr((i.address + 8 + lit[m[2]]) & 0xFFFFFFFF)
            if s is not None: print(f"{i.address:8x}  \"{s}\"")
            continue
        if i.mnemonic in ("bl", "blx") and ops.startswith("#"):
            t = int(ops[1:], 16); nm = E.addr_name.get(t & ~1) or disasm.plt_target(t) or hex(t)
            nm = re.sub(r"^_ZN5boost13unordered_map.*ixE.*", "map[]", nm); nm = re.sub(r"^_ZN5boost8functionI.*aSI.*", "function=", nm)
            nm = {"_ZNSsC1EPKcRKSaIcE": "string"}.get(nm, nm)
            if not re.search(r"_M_destroy|exchange_and_add|_M_dispose|stack_chk|cxa_|D[0-2]Ev", nm):
                print(f"{i.address:8x}  call {nm}")


if __name__ == "__main__":
    main()
