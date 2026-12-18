"""A long-lived oracle for exploring: boot once, then run Python snippets against the running game.

  .venv/Scripts/python.exe -B tools/oracle/serve.py <dir>

Boots the game (boot.Game), then watches <dir> for files named NNN.py. Each one is run with exec() in
one shared namespace (g = the Game, E = its emulator, plus boot, record, struct), and its printed
output goes to NNN.out (NNN.err on an exception). A file named stop ends the server. Booting takes
minutes; this way each experiment costs only the frames it runs.
"""
import sys, io, time, traceback, contextlib, struct
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import boot, record, emu


def main():
    d = Path(sys.argv[1]); d.mkdir(parents=True, exist_ok=True)
    g = boot.Game(); ns = {"g": g, "E": g.E, "boot": boot, "record": record, "struct": struct, "emu": emu}
    (d / "ready").write_text("booted\n")
    done = set()
    while not (d / "stop").exists():
        todo = sorted(p for p in d.glob("*.py") if p.name not in done)
        if not todo: time.sleep(0.5); continue
        p = todo[0]; done.add(p.name); buf = io.StringIO(); t0 = time.time()
        try:
            with contextlib.redirect_stdout(buf): exec(compile(p.read_text(encoding="utf8"), str(p), "exec"), ns)
            buf.write(f"\n[ok {time.time() - t0:.1f} s, frame {g.frame}]\n"); p.with_suffix(".out").write_text(buf.getvalue(), encoding="utf8")
        except Exception:
            buf.write(traceback.format_exc()); p.with_suffix(".err").write_text(buf.getvalue(), encoding="utf8")


if __name__ == "__main__":
    main()
