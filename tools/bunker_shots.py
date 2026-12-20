"""The bunkers of level 21 seen up close: the world view moved onto a bunker, the dirt group drawn on the backdrop.
Oracle | port before | port after, written to build/shots/level21_bunker_<frame>_side.png (PORT.md, "Bunkers").

    python tools/bunker_shots.py 5760 343.2 761.3     (frame, the world point to centre)

Reads build/oracle/draws/level21.bomber_immortal_<f>.json, build/port_bunker_before/draws/... (the port before the fix)
and build/port_bunker/draws/... (after). Run with plain `python` (Pillow)."""
import copy, json, sys
from pathlib import Path
from PIL import Image, ImageDraw
sys.path.insert(0, str(Path(__file__).resolve().parent)); import render_draws

def focus(d, bx, by):
    d = copy.deepcopy(d)
    ops = []; grp = 0
    for o in d["ops"]:
        if o[0] == "fill":
            o[7][12], o[7][13] = 240 - bx, 160 - by; ops.append(o)
        elif o[0] == "begin":
            grp += 1
        elif o[0] == "quad" and grp == 1:
            o[8][12], o[8][13] = 2 * (240 - bx), 2 * (160 - by); ops.append(o)
    d["ops"] = ops; return d

frame = sys.argv[1]; bx, by = float(sys.argv[2]), float(sys.argv[3])
srcs = [("original", f"build/oracle/draws/level21.bomber_immortal_{frame}.json"),
        ("port before", f"build/port_bunker_before/draws/level21.bomber_immortal_{frame}.json"),
        ("port after", f"build/port_bunker/draws/level21.bomber_immortal_{frame}.json")]
tiles = []
for name, p in srcs:
    img = render_draws.render(focus(json.load(open(p)), bx, by)).crop((480 - 160, 320 - 160, 480 + 160, 320 + 160)).resize((480, 480))
    t = Image.new("RGB", (480, 510), (30, 30, 30)); t.paste(img.convert("RGB"), (0, 30))
    ImageDraw.Draw(t).text((8, 8), f"{name}: level21 bunker at ({bx:g}, {by:g}), frame {frame}", fill=(255, 255, 255)); tiles.append(t)
out = Image.new("RGB", (480 * 3 + 20, 510), (0, 0, 0))
for i, t in enumerate(tiles): out.paste(t, (i * 490, 0))
p = Path(f"build/shots/level21_bunker_{frame}_side.png"); out.save(p); print(p.resolve())
