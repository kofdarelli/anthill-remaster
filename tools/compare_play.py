"""Compare the port's replay of a played level (game/tests/replay_play.gd) with the oracle's
(tools/oracle/replay_play.py), frame by frame, and print the first divergence with the oracle's events and
random draws around it.

    python -I tools/compare_play.py level0 [--tol 0.001] [--context 3] [--from N]

Checked on every frame: the randomizer state, the creeps (id, type, position, rotation, hp, max hp, radius),
the hive and resources (id, position), food and score. Positions are compared to `tol` (the oracle rounds to
3 decimals, rotations to 4).
"""
import json, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
level = sys.argv[1] if len(sys.argv) > 1 and not sys.argv[1].startswith("--") else "level0"
opt = lambda k, d: type(d)(sys.argv[sys.argv.index(k) + 1]) if k in sys.argv else d
tol, ctx, start = opt("--tol", 0.001), opt("--context", 3), opt("--from", 0)


def rows(p):
    out = {}
    for line in open(p, encoding="utf8"):
        if line.strip():
            r = json.loads(line); out[r["f"]] = r
    return out


o = rows(ROOT / f"build/oracle/{level}.replay.jsonl")
p = rows(ROOT / f"build/port/{level}.play.jsonl")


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
