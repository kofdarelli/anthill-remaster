"""Compare a port recording with an oracle recording, snapshot by snapshot, and report the first divergence.

  python -I tools/diff_oracle.py build/oracle/level11.jsonl build/port/level11.jsonl [--tol 0.001] [--fields id,name,x,y] [--ids 9]

Both files use the record.py format: one JSON line per snapshot {"frame", "creeps": [[id, name, x, y,
rotation, hp, max hp, radius], ...], "other": {...}}. Rows with "touch" are skipped. Snapshots are matched
by frame; creeps by id. For the first frame where anything differs, prints every difference in it
(missing/extra creeps, fields off by more than --tol), then a per-field summary over the whole run.
Exit code 0 when everything matches within --tol.
"""
import json, sys
from pathlib import Path

FIELDS = ["id", "name", "x", "y", "rot", "hp", "maxhp", "radius"]


def load(p):
    return {r["frame"]: r for r in map(json.loads, Path(p).read_text(encoding="utf-8").splitlines()) if "creeps" in r}


def diff_row(a, b, tol, fields):
    out = []
    ca, cb = {c[0]: c for c in a["creeps"]}, {c[0]: c for c in b["creeps"]}
    for i in sorted(set(ca) - set(cb)): out.append(f"creep {i} ({ca[i][1]}) only in oracle at ({ca[i][2]}, {ca[i][3]})")
    for i in sorted(set(cb) - set(ca)): out.append(f"creep {i} ({cb[i][1]}) only in port at ({cb[i][2]}, {cb[i][3]})")
    for i in sorted(set(ca) & set(cb)):
        for k, f in enumerate(FIELDS):
            if f not in fields or k >= len(ca[i]) or k >= len(cb[i]): continue
            u, v = ca[i][k], cb[i][k]
            bad = abs(u - v) > tol if isinstance(u, (int, float)) and isinstance(v, (int, float)) else u != v
            if bad: out.append(f"creep {i} ({ca[i][1]}) {f}: oracle {u} port {v}")
    for key in sorted(set(a.get("other", {})) | set(b.get("other", {}))):
        oa, ob = a.get("other", {}).get(key), b.get("other", {}).get(key)
        if oa is None or ob is None: continue                      # the port may not record every list yet (nor old recordings)
        if [o[0] for o in oa] != [o[0] for o in ob]: out.append(f"other {key}: ids oracle {[o[0] for o in oa]} port {[o[0] for o in ob]}")
        else:
            for x, y in zip(oa, ob):
                if any(abs(p - q) > tol for p, q in zip(x[1:], y[1:])): out.append(f"other {key} {x[0]}: oracle {x[1:]} port {y[1:]}")
    return out


def main():
    a, b = load(sys.argv[1]), load(sys.argv[2])
    tol = float(sys.argv[sys.argv.index("--tol") + 1]) if "--tol" in sys.argv else 0.001
    fields = sys.argv[sys.argv.index("--fields") + 1].split(",") if "--fields" in sys.argv else FIELDS
    if "--ids" in sys.argv:                                        # compare only these creeps (e.g. a per-frame trace of one)
        ids = {int(x) for x in sys.argv[sys.argv.index("--ids") + 1].split(",")}
        for r in list(a.values()) + list(b.values()): r["creeps"] = [c for c in r["creeps"] if c[0] in ids]; r.pop("other", None)
    frames = sorted(set(a) & set(b)); first = None; bad_frames = 0
    for f in frames:
        d = diff_row(a[f], b[f], tol, fields)
        if d:
            bad_frames += 1
            if first is None: first = (f, d)
    print(f"{len(frames)} common snapshots (oracle {len(a)}, port {len(b)}); {bad_frames} differ")
    if first:
        f, d = first; print(f"FIRST DIVERGENCE at frame {f} (t = {f / 60:.3f} s), {len(d)} differences:")
        for line in d[:40]: print("  ", line)
        if len(d) > 40: print(f"   ... {len(d) - 40} more")
        return 1
    print("MATCH")
    return 0


if __name__ == "__main__":
    sys.exit(main())
