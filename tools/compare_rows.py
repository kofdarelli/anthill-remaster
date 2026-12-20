"""Compare a play recording's snapshot rows (tools/oracle/play.py: build/oracle/NAME.play.jsonl, a row every 6
frames) with the port's replay of its touches (game/tests/replay_play.gd: ANTHILL_PORT_DIR/NAME.play.jsonl, a row
every frame; port row f is the oracle's frame f + 1), and count what each side made and lost over the run.

    python -I tools/compare_rows.py NAME [--tol 0.0011] [--upto FRAME] [--show 5]

Per row: every creep (id, type, x, y, rotation, max hp, hp, radius; the oracle rounds to 3 decimals, rotations to
4), the hive and resources (id, x, y), food and score, and when both sides have them the hive's hit points and the
food per second of the milk larvae (gameplay.py, replay_play.gd). Prints the first differing row with what differs,
how many rows are equal, and per creep type / resource count: made (ids seen) and gone (seen, then missing) on each
side, up to the last row both sides have (or --upto).
"""
import json, math, os, sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
name = sys.argv[1]
opt = lambda k, d: type(d)(sys.argv[sys.argv.index(k) + 1]) if k in sys.argv else d
tol, upto, show = opt("--tol", 0.0011), opt("--upto", 10 ** 9), opt("--show", 5)
orows = [json.loads(l) for l in open(ROOT / f"build/oracle/{name}.play.jsonl", encoding="utf8") if l.strip()]
orows = {r["frame"]: r for r in orows if "creeps" in r}
prows = {}
for l in open(ROOT / os.environ.get("ANTHILL_PORT_DIR", "build/port") / f"{name}.play.jsonl", encoding="utf8"):
    if l.strip():
        r = json.loads(l); prows[r["f"] + 1] = r
frames = sorted(f for f in orows if f in prows and f <= upto)


def near(a, b, t=tol):
    return abs(a - b) <= t


def ang(a, b):
    d = (a - b + math.pi) % (2 * math.pi) - math.pi
    return abs(d) <= 0.00011 + 1e-6


def diff(o, p):
    out = []
    oc = {c[0]: c for c in o["creeps"]}
    pc = {c[0]: c for c in p["creeps"]}
    for i in sorted(set(oc) | set(pc)):
        a, b = oc.get(i), pc.get(i)
        if a is None or b is None:
            out.append(f"creep {i}: oracle {a and a[1]} port {b and b[1]}"); continue
        bad = [k for k, (u, v) in zip(("type", "x", "y", "rot", "maxhp", "hp", "r"), zip(a[1:], b[1:]))
               if (k == "type" and u != v) or (k == "rot" and not ang(u, v)) or (k not in ("type", "rot") and not near(u, v))]
        if bad: out.append(f"creep {i} {a[1]} {bad}: oracle {a[2:]} port {[round(x, 4) for x in b[2:]]}")
    for key in ("0x64", "0x70"):
        oa = {e[0]: e for e in o["other"].get(key, [])}; pa = {e[0]: e for e in p["other"].get(key, [])}
        for i in sorted(set(oa) | set(pa)):
            a, b = oa.get(i), pa.get(i)
            if a is None or b is None or not (near(a[1], b[1]) and near(a[2], b[2])):
                out.append(f"{key} {i}: oracle {a} port {b}")
    st = o["stats"]
    if st["resources"] != p["res"]: out.append(f"food oracle {st['resources']} port {p['res']}")
    if st["score"] != p["score"]: out.append(f"score oracle {st['score']} port {p['score']}")
    if st.get("hive_hp") and p.get("hive_hp") and not near(st["hive_hp"][0], p["hive_hp"][0]):
        out.append(f"hive hp oracle {st['hive_hp']} port {p['hive_hp']}")
    if st.get("food_per_second") and p.get("food_per_second"):
        a, b = st["food_per_second"], p["food_per_second"]
        if not (near(a[0], b[0]) and a[1] == b[1]): out.append(f"food per second oracle {a} port {b}")
    return out


first, equal = None, 0
for f in frames:
    d = diff(orows[f], prows[f])
    if d:
        if first is None:
            first = f
            print(f"first difference at oracle frame {f} (t {f / 60:.1f} s):")
            for line in d[:show]: print("  " + line)
            if len(d) > show: print(f"  ... {len(d) - show} more")
    elif first is None:
        equal += 1
print(f"{name}: {equal} of {len(frames)} rows equal before the first difference"
      + (" (MATCH)" if first is None else ""))


def tally(rows, side):
    seen, last_seen, types = {}, {}, {}
    res_seen, res_gone = set(), set()
    for f in frames:
        r = rows[f]
        ids = set()
        for c in r["creeps"]:
            seen.setdefault(c[0], f); last_seen[c[0]] = f; types[c[0]] = c[1]; ids.add(c[0])
        rs = {e[0] for e in r["other"].get("0x70", [])}
        res_gone |= res_seen - rs; res_seen |= rs
    end = frames[-1]
    made = Counter(types[i] for i in seen)
    gone = Counter(types[i] for i in seen if last_seen[i] < end)
    return made, gone, len(res_seen), len(res_gone)


if frames:
    mo, go, ro, rgo = tally(orows, "oracle")
    mp, gp, rp, rgp = tally(prows, "port")
    print(f"counts over oracle frames {frames[0]}..{frames[-1]} (made / gone, oracle | port):")
    for t in sorted(set(mo) | set(mp)):
        mark = "" if (mo[t], go[t]) == (mp[t], gp[t]) else "   <-"
        print(f"  {t:28s} {mo[t]:4d} / {go[t]:4d}  |  {mp[t]:4d} / {gp[t]:4d}{mark}")
    print(f"  {'resources':28s} {ro:4d} / {rgo:4d}  |  {rp:4d} / {rgp:4d}")
    lo, lp = orows[frames[-1]], prows[frames[-1]]
    print(f"  end: food {lo['stats']['resources']} | {lp['res']}, score {lo['stats']['score']} | {lp['score']}, "
          f"hive {lo['stats'].get('hive_hp')} | {lp.get('hive_hp')}, larvae {lo['stats'].get('food_per_second')} | {lp.get('food_per_second')}")
