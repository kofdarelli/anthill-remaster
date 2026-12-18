"""Disassemble a function of the original library: python tools/disasm.py <part-of-mangled-name | hexaddr> [bytes]

Calls are annotated with the name of their target (game function, or imported C function).
Needs unicorn + capstone (see docs/RECON.md, section "Tools").
"""
import re, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent / "oracle")); import emu
from capstone import Cs, CS_ARCH_ARM, CS_MODE_ARM, CS_MODE_THUMB

E = emu.Emu()


def plt_target(a):
    """Name behind a PLT stub (add ip,pc,#; add ip,ip,#; ldr pc,[ip,#]!) -> the trampoline's import name."""
    try:
        w = [E.r32(a + 4 * k) for k in range(3)]
        if w[0] & 0xFFFFF000 != 0xE28FC600 and w[0] & 0xFFFFF000 != 0xE28FC000: return None
        rot = lambda v: ((v & 0xFF) >> (2 * ((v >> 8) & 15)) | (v & 0xFF) << (32 - 2 * ((v >> 8) & 15))) & 0xFFFFFFFF
        slot = (a + 8 + rot(w[0]) + rot(w[1]) + (w[2] & 0xFFF)) & 0xFFFFFFFF; t = E.r32(slot)
        return "import:" + E.import_names[(t - emu.TRAMP) // 4] if emu.TRAMP <= t < emu.TRAMP + 0x10000 else E.addr_name.get(t & ~1)
    except Exception: return None


def dis(a, n, thumb=False):
    C = Cs(CS_ARCH_ARM, CS_MODE_THUMB if thumb else CS_MODE_ARM)
    for i in C.disasm(bytes(E.uc.mem_read(a, n)), a):
        x = ""
        if i.mnemonic in ("bl", "blx", "b") and i.op_str.startswith("#"):
            t = int(i.op_str[1:], 16); x = E.addr_name.get(t & ~1) or plt_target(t) or ""
        m = re.match(r"(r\d+), \[pc, #(0x[0-9a-f]+|\d+)\]", i.op_str)
        if i.mnemonic == "ldr" and m: x = f"={E.r32(i.address + 8 + int(m[2], 0)):#x}"
        print(f"{i.address:8x}  {i.mnemonic:8} {i.op_str} {'; ' + x if x else ''}")


if __name__ == "__main__":
    k = sys.argv[1]
    if re.fullmatch(r"[0-9a-fA-F]+", k): a = int(k, 16); n = int(sys.argv[2], 0) if len(sys.argv) > 2 else 64
    else:
        c = sorted(x for x in E.sym if k in x); print("matches:", c[:8]); a = E.sym[c[0]]; n = int(sys.argv[2], 0) if len(sys.argv) > 2 else E.fsize[c[0]]
    dis(a & ~1, n, bool(a & 1))
