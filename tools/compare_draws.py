"""Compare the port's draw list with the original's for chosen frames (sprite, frame, transform, order).

    python -I tools/compare_draws.py level0 300,1500,5000,10400 [-v]

Both lists (build/oracle/draws/<level>_<f>.json, build/port/draws/<level>_<f>.json) are cut into sections by
their batch begins (World, creep trails, build trails, interfaces, menus...); in each section the quads are
lined up by (texture, source rect) with difflib, and for the lined-up pairs the largest model-matrix difference is
reported. Glyph quads (Fonts/) are compared the same way. -v lists the unmatched quads.
"""
import difflib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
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


def main():
    level = sys.argv[1] if len(sys.argv) > 1 else "level0"
    frames = [int(f) for f in (sys.argv[2] if len(sys.argv) > 2 else "300,1500,5000,10400").split(",")]
    verbose = "-v" in sys.argv
    for f in frames:
        a = json.loads((ROOT / f"build/oracle/draws/{level}_{f}.json").read_text())
        b = json.loads((ROOT / f"build/port/draws/{level}_{f}.json").read_text())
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
