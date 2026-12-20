"""Compare the port's replay of a played level (game/tests/replay_play.gd) with the oracle's
(tools/oracle/replay_play.py), frame by frame, and print the first divergence with the oracle's events and
random draws around it.

    python -I tools/compare_play.py level0 [--tol 0.001] [--context 3] [--from N] [--no-tut] [--cam]

Checked on every frame: the randomizer state, the creeps (id, type, position, rotation, hp, max hp, radius),
the hive and resources (id, position), food and score, and (unless --no-tut) the tutorial: step, active flags
with their End timers, waiting flags with their Start timers, step clock, typed characters. Positions are compared to `tol` (the oracle rounds to
3 decimals, rotations to 4).
"""
import json, struct, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
level = sys.argv[1] if len(sys.argv) > 1 and not sys.argv[1].startswith("--") else "level0"
opt = lambda k, d: type(d)(sys.argv[sys.argv.index(k) + 1]) if k in sys.argv else d
tol, ctx, start = opt("--tol", 0.001), opt("--context", 3), opt("--from", 0)
check_tut = "--no-tut" not in sys.argv
check_cam = "--cam" in sys.argv  # oracle log from replay_play.py --input (<level>.replay_in.jsonl): camera too
# with --cam, also the trail-drawing calls (names and float32 arguments, in order)
DRAW = ("ActiveTrailInput", "AddSubdividedPoints", "AddPoint", "RemovePoint", "ResumeDraw", "ReleaseDraw",
        "CreateTrailMenu", "SelectTrail", "TrailMenuResult")


def rows(p):
    out = {}
    for line in open(p, encoding="utf8"):
        if line.strip():
            r = json.loads(line); out[r["f"]] = r
    return out


o = rows(ROOT / f"build/oracle/{level}.replay{'_in' if check_cam else ''}.jsonl")
import os
p = rows(ROOT / os.environ.get("ANTHILL_PORT_DIR", "build/port") / f"{level}.play.jsonl")


def f32(x):
    return struct.unpack("<f", struct.pack("<f", x))[0]


def near(a, b, t):
    return abs(a - b) <= t


def diff_row(a, b):
    why = []
    if a.get("rng") and b.get("rng") and list(a["rng"]) != list(b["rng"]):
        why.append(f"rng oracle {a['rng']} port {b['rng']}")
    ca = {c[0]: c for c in a["creeps"]}; cb = {c[0]: c for c in b["creeps"]}
    if set(ca) != set(cb):
        why.append(f"creep ids: only oracle {sorted(set(ca) - set(cb))}, only port {sorted(set(cb) - set(ca))}")
    for i in sorted(set(ca) & set(cb)):
        x, y = ca[i], cb[i]
        bad = [k for k, (u, v, t) in enumerate(zip(x[2:], y[2:], (tol, tol, tol * 1.5, tol, tol, tol))) if not near(u, v, t)]
        if x[1] != y[1] or bad:
            why.append(f"creep {i} {x[1]}: oracle {x[2:]} port {[round(v, 4) for v in y[2:]]}")
    for k in ("0x64", "0x70"):
        ea = a["other"].get(k, []); eb = b["other"].get(k, [])
        if [e[0] for e in ea] != [e[0] for e in eb] or any(not near(u[1], v[1], tol) or not near(u[2], v[2], tol) for u, v in zip(ea, eb)):
            why.append(f"{k}: oracle {ea} port {[[e[0], round(e[1], 3), round(e[2], 3)] for e in eb]}")
    for k in ("res", "score"):
        if k in b and a.get(k) != b.get(k):
            why.append(f"{k}: oracle {a.get(k)} port {b.get(k)}")
    if check_cam and "cam" in a and "cam" in b:
        c = a["cam"]  # Camera floats +0x00..+0x7c; mode (+0x44) is an int
        ca = [f32(c[i]) for i in (8, 9, 10, 11, 12, 13)] + [struct.unpack("<i", struct.pack("<f", c[17]))[0]] + [f32(c[21]), f32(c[22])]
        cb = [f32(x) for x in b["cam"][:6]] + [int(b["cam"][6])] + [f32(x) for x in b["cam"][7:9]]
        if "--no-origin" in sys.argv:  # the camera's +0x28/+0x2c (origin) left out
            ca[2:4] = cb[2:4] = [0, 0]
        if ca != cb:
            why.append(f"camera (trans, origin, zoom, base, mode, vel): oracle {ca}")
            why.append(f"                                               port   {cb}")
    if check_cam and "cam" in a:
        def dr(r):
            out = []
            for e in r.get("ev") or []:
                if e[0] in DRAW:
                    out.append([e[0]] + [[f32(x) for x in v] if isinstance(v, list) else v for v in e[1:]])
            return out
        da, db = dr(a), dr(b)
        if da != db:
            why.append(f"drawing: oracle {json.dumps(da)[:400]}")
            why.append(f"         port   {json.dumps(db)[:400]}")
    if check_tut and "tsys" in b:
        ta, tb = a.get("tsys") or [0.0, 0.0, 0, 0, []], b["tsys"]
        fa = [[n, round(t, 4)] for n, t in a.get("flags", [])]; fb = [[n, round(t, 4)] for n, t in b.get("flags", [])]
        pa = [[x[0], round(x[1], 4)] for x in ta[4]]; pb = [[x[0], round(x[1], 4)] for x in tb[4]]
        if a.get("tut") != b.get("tut") or fa != fb or pa != pb or [round(x, 4) for x in ta[:2]] != [round(x, 4) for x in tb[:2]] or ta[2:4] != tb[2:4]:
            why.append(f"tutorial: oracle {a.get('tut')!r} {fa} {[round(x, 4) for x in ta[:2]] + ta[2:4]} {pa}")
            why.append(f"          port   {b.get('tut')!r} {fb} {[round(x, 4) for x in tb[:2]] + tb[2:4]} {pb}")
    return why


common = sorted(set(o) & set(p))
first = None
for f in common:
    if f < start: continue
    why = diff_row(o[f], p[f])
    if why:
        first = f; break
print(f"{level}: {len(common)} common frames (oracle {len(o)}, port {len(p)})")
if first is None:
    print("MATCH: no frame differs"); sys.exit(0)
print(f"first divergence at frame {first} (oracle tutorial step {o[first].get('tut')!r}):")
for w in diff_row(o[first], p[first]): print("  ", w)
for f in range(max(0, first - ctx), first + 2):
    if f in o:
        ev = [e for e in o[f]["ev"] if e[0] != "touch"]
        print(f"  oracle f{f}: draws {o[f]['draws']} ev {json.dumps(ev)[:600]}")
    if f in p and p[f].get("ev"):
        print(f"  port   f{f}: ev {json.dumps(p[f]['ev'])[:600]}")
sys.exit(1)
