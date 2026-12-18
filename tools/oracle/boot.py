"""Bring the original game code up in the oracle, step by step, as far as it goes.

  .venv/Scripts/python.exe -B tools/oracle/boot.py level0 1200

Runs the .init_array constructors, StringName::setup and AnthillMainLoop::init with the Godot stand-ins
of godot.py, then steps imf::System::Update at 1/60 s: logos, loading, menus; then picks the level the
way the campaign map does (Menus::StartGame).
"""
import sys, time
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import emu, godot, fastbin
from unicorn.arm_const import UC_ARM_REG_C1_C0_2, UC_ARM_REG_FPEXC


def new_emu():
    E = emu.Emu(); u = E.uc
    u.reg_write(UC_ARM_REG_C1_C0_2, u.reg_read(UC_ARM_REG_C1_C0_2) | (0xF << 20)); u.reg_write(UC_ARM_REG_FPEXC, 0x40000000)
    G = godot.Godot(E); return E, G


def std_string(E, s):
    """A guest gnustl std::string holding s (the object is 4 bytes: a pointer to the characters)."""
    obj = E.malloc(16); E.call("_ZNSsC1EPKcRKSaIcE", obj, E.put(s), E.malloc(4)); return obj


def read_std_string(E, obj):
    c = E.r32(obj); n = E.r32(c - 12); return bytes(E.uc.mem_read(c, n)).decode("utf8", "replace") if n else ""


def static_init(E, only=None):
    """Run the .init_array constructors (all, or only those whose name contains one of `only`)."""
    T = E.T; ran, failed = [], []
    for i in range(0, T.get(27, 0), 4):
        f = E.r32(T[25] + i)
        if f in (0, 0xFFFFFFFF): continue
        nm = E.addr_name.get(f & ~1, hex(f))
        if only and not any(k in nm for k in only): continue
        try: E.call(f); ran.append(nm)
        except Exception as ex: failed.append((nm, str(ex)[:160]))
    return ran, failed


class Game:
    """The original game, booted in the oracle: static constructors, Godot stand-ins, AnthillMainLoop::init.
    step() runs one System::Update at a fixed 1/60 s (System::Draw is not run: it only draws)."""
    DT = 1 / 60

    def __init__(self, quiet=False):
        self.E, self.G = new_emu(); E = self.E
        fastbin.install(E)                     # same tree as the original reader (tools/oracle/fastbin.py), 10x faster
        ran, failed = static_init(E)
        if failed: raise RuntimeError(f"static constructors failed: {failed[:3]}")
        E.call("_ZN10StringName5setupEv")
        self.ml = E.malloc(0x400); E.uc.mem_write(self.ml, bytes(0x400))
        E.call("_ZN15AnthillMainLoop4initEv", self.ml)
        self.frame = 0; self.state_addr = E.sym["_ZN3imf6System11systemStateE"]
        self.menus = None
        from unicorn import UC_HOOK_CODE
        a = E.sym["_ZN3imf5Menus6UpdateERKNS_8GameTimeE"]
        E.uc.hook_add(UC_HOOK_CODE, lambda uc, addr, size, _: setattr(self, "menus", uc.reg_read(emu.REGS[0])), begin=a, end=a)

    @property
    def state(self): return self.E.r32(self.state_addr)

    def trace(self, n=4000):
        """Keep the last n basic blocks run, to explain a crash (slow: use for a few frames)."""
        from unicorn import UC_HOOK_BLOCK
        import collections
        self.blocks = collections.deque(maxlen=n)
        self.E.uc.hook_add(UC_HOOK_BLOCK, lambda uc, a, size, _: self.blocks.append(a)); self.E.uc.ctl_flush_tb()

    def last_blocks(self, k=25):
        out, prev = [], None
        for a in list(self.blocks)[-k * 3:]:
            w = self.E.where(a).split(" (")[0].rsplit("+", 1)[0]
            if w != prev: out.append(self.E.where(a)); prev = w
        return out[-k:]

    def step(self, draw=False):
        self.E.call("_ZN3imf6System6UpdateEf", self.DT)
        if draw: self.E.call("_ZN3imf6System4DrawEv")
        self.frame += 1

    def start_level(self, name):
        """What the campaign map does when a level is picked: imf::Menus::StartGame(level name)."""
        if not self.menus: raise RuntimeError("the menus are not running yet")
        self.E.call("_ZN3imf5Menus9StartGameESs", self.menus, std_string(self.E, name))


def main():
    t0 = time.time(); level = sys.argv[1] if len(sys.argv) > 1 else "level0"; frames = int(sys.argv[2]) if len(sys.argv) > 2 else 600
    g = Game(); E, G = g.E, g.G; print(f"booted in {time.time() - t0:.1f} s")
    last = None; t1 = time.time(); started = False
    try:
        while g.frame < frames:
            g.step()
            if g.state != last: print(f"frame {g.frame}: System state {g.state} ({time.time() - t1:.1f} s)"); last = g.state
            if g.menus and not started and g.frame > 300:
                print(f"frame {g.frame}: Menus at {g.menus:#x}; StartGame({level})"); g.start_level(level); started = True
                if "--trace" in sys.argv: g.trace()
    except Exception as ex:
        print(f"frame {g.frame}: stopped:", ex)
        if hasattr(g, "blocks"): print("last functions run:"); [print("   ", w) for w in g.last_blocks()]
    print(f"{g.frame} frames in {time.time() - t1:.1f} s")
    opened = [l for l in E.log if l.startswith(("open", "missing"))]; print(f"files: {len(opened)}", opened[-8:])
    print("log tail:", [l for l in E.log if not l.startswith(("open", "missing", "image"))][-8:])
    print("Godot errors:", sorted(G.godot_errors.items(), key=lambda x: -x[1])[:8])
    print("errors:", E.errors[3:12]); print(f"{time.time() - t0:.1f} s")


if __name__ == "__main__":
    main()
