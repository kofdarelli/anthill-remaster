"""Compare the port's draw list with the original's for chosen frames (sprite, frame, transform, order).

    python -I tools/compare_draws.py level0 300,1500,5000,10400 [-v]

Both lists (build/oracle/draws/<level>_<f>.json, build/port/draws/<level>_<f>.json) are cut into sections by
their batch begins (World, creep trails, build trails, interfaces, menus...); in each section the quads are
lined up by (texture, source rect) with difflib, and for the lined-up pairs the largest model-matrix difference is
reported. Glyph quads (Fonts/) are compared the same way. -v lists the unmatched quads.

--full compares the whole draw list, op by op in order: batch begins (who began it and the view), primitive
batches (view, rectangles and colours), font marks, fills, static batches and quads (texture, source rect, colour,
flags, model matrix incl. z, AddEntry's matrix). The primitive view override (PrimitiveBatch::set_view_override in
TutorialMenu::Draw) is compared by presence only: the original hands it an uninitialised stack matrix. Prints, per
frame, the ops of each side, the ops lined up, and the largest number difference among lined-up ops; the frame is
EQUAL when every op lines up and no number differs by more than 0.01.
"""
import difflib
import json
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# the port's outputs: ANTHILL_PORT_DIR (relative to the project root; parallel checks in worktrees), else build/port
PORT_DIR = os.environ.get("ANTHILL_PORT_DIR", "build/port")
SECTIONS = [("DrawCreepTrails", "creep trails"), ("DrawBuildTrails", "build trails"), ("DrawInterfaces", "interfaces"),
            ("DrawFloaters", "floaters"), ("LabelMenuItem", "labels"), ("UserInterface", "toolbar"),
            ("AbstractMenu", "menus"), ("World", "world")]


def section(name):
    for key, short in SECTIONS:
        if key in name: return short
    return name


def quads(d):
    out = []; cur = "?"
    for o in d["ops"]:
        if o[0] == "begin": cur = section(str(o[-1]))
        elif o[0] == "quad":
            s = "labels" if "Fonts/" in o[2] else ("menus" if cur in ("labels", "toolbar") else cur)
            out.append((s, o[2].split("/")[-1], tuple(round(x * 2) for x in o[4]), o[7], o[3]))
    return out


def statics(d):
    return {k: len(v) for k, v in d.get("statics", {}).items()}


CALLERS = [("LabelMenuItem", "LabelMenuItem"), ("AbstractMenu", "AbstractMenu"), ("UserInterface", "UserInterface"),
           ("DrawCreepTrails", "CreepTrails"), ("DrawBuildTrails", "BuildTrails"), ("DrawInterfaces", "Interfaces"),
           ("DrawFloaters", "Floaters"), ("Toolbar", "Toolbar"), ("GameWonMenu", "GameWonMenu"), ("Logos", "Logos"), ("PathMenuItem", "PathMenuItem"),
           ("MapMenu", "MapMenu"), ("World", "World")]


def caller(s):
    for k, v in CALLERS:
        if k in str(s): return v
    return str(s)


NO_WORLD_QUADS = "--no-world-quads" in sys.argv
def full_ops(d):
    """(key, numbers) per op: keys must be equal, numbers close. --no-world-quads leaves out the quads of the batches
    World::Draw begins (the boot run's menu world: its creeps, which the port does not run)."""
    out = []; nstatic = 0; who = ""
    for o in d["ops"]:
        k = o[0]
        if k == "begin": who = caller(o[-1])
        if NO_WORLD_QUADS and k == "quad" and who == "World": continue
        if k == "quad":
            out.append((("quad", o[2].split("/")[-1], tuple(round(x * 2) for x in o[4]), o[3], o[6]),
                        list(o[7][:15]) + [o[8][i] for i in (0, 1, 4, 5, 12, 13)] + ([] if abs(o[8][15] - 1) < 1e-6 else list(o[8]))))
        elif k == "begin": out.append((("begin", caller(o[-1])), list(o[3])))
        elif k == "pbegin": out.append((("pbegin",), list(o[2])))
        elif k == "pview": out.append((("pview",), []))
        elif k == "prect": out.append((("prect", o[2]), list(o[1])))
        elif k == "shaded": out.append((("shaded", o[1], tuple(o[3])), list(o[2]) + list(o[4])))
        elif k == "font": out.append((("font", caller(o[1])), []))
        elif k == "fill": out.append((("fill", o[1]), list(o[4]) + list(o[7])))
        elif k == "static":
            nstatic += 1; out.append((("static", nstatic), list(o[3])))
    return out


def ndiff(na, nb):
    """The largest difference of two number lists, less a float32 rounding allowance (2e-6 x the size)."""
    if len(na) != len(nb): return float("inf")
    return max((max(0.0, abs(x - y) - 2e-6 * max(abs(x), abs(y))) for x, y in zip(na, nb)), default=0.0)


def compare_full(level, f, verbose):
    a = full_ops(json.loads((ROOT / f"build/oracle/draws/{level}_{f}.json").read_text()))
    b = full_ops(json.loads((ROOT / f"{PORT_DIR}/draws/{level}_{f}.json").read_text()))
    sm = difflib.SequenceMatcher(a=[x[0] for x in a], b=[x[0] for x in b], autojunk=False)
    pairs = [(i + k, j + k) for i, j, n in sm.get_matching_blocks() for k in range(n)]
    worst = (0.0, None)
    for i, j in pairs:
        d = ndiff(a[i][1], b[j][1])
        if d > worst[0]: worst = (d, (i, j))
    ok = len(pairs) == len(a) == len(b) and worst[0] <= 0.01
    print(f"== {level} frame {f} (full): oracle {len(a)} ops, port {len(b)}, lined up {len(pairs)}, "
          f"max number diff {worst[0]:.4f}{' at oracle op %d' % worst[1][0] if worst[1] else ''} -> {'EQUAL' if ok else 'DIFFERENT'}")
    if verbose:
        for tag, i1, i2, j1, j2 in sm.get_opcodes():
            if tag == "equal": continue
            for i in range(i1, i2): print(f"    only oracle #{i}: {a[i][0]} {[round(x, 2) for x in a[i][1][:16]]}")
            for j in range(j1, j2): print(f"    only port   #{j}: {b[j][0]} {[round(x, 2) for x in b[j][1][:16]]}")
        for i, j in pairs:
            na, nb = a[i][1], b[j][1]
            if ndiff(na, nb) > 0.01:
                print(f"    differs #{i}/#{j}: {a[i][0]}\n        oracle {[round(x, 3) for x in na]}\n        port   {[round(x, 3) for x in nb]}")
    return ok


def main():
    if "--full" in sys.argv:
        args = [x for x in sys.argv[1:] if not x.startswith("-")]
        level = args[0] if args else "level0"
        frames = [int(x) for x in (args[1] if len(args) > 1 else "300,1500,5000,10400").split(",")]
        n = sum(compare_full(level, f, "-v" in sys.argv) for f in frames)
        print(f"{n} of {len(frames)} frames equal")
        return
    level = sys.argv[1] if len(sys.argv) > 1 else "level0"
    frames = [int(f) for f in (sys.argv[2] if len(sys.argv) > 2 else "300,1500,5000,10400").split(",")]
    verbose = "-v" in sys.argv
    for f in frames:
        a = json.loads((ROOT / f"build/oracle/draws/{level}_{f}.json").read_text())
        b = json.loads((ROOT / f"{PORT_DIR}/draws/{level}_{f}.json").read_text())
        qa, qb = quads(a), quads(b)
        print(f"== {level} frame {f}: oracle {len(qa)} quads, port {len(qb)}; static entries oracle "
              f"{sorted(statics(a).values())}, port {sorted(statics(b).values())}")
        for s in dict.fromkeys([q[0] for q in qa] + [q[0] for q in qb]):
            xa = [q for q in qa if q[0] == s]; xb = [q for q in qb if q[0] == s]
            sm = difflib.SequenceMatcher(a=[q[1:3] for q in xa], b=[q[1:3] for q in xb], autojunk=False)
            pairs = [(xa[i + k], xb[j + k]) for i, j, n in sm.get_matching_blocks() for k in range(n)]
            dm = max((max(abs(p[3][i] - q[3][i]) for i in (0, 1, 4, 5, 12, 13)) for p, q in pairs), default=0.0)
            dc = sum(p[4] != q[4] for p, q in pairs)
            print(f"  {s:13s} oracle {len(xa):4d}  port {len(xb):4d}  matched {len(pairs):4d}  "
                  f"max |model diff| {dm:9.4f}  colour diffs {dc}")
            if verbose:
                ma = {id(p) for p, _ in pairs}; mb = {id(q) for _, q in pairs}
                for q in xa:
                    if id(q) not in ma: print("      only oracle:", q[1], q[2], [round(q[3][i], 2) for i in (0, 12, 13)])
                for q in xb:
                    if id(q) not in mb: print("      only port:  ", q[1], q[2], [round(q[3][i], 2) for i in (0, 12, 13)])


if __name__ == "__main__":
    main()
