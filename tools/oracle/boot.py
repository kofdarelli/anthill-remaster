"""Bring the original game code up in the oracle, step by step, as far as it goes.

  .venv/Scripts/python.exe -B tools/oracle/boot.py level0 1200

Runs the .init_array constructors, StringName::setup and AnthillMainLoop::init with the Godot stand-ins
of godot.py, then steps imf::System::Update at 1/60 s: logos, loading, menus; then picks the level the
way the campaign map does (Menus::StartGame).
"""
import sys, time, struct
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

    def __init__(self, quiet=False, setup=None):
        self.E, self.G = new_emu(); E = self.E
        fastbin.install(E)
        if setup: setup(E)                     # hooks that must see the boot (e.g. textures loaded by it)                     # same tree as the original reader (tools/oracle/fastbin.py), 10x faster
        ran, failed = static_init(E)
        if failed: raise RuntimeError(f"static constructors failed: {failed[:3]}")
        E.call("_ZN10StringName5setupEv")
        # Godot's memory pools, as its OS start-up makes them: the static one (malloc) and the dynamic one
        # (handles + chunks, used by DVector/Image data). Their constructors register the singletons.
        for ctor, size in (("_ZN22MemoryPoolStaticMallocC1Ev", 0x40), ("_ZN23MemoryPoolDynamicStaticC1Ev", 0x80100)):
            obj = E.malloc(size); E.uc.mem_write(obj, bytes(size)); E.call(ctor, obj)
        if not E.r32(E.sym["_ZN17MemoryPoolDynamic9singletonE"]) or not E.r32(E.sym["_ZN16MemoryPoolStatic9singletonE"]):
            raise RuntimeError("Godot memory pool singletons not set")
        self.ml = E.malloc(0x400); E.uc.mem_write(self.ml, bytes(0x400))
        E.call("_ZN15AnthillMainLoop4initEv", self.ml)
        self.frame = 0; self.state_addr = E.sym["_ZN3imf6System11systemStateE"]
        self.menus = None
        from unicorn import UC_HOOK_CODE
        a = E.sym["_ZN3imf5Menus6UpdateERKNS_8GameTimeE"]
        E.uc.hook_add(UC_HOOK_CODE, lambda uc, addr, size, _: setattr(self, "menus", uc.reg_read(emu.REGS[0])), begin=a, end=a)
        # The World being updated (the in-game one once a level runs) and the Simulator, for the touch helpers.
        self.world = self.sim = None
        a = E.sym["_ZN3imf5World6UpdateERKNS_8GameTimeE"]
        E.uc.hook_add(UC_HOOK_CODE, lambda uc, addr, size, _: setattr(self, "world", uc.reg_read(emu.REGS[0])), begin=a, end=a)
        a = E.sym["_ZN3imf9Simulator6UpdateERKNS_8GameTimeE"]
        E.uc.hook_add(UC_HOOK_CODE, lambda uc, addr, size, _: setattr(self, "sim", uc.reg_read(emu.REGS[0])), begin=a, end=a)
        # Buttons that took input this frame: trail-menu Buttons and menu ButtonMenuItems (toolbar, tutorial).
        self.seen_buttons, self.seen_items = set(), set()
        a = E.sym["_ZN3imf6Button5InputERKNS_15CustomGameInputE"]
        E.uc.hook_add(UC_HOOK_CODE, lambda uc, addr, size, _: self.seen_buttons.add(uc.reg_read(emu.REGS[0])), begin=a, end=a)
        a = E.sym["_ZN3imf14ButtonMenuItem5InputERKNS_9GameInputE"]
        E.uc.hook_add(UC_HOOK_CODE, lambda uc, addr, size, _: self.seen_items.add(uc.reg_read(emu.REGS[0])), begin=a, end=a)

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
        self.seen_buttons.clear(); self.seen_items.clear()
        self.E.call("_ZN3imf6System6UpdateEf", self.DT)
        if draw: self.E.call("_ZN3imf6System4DrawEv")
        self.frame += 1

    # ---- touch input -------------------------------------------------------------------------------
    # AnthillMainLoop::input_event turns a Godot touch (pixels of the 960x640 screen) into
    # (p + Globals::GetInputTranslation) * Globals::GetInputScale = p * 0.5 and hands a vector<fpVector2>
    # to System::InputBegan/Moved/Ended. So the points below are in the game's logical 480x320 screen.
    def _points(self, pts):
        E = self.E; data = E.malloc(8 * len(pts)); E.uc.mem_write(data, b"".join(struct.pack("<ff", *p) for p in pts))
        v = E.malloc(12); end = data + 8 * len(pts); E.uc.mem_write(v, struct.pack("<III", data, end, end)); return v

    def touch(self, kind, *pts):
        """kind: Began, Moved or Ended; pts: logical screen points (one per finger)."""
        self.E.call(f"_ZN3imf6System{len('Input' + kind)}Input{kind}ERKSt6vectorINS_9fpVector2ESaIS2_EE", self._points(pts))

    def tap(self, x, y, hold=2):
        self.touch("Began", (x, y))
        for _ in range(hold): self.step()
        self.touch("Ended", (x, y)); self.step()

    def drag(self, a, b, steps=20, hold=1):
        """One finger from a to b in `steps` moves, one game step after each."""
        self.touch("Began", a); self.step()
        for k in range(1, steps + 1):
            self.touch("Moved", (a[0] + (b[0] - a[0]) * k / steps, a[1] + (b[1] - a[1]) * k / steps))
            for _ in range(hold): self.step()
        self.touch("Ended", b); self.step()

    def to_screen(self, x, y):
        """World point -> logical screen point, by the game's own imf::World::ToScreenPosition."""
        E = self.E; v = E.malloc(8); E.uc.mem_write(v, struct.pack("<ff", x, y)); out = E.malloc(8)
        E.call("_ZNK3imf5World16ToScreenPositionERKNS_9fpVector2E", out, self.world, v)
        return struct.unpack("<ff", bytes(E.uc.mem_read(out, 8)))

    def _names(self, obj, size=0x60):
        out = []
        for o in range(0, size, 4):
            try:
                c = self.E.r32(obj + o)
                if c < 12: continue
                n = self.E.r32(c - 12)
                if 0 < n < 64: out.append(bytes(self.E.uc.mem_read(c, n)).decode("utf8"))
            except Exception: pass
        return out

    def polygon(self, p):
        """Vertices of an imf::Polygon (its vector<fpVector2> is at +0x14..+0x18, read from Polygon::Intersects)."""
        b, e = self.E.r32(p + 0x14), self.E.r32(p + 0x18)
        if not 0 < e - b < 0x1000: return []
        raw = bytes(self.E.uc.mem_read(b, e - b)); return [struct.unpack_from("<ff", raw, i) for i in range(0, len(raw), 8)]

    def trail_buttons(self):
        """{name: a point inside the button, in world space} for the trail-menu and trail-interface Buttons that
        took input on the last step. Button::Input hit-tests against the Polygon at +0x54, which is in the
        button's own space (centred on the menu, unscaled); Button::GetBounds is the same shape placed in
        the world, so the polygon's bounding box mapped onto GetBounds gives the placement."""
        E = self.E; out = {}
        for b in self.seen_buttons:
            pts = self.polygon(E.r32(b + 0x54))
            if not pts: continue
            r = E.malloc(16); E.call("_ZNK3imf6Button9GetBoundsEv", r, b); bx, by, bw, bh = struct.unpack("<4f", bytes(E.uc.mem_read(r, 16)))
            xs, ys = [x for x, _ in pts], [y for _, y in pts]
            sx = bw / (max(xs) - min(xs)); sy = bh / (max(ys) - min(ys))
            cx, cy = sum(xs) / len(xs), sum(ys) / len(ys)              # vertex centroid: inside these ring segments
            names = [n for n in self._names(b) if n.isprintable() and n.strip("\0")]
            out[names[0] if names else hex(b)] = (bx + (cx - min(xs)) * sx, by + (cy - min(ys)) * sy)
        return out

    def tap_trail_button(self, name):
        self.tap(*self.to_screen(*self.trail_buttons()[name]))

    def menu_items(self):
        """{name: (x, y, visible)} of the menu ButtonMenuItems (toolbar, tutorial, pause) that took input on the
        last step: the centre of the Polygon at +0x34 that ButtonMenuItem::Input hit-tests, in logical screen space."""
        E = self.E; out = {}
        for it in self.seen_items:
            pts = self.polygon(E.r32(it + 0x34))
            if not pts: continue
            vis = E.malloc(4); E.uc.mem_write(vis, bytes(4)); E.call("_ZN3imf16AbstractMenuItem16SpriteGetVisibleERb", it, vis)
            names = self._names(it, 0x80)
            out[names[0] if names else hex(it)] = (sum(x for x, _ in pts) / len(pts), sum(y for _, y in pts) / len(pts), E.uc.mem_read(vis, 1)[0])
        return out

    def tap_item(self, name):
        x, y, vis = self.menu_items()[name]; self.tap(x, y)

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
