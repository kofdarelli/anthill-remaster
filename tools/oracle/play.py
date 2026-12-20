"""Play a level of the original game in the oracle with scripted touches, and record it.

  .venv/Scripts/python.exe -B tools/oracle/play.py level0 [--every 6] [--twice] [--script NAME] [--out NAME]

The script for a level is tools/oracle/scripts/<level>.py: a function play(bot) that drives the game
with Bot's touch helpers (tap, drag, pinch, trail, buy, ...). Every touch goes through the same entry
points a real touch screen uses (imf::System::InputBegan/Moved/Ended, in the 480x320 logical screen),
and is written to the recording, so a port can be fed exactly the same input on exactly the same frames.

Writes build/oracle/<level>.play.jsonl: one line per snapshot
  {"frame", "t", "creeps": [...], "other": {...}, "stats": {...}}     (creeps/other as in record.py)
and one line per touch {"frame", "touch": "Began|Moved|Ended", "points": [[x, y], ...]},
and build/oracle/<level>.play.json with the summary (end result, signals, errors, sha256).
Frames count from the first in-game frame (System state 4 with a running Simulator).
"""
import hashlib, importlib.util, json, struct, sys, time
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import boot, emu, record
from unicorn import UC_HOOK_CODE

OUT = emu.ROOT / "build/oracle"
sys.modules.setdefault("play", sys.modules[__name__])   # scripts import play: give them this module, not a second copy


class Timeout(Exception):
    pass


class Bot:
    """Drives one level: steps the game, keeps the recording, and offers touch helpers for scripts."""

    def __init__(self, g, level, every=6):
        self.g, self.E, self.level, self.every = g, g.E, level, every
        self.rows, self.signals, self.stats, self.ended = [], [], {}, None
        E = self.E; self.tut_sys = None
        hooks = {
            "_ZN3imf14TutorialSystem6UpdateERKNS_8GameTimeE": lambda uc: setattr(self, "tut_sys", uc.reg_read(emu.REGS[0])),
            "_ZN3imf14TutorialSystem6SignalERKSs": lambda uc: self.signals.append((self.frame, record.std_str(E, uc.reg_read(emu.REGS[1])))),
            "_ZN3imf7Toolbar8SetScoreEi": lambda uc: self.stats.__setitem__("score_shown", self._int(uc, 1)),
            "_ZN3imf7Toolbar12SetResourcesEi": lambda uc: self.stats.__setitem__("resources_shown", self._int(uc, 1)),
            "_ZN3imf7Toolbar13SetWaveNumberEii": lambda uc: self.stats.__setitem__("wave", [self._int(uc, 1), self._int(uc, 2)]),
            "_ZN3imf11GameWonMenuC1ERKNS_16SystemComponentsERKNS0_8MenuDataE": lambda uc: setattr(self, "ended", (self.frame, "won")),
            "_ZN3imf11GameWonMenuC2ERKNS_16SystemComponentsERKNS0_8MenuDataE": lambda uc: setattr(self, "ended", (self.frame, "won")),
            "_ZN3imf11GameWonMenu8SetScoreEi": lambda uc: self.stats.__setitem__("won_score_shown", self._int(uc, 1)),
            "_ZN3imf11GameWonMenu14ScoreFinalizedEv": lambda uc: self.stats.__setitem__("won_score_final_frame", self.frame),
            "_ZN3imf12GameOverMenuC1ERKNS_16SystemComponentsERKSs": lambda uc: setattr(self, "ended", (self.frame, "lost " + record.std_str(E, uc.reg_read(emu.REGS[2])))),
            "_ZN3imf12GameOverMenuC2ERKNS_16SystemComponentsERKSs": lambda uc: setattr(self, "ended", (self.frame, "lost " + record.std_str(E, uc.reg_read(emu.REGS[2])))),
        }
        for name, fn in hooks.items():
            if name not in E.sym: raise KeyError(name)
            if True:
                a = E.sym[name]; E.uc.hook_add(UC_HOOK_CODE, (lambda fn: lambda uc, addr, size, _: fn(uc))(fn), begin=a, end=a)
        E.uc.ctl_flush_tb()
        self.frame = 0; self._tut_off = None

    @staticmethod
    def _int(uc, r): return struct.unpack("<i", struct.pack("<I", uc.reg_read(emu.REGS[r])))[0]

    # ---- running ---------------------------------------------------------------------------------
    def start(self):
        g = self.g
        while not g.menus or g.frame < 300: g.step()
        g.start_level(self.level); g.sim = None
        while g.state != 4 or not g.sim: g.step()
        self.start_frame = g.frame; self.snap()

    def step(self, n=1):
        for _ in range(n):
            self.g.step(); self.frame += 1
            if self.frame % self.every == 0: self.snap()

    def snap(self):
        E, S = self.E, self.g.sim
        creeps, other = record.snapshot(E, S)
        player = E.r32(S + 0x18)
        st = dict(self.stats, resources=struct.unpack("<i", E.uc.mem_read(player, 4))[0],
                  score=self._call_int("_ZNK3imf6Player13GetTotalScoreEv", player),
                  wave_index=self._call_int("_ZN3imf9Simulator12GetWaveIndexEv", S), tutorial=self.tut())
        self.rows.append({"frame": self.frame, "t": round(self.frame / 60, 4), "creeps": creeps, "other": other, "stats": st})

    def _call_int(self, name, *args):
        return struct.unpack("<i", struct.pack("<I", self.E.call(name, *args)[0]))[0]

    def wait(self, seconds): self.step(round(seconds * 60))

    def until(self, cond, seconds=60, what="condition"):
        for _ in range(round(seconds * 60)):
            if cond(): return
            self.step()
        raise Timeout(f"frame {self.frame}: waited {seconds} s for {what} (tutorial step {self.tut()!r})")

    # ---- state -----------------------------------------------------------------------------------
    def tut(self):
        """Name of the current tutorial step ('' when there is no tutorial)."""
        if not self.tut_sys: return ""
        if self._tut_off is None:
            self._tut_off = next((o for o in range(0, 0x100, 4) if record.std_str(self.E, self.tut_sys + o)), -1)
        return record.std_str(self.E, self.tut_sys + self._tut_off) if self._tut_off >= 0 else ""

    def at_step(self, name, seconds=60): self.until(lambda: self.tut() == name, seconds, f"tutorial step {name}")

    def resources(self):
        return struct.unpack("<i", self.E.uc.mem_read(self.E.r32(self.g.sim + 0x18), 4))[0]

    def entities(self):
        return record.snapshot(self.E, self.g.sim)

    def hive(self):
        return tuple(self.entities()[1]["0x64"][0][1:])

    def resource_spots(self):
        """{entity id: (x, y)} of the resources (food spots) still alive."""
        return {r[0]: (r[1], r[2]) for r in self.entities()[1]["0x70"]}

    # ---- touches (all logged) --------------------------------------------------------------------
    def touch(self, kind, *pts):
        # the points exactly as the game gets them (System::Input* takes 32-bit floats), so a replay feeds the same bits
        f32 = lambda v: struct.unpack("<f", struct.pack("<f", v))[0]
        self.rows.append({"frame": self.frame, "touch": kind, "points": [[f32(x), f32(y)] for x, y in pts]})
        self.g.touch(kind, *pts)

    def tap(self, x, y, hold=2):
        self.touch("Began", (x, y)); self.step(hold); self.touch("Ended", (x, y)); self.step()

    def long_press(self, x, y, frames=25):
        """Held over 0.2 s without moving: InputHandler::PostUpdate turns it into a hold (selects a trail)."""
        self.tap(x, y, hold=frames)

    def drag(self, a, b, steps=20):
        self.touch("Began", a); self.step()
        for k in range(1, steps + 1):
            self.touch("Moved", (a[0] + (b[0] - a[0]) * k / steps, a[1] + (b[1] - a[1]) * k / steps)); self.step()
        self.touch("Ended", b); self.step()

    def pinch(self, centre, d0, d1, steps=20):
        p = lambda d: ((centre[0] - d, centre[1]), (centre[0] + d, centre[1]))
        self.touch("Began", *p(d0)); self.step()
        for k in range(1, steps + 1): self.touch("Moved", *p(d0 + (d1 - d0) * k / steps)); self.step()
        self.touch("Ended", *p(d1)); self.step()

    def screen(self, x, y): return self.g.to_screen(x, y)

    # ---- game actions ----------------------------------------------------------------------------
    def item(self, name, seconds=10):
        """Tap a menu button (toolbar, tutorial 'next' = button_close, pause) once it is visible."""
        self.until(lambda: self.g.menu_items().get(name, (0, 0, 0))[2], seconds, f"menu item {name}")
        x, y, _ = self.g.menu_items()[name]; self.tap(x, y)

    def next(self):
        """The tutorial's 'next' button."""
        before = self.tut(); self.item("button_close"); self.until(lambda: self.tut() != before, 5, "the next tutorial step")

    def trail(self, a, b, kind, steps=25):
        """Draw a trail from world point a (the hive) to world point b, then pick `kind` on the trail menu."""
        self.drag(self.screen(*a), self.screen(*b), steps)
        self.until(lambda: kind in self.g.trail_buttons(), 3, f"the trail menu ({kind})")
        self.step(10)                                             # let the menu finish opening
        x, y = self.g.trail_buttons()[kind]; self.tap(*self.screen(x, y))

    def select_trail(self, p):
        self.long_press(*self.screen(*p))

    def trail_button(self, name, seconds=3):
        self.until(lambda: name in self.g.trail_buttons(), seconds, f"trail button {name}")
        x, y = self.g.trail_buttons()[name]; self.tap(*self.screen(x, y))

    def buy(self, kind, cost=None, seconds=120):
        """Tap the toolbar button of an ant kind, waiting first until there is food for it if cost is given."""
        if cost: self.until(lambda: self.resources() >= cost, seconds, f"{cost} food for a {kind}")
        self.item("button_" + kind)


def load_script(level):
    p = Path(__file__).parent / "scripts" / f"{level}.py"
    spec = importlib.util.spec_from_file_location(f"script_{level}", p); m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m); return m


def run(level, every, script_name=None):
    script = load_script(script_name or level); t0 = time.time()
    g = boot.Game(); bot = Bot(g, level, every)
    if hasattr(script, "before"): script.before(bot)         # e.g. hooks that must be in place when the level is made
    bot.start(); t1 = time.time(); err = None
    try:
        script.play(bot)
        if hasattr(script, "after"): script.after(bot)          # e.g. leave the end screen
    except Exception as ex: err = f"{type(ex).__name__}: {ex}"
    return g, bot, err, t0, t1


def main():
    level = sys.argv[1]; every = int(sys.argv[sys.argv.index("--every") + 1]) if "--every" in sys.argv else 6
    # --script NAME: play with tools/oracle/scripts/NAME.py; --out NAME: write build/oracle/NAME.play.jsonl / .json
    script_name = sys.argv[sys.argv.index("--script") + 1] if "--script" in sys.argv else None
    name = sys.argv[sys.argv.index("--out") + 1] if "--out" in sys.argv else level
    g, bot, err, t0, t1 = run(level, every, script_name)
    OUT.mkdir(parents=True, exist_ok=True)
    text = "".join(json.dumps(r, separators=(",", ":")) + "\n" for r in bot.rows)
    (OUT / f"{name}.play.jsonl").write_text(text, encoding="utf-8")
    info = {"level": level, "frames": bot.frame, "game_seconds": round(bot.frame / 60, 2), "ingame_from_frame": bot.start_frame,
            "ended": bot.ended, "script_error": err, "system_state_at_end": g.state, "last_stats": bot.rows and next((r["stats"] for r in reversed(bot.rows) if "stats" in r), None),
            "touches": sum(1 for r in bot.rows if "touch" in r), "signals": bot.signals,
            "seconds_wall": round(time.time() - t1, 1), "boot_seconds": round(t1 - t0, 1),
            "godot_errors": g.G.godot_errors, "oracle_errors": g.E.errors[3:], "sha256": hashlib.sha256(text.encode()).hexdigest()}
    if "--twice" in sys.argv:                                     # a second boot and play: the same file?
        _, bot2, err2, _, _ = run(level, every, script_name)
        info["second_run_identical"] = bot2.rows == bot.rows and err2 == err
    (OUT / f"{name}.play.json").write_text(json.dumps(info, indent=1) + "\n", encoding="utf-8")
    print(json.dumps({k: info[k] for k in ("level", "frames", "game_seconds", "ended", "script_error", "system_state_at_end", "last_stats", "touches", "seconds_wall", "sha256", "second_run_identical") if k in info}, indent=1))


if __name__ == "__main__":
    main()
