"""Feasibility probe of the oracle: runs real game functions of libgodot_android.so in Unicorn and compares
them with a plain Python model of what a port would do.

  python -B tools/oracle/probe.py        (Python with unicorn + capstone)

1. imf::Randomizer (constructor, GetUint, Next, Next(int,int), NextFp, NextNormalFp): the game's own random
   generator, needed for exact replays of waves, decks and AI.
2. imf::Simulator::GetFalloffFactor: splash damage falloff.
3. imf::CalculatePush: creep-against-creep push test.
4. imf::BinXmlReader on Menus/menus.bin (--big: Sprites/ingame.bin, about 100 s): the original reader of the scene files, with heap, std::string
   and exceptions (a much bigger piece than 1 to 3).
"""
import math, struct, sys, time
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import emu
from emu import f2i, i2f
from unicorn.arm_const import UC_ARM_REG_C1_C0_2, UC_ARM_REG_FPEXC


def f32(x): return struct.unpack("<f", struct.pack("<f", x))[0]


class PyRandomizer:
    """Port model: Marsaglia multiply-with-carry, as read in the disassembly (docs/RECON.md, section 9)."""
    def __init__(self, seed): self.w, self.z = 0x1F123BB5, 0x159A55E5; self.w = seed & 0xFFFFFFFF
    def get_uint(self):
        self.z = (36969 * (self.z & 0xFFFF) + (self.z >> 16)) & 0xFFFFFFFF
        self.w = (18000 * (self.w & 0xFFFF) + (self.w >> 16)) & 0xFFFFFFFF
        return ((self.z << 16) + self.w) & 0xFFFFFFFF
    def next_fp(self): return f32(f32(float(self.get_uint())) * f32(2.0 ** -32))
    def next_range(self, lo, hi): return lo + int(f32(self.next_fp() * float(hi - lo)))


def main():
    t0 = time.time(); E = emu.Emu(); t_load = time.time() - t0; ok = True
    u = E.uc; u.reg_write(UC_ARM_REG_C1_C0_2, u.reg_read(UC_ARM_REG_C1_C0_2) | (0xF << 20)); u.reg_write(UC_ARM_REG_FPEXC, 0x40000000)
    print(f"loaded {emu.LIB.name}: {len(E.d):,} bytes, {len(E.sym):,} symbols, {len(E.import_names)} imports stubbed, {t_load:.1f} s")

    # 1. Randomizer
    for seed in (1, 12345, 1356155130):
        obj = E.malloc(16); E.call("_ZN3imf10RandomizerC1Ej", obj, seed); m = PyRandomizer(seed)
        got = [E.call("_ZN3imf10Randomizer7GetUintEv", obj)[0] for _ in range(1000)]
        want = [m.get_uint() for _ in range(1000)]
        fp = [i2f(E.call("_ZN3imf10Randomizer6NextFpEv", obj)[0]) for _ in range(1000)]; fpw = [m.next_fp() for _ in range(1000)]
        rng = [emu.s32(E.call("_ZN3imf10Randomizer4NextEii", obj, 3, 17)[0]) for _ in range(1000)]; rngw = [m.next_range(3, 17) for _ in range(1000)]
        same = got == want and fp == fpw and rng == rngw; ok &= same
        print(f"Randomizer seed {seed}: first GetUint {got[:3]}, NextFp {fp[0]:.6f}, Next(3,17) {rng[:8]} -> "
              f"{'3000 values identical to the Python model' if same else 'DIFFERENT'}")
    obj = E.malloc(16); E.call("_ZN3imf10RandomizerC1Ej", obj, 7)
    nn = [round(i2f(E.call("_ZN3imf10Randomizer12NextNormalFpEff", obj, 10.0, 2.0)[0]), 4) for _ in range(6)]
    print(f"NextNormalFp(10, 2), seed 7: {nn} (uses the library's own logf)")

    # 2. GetFalloffFactor(this, factor, distance_ratio, mode)
    rows = []
    for mode in (0, 1, 2):
        for r in (-0.5, 0.0, 0.25, 1.0, 1.5):
            rows.append((mode, r, i2f(E.call("_ZN3imf9Simulator16GetFalloffFactorEffNS_11FalloffEnumE", 0, 2.0, r, mode)[0])))
    want = [(m, r, 2.0 if m == 0 else (2.0 * min(max(r, 0.0), 1.0) if m == 1 else 0.0)) for m, r, _ in rows]
    same = [x[2] for x in rows] == [x[2] for x in want]; ok &= same
    print("GetFalloffFactor(2.0, r, mode):", ", ".join(f"m{m} r{r}={v:g}" for m, r, v in rows), "->", "matches the model" if same else "DIFFERENT")

    # 3. CalculatePush(dist&, time&, radii&, circleA, circleB, speed)
    outs = E.malloc(16); ca = E.malloc(16); cb = E.malloc(16); res = []
    for a, b, spd, cur in (((0, 0, 10), (3, 4, 6), 2.0, 99.0), ((0, 0, 10), (3, 4, 6), 2.0, 1.0), ((1, 1, 5), (1, 1, 5), 0.0, 99.0)):
        for i, v in enumerate(a): E.wf(ca + 4 * i, float(v))
        for i, v in enumerate(b): E.wf(cb + 4 * i, float(v))
        E.wf(outs, -1.0); E.wf(outs + 4, cur); E.wf(outs + 8, -1.0)
        r = E.call("_ZN3imf13CalculatePushERfS0_S0_RKNS_8fpCircleES3_f", outs, outs + 4, outs + 8, ca, cb, f2i(spd))[0]
        res.append((r, E.rf(outs), E.rf(outs + 4), E.rf(outs + 8)))
    want = [(1, 5.0, 2.5, 16.0), (0, -1.0, 1.0, -1.0), (1, 0.0, 0.0, 10.0)]
    same = res == want; ok &= same
    print("CalculatePush:", res, "->", "matches the model" if same else f"DIFFERENT, model {want}")

    # 4. BinXmlReader(unsigned char*, int) on a real scene file
    name = "Sprites/ingame.bin" if "--big" in sys.argv else "Menus/menus.bin"; data = (emu.ROOT / "assets_original/apk/assets" / name).read_bytes()
    buf = E.put(data); rd = E.malloc(256)
    try:
        t1 = time.time(); E.call("_ZN3imf12BinXmlReaderC1EPhi", rd, buf, len(data))
        print(f"BinXmlReader({name}, {len(data):,} bytes): constructor returned in {time.time() - t1:.1f} s; "
              f"guest heap used {E.brk - emu.HEAP:,} bytes")
        # Walk the tree the original built (Item: +0 parent, +4 string, +8 string, +0xc/+0x10 vector<Item*>;
        # a gnustl std::string is a pointer to its characters, the length sits 12 bytes before them).
        def gstr(p):
            c = E.r32(p); n = E.r32(c - 12); return bytes(E.uc.mem_read(c, n)).decode("utf8", "replace") if n else ""
        guest, stack = [], [E.r32(E.r32(rd + 0xC))]          # the reader object is itself the root Item; the file's root is its only child
        while stack:
            it = stack.pop(); guest.append(gstr(it + 8))
            b, e = E.r32(it + 0xC), E.r32(it + 0x10); stack.extend(E.r32(q) for q in range(e - 4, b - 4, -4))
        sys.path.insert(0, str(emu.ROOT / "tools")); import binxml
        _, root, _ = binxml.parse(data); mine, stack = [], [root]
        while stack:
            n = stack.pop(); mine.append(n.b); stack.extend(reversed(n.kids))
        same = guest == mine; ok &= same
        print(f"  tree built by the original: {len(guest):,} nodes; tools/binxml.py: {len(mine):,} nodes -> "
              f"{'every node string identical, in the same order' if same else 'DIFFERENT'}; sample {guest[20:26]}")
    except Exception as e:
        print(f"BinXmlReader: stopped: {e}")
    if E.errors: print("unhandled imports:", E.errors[:10])
    print("RESULT:", "all compared values identical" if ok else "differences found")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
