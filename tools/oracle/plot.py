"""Draw an oracle recording as a picture: every creep's path, coloured by side, and where things stood at
one moment. Needs Pillow (system Python):

  python -I tools/oracle/plot.py build/oracle/level11.jsonl [at_seconds]   -> build/oracle/level11.png
"""
import json, sys
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent.parent
SIDE = {"ants": (90, 200, 90), "bugs": (230, 70, 60), "termites": (240, 160, 40), "none": (160, 160, 160)}


def owners():
    r = json.loads((ROOT / "data/xml/GameData/creeps.json").read_text(encoding="utf-8"))["root"]
    out = {}
    for c in r["children"]:
        d = {x["tag"]: x["text"] for x in c["children"]}; out[d.get("Type")] = d.get("Owner", "none")
    return out


def main():
    src = Path(sys.argv[1]); rows = [json.loads(l) for l in src.read_text(encoding="utf-8").splitlines()]
    touches = [r for r in rows if "touch" in r]; rows = [r for r in rows if "creeps" in r]    # play.py files mix both
    at = float(sys.argv[2]) if len(sys.argv) > 2 else rows[-1]["t"]
    own = owners(); paths = {}
    for r in rows:
        for c in r["creeps"]: paths.setdefault(c[0], (c[1], []))[1].append((c[2], c[3]))
    pts = [p for _, ps in paths.values() for p in ps] + [(o[1], o[2]) for r in rows for v in r["other"].values() for o in v]
    x0, x1 = min(p[0] for p in pts) - 40, max(p[0] for p in pts) + 40; y0, y1 = min(p[1] for p in pts) - 40, max(p[1] for p in pts) + 40
    W = 1400; s = W / (x1 - x0); H = int((y1 - y0) * s) + 60
    img = Image.new("RGB", (W, H), (28, 24, 20)); d = ImageDraw.Draw(img)
    P = lambda x, y: ((x - x0) * s, (y - y0) * s + 60)
    for name, ps in paths.values():
        col = SIDE.get(own.get(name, "none"), (200, 200, 200)); faded = tuple(v // 2 for v in col)
        if len(ps) > 1: d.line([P(*p) for p in ps], fill=faded, width=2)
    snap = min(rows, key=lambda r: abs(r["t"] - at))
    for key, objs in snap["other"].items():
        for o in objs:
            x, y = P(o[1], o[2]); d.rectangle([x - 9, y - 9, x + 9, y + 9], outline=(120, 170, 255), width=3)
    for c in snap["creeps"]:
        x, y = P(c[2], c[3]); r = max(4, c[7] * s); col = SIDE.get(own.get(c[1], "none"), (200, 200, 200))
        d.ellipse([x - r, y - r, x + r, y + r], fill=col)
    level = src.name.split(".")[0]; counts = {}
    for c in snap["creeps"]: counts[c[1]] = counts.get(c[1], 0) + 1
    how = f"{len(touches)} scripted touches" if touches else "no player input"
    st = snap.get("stats", {}); extra = f"   score {st['score']}, food {st['resources']}, wave {st['wave_index'] + 1}" if st else ""
    d.text((10, 8), f"{level}: original game code in the oracle, {how}.{extra}  Paths over {rows[-1]['t']:.0f} s; dots = creeps at t = {snap['t']:.1f} s",
           fill=(235, 235, 235))
    d.text((10, 28), "green ants, red bugs, orange termites, blue squares = other entities (hive, resources ...).  " +
           ", ".join(f"{k} {v}" for k, v in sorted(counts.items())), fill=(200, 200, 200))
    out = src.parent / (src.name[:-len(".jsonl")] + ".png"); img.save(out); print(out, img.size)


if __name__ == "__main__":
    main()
