"""Compare one creep's oracle trace (trace_creep.py) with the port's per-frame replay (every = 1).

    python -I tools/oracle/compare_trace.py build/oracle/level11.creep15.json build/port/level11.jsonl 15

Prints the first row where the randomizer state or the creep's position / rotation differ, and the
oracle's calls for the rows around it. Oracle state label L+1 and call label L belong to recording row L.
"""
import json, re, struct, sys
from itertools import groupby

trace, port_path, cid = sys.argv[1], sys.argv[2], int(sys.argv[3])
d = json.load(open(trace))
st = {s[0]: s for s in d["states"]}
port = {}
for line in open(port_path):
    r = json.loads(line)
    c = [c for c in r["creeps"] if c[0] == cid]
    port[r["frame"]] = (c[0] if c else None, r.get("rng"), r.get("draws"))
first = None
for f in sorted(port):
    s = st.get(f + 1)
    if not s:
        continue
    b = bytes.fromhex(s[1]); x, y, rot = struct.unpack("<3f", b[0x14:0x20])
    pc, prng, _ = port[f]
    why = []
    if s[2] and prng and list(s[2]) != prng:
        why.append("rng")
    if pc and (abs(pc[2] - x) > 1e-3 or abs(pc[3] - y) > 1e-3 or abs(pc[4] - rot) > 1e-3):
        why.append("creep")
    if why:
        first = f; print("first difference at row", f, why); break
if first is None:
    print("no difference"); sys.exit()
for l, g in groupby(d["calls"], key=lambda x: x[0]):
    if first - 2 <= l <= first:
        seq = []
        for c in g:
            if c[1].startswith("rand"):
                seq.append(c[1][5:] + "<" + re.sub(r"^\d+", "", c[2].split("imf", 1)[-1])[:24]); continue
            m = re.match(r"_ZN3imf\d+(?:CreepSimulator|Simulator|PathFinder)\d+([A-Za-z]+?)E", c[1])
            seq.append(m.group(1) if m else c[1][:40])
        print("calls", l, " ".join(seq))
for f in range(first - 2, first + 2):
    s = st.get(f + 1)
    if not s or f not in port:
        continue
    b = bytes.fromhex(s[1]); f32 = lambda o: round(struct.unpack("<f", b[o:o + 4])[0], 4)
    print("oracle", f, [f32(0x14), f32(0x18), f32(0x1c)], "heading", f32(0x30), "movebeat", f32(0x94),
          "target", struct.unpack("<I", b[0x78:0x7c])[0], "cool", f32(0x68), "rng", s[2])
    pc = port[f]
    print("port  ", f, [round(v, 4) for v in pc[0][2:5]] if pc[0] else None, "rng", pc[1], "draws", pc[2])
