"""Side-by-side pictures: the original's frame (oracle draw list) on the left, the port's on the right.

    python tools/side_by_side.py level0 300,1500,5000,10400
        reads build/oracle/draws/<level>_<f>.json (painted with render_draws.py) and, for the port, the Godot
        window's own picture build/shots/<level>_<f>_window.png (game/main.gd ... replay <frames>) if there is
        one, else build/port/draws/<level>_<f>.json painted the same way; writes build/shots/<level>_<f>_side.png

Run with plain `python` (Pillow is in the user site, which -I hides).
"""
import json
import os
import sys
from pathlib import Path

from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
import render_draws  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
# the port's outputs: ANTHILL_PORT_DIR (relative to the project root; parallel checks in worktrees), else build/port
PORT_DIR = os.environ.get("ANTHILL_PORT_DIR", "build/port")


def main():
    level = sys.argv[1] if len(sys.argv) > 1 else "level0"
    frames = [int(f) for f in (sys.argv[2] if len(sys.argv) > 2 else "300,1500,5000,10400").split(",")]
    out = ROOT / "build/shots"; out.mkdir(parents=True, exist_ok=True)
    for f in frames:
        pics = []
        win = ROOT / f"build/shots/{level}_{f}_window.png"
        for who in ("oracle", "port"):
            p = ROOT / (f"{PORT_DIR}/draws/{level}_{f}.json" if who == "port" else f"build/oracle/draws/{level}_{f}.json")
            if who == "port" and win.is_file():
                pics.append(Image.open(win).convert("RGB")); continue
            pics.append(render_draws.render(json.loads(p.read_text())) if p.is_file() else Image.new("RGB", (960, 640)))
        port_name = "port (Godot window)" if win.is_file() else "port (Visualizer draw list)"
        w, h = pics[0].size
        canvas = Image.new("RGB", (w * 2 + 8, h + 28), (40, 40, 40))
        canvas.paste(pics[0], (0, 28)); canvas.paste(pics[1], (w + 8, 28))
        d = ImageDraw.Draw(canvas)
        d.text((8, 8), f"original (oracle draw list)  {level} frame {f}", fill=(255, 255, 255))
        d.text((w + 16, 8), f"{port_name}  {level} frame {f}", fill=(255, 255, 255))
        p = out / f"{level}_{f}_side.png"; canvas.save(p); print(p)


if __name__ == "__main__":
    main()
