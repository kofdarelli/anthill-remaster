"""Export the hit areas of the in-game buttons the input reaches, as the original built them (evidence B).

  .venv/Scripts/python.exe -B tools/oracle/export_ui.py [level0]   -> data/ui.json

Reads the oracle's replay log with button logging (tools/oracle/replay_play.py level0 5200 --input --ui --out
build/oracle/level0.replay_ui.jsonl): every Button::Input / ButtonMenuItem::Input call while a finger is down,
lifts or taps logs the object's polygon. The polygons come from the sprite scene (Sprites/ingame.bin) through
the sprite system, which the port does not have yet; this takes them from the original's objects instead:

  trail_menu     the TrailMenu's buttons in the order TrailMenu::Input asks them: name, the polygon's offset
                 from the menu's position (Simulator::CreateTrailMenu's point) and its points (world units at
                 scale 1; the polygon's scale is 1 / camera zoom)
  delete_button  the selected trail's delete button: its points (its position is set by
                 TrailSimulator::DisplaySelectedTrailInterface)
  items          the toolbar's and the tutorial menu's ButtonMenuItems: name -> points (screen, absolute)
"""
import json, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
level = sys.argv[1] if len(sys.argv) > 1 else "level0"
log = ROOT / f"build/oracle/{level}.replay_ui.jsonl"
menu_at = None
menu, items, delete = [], {}, None
for line in open(log, encoding="utf8"):
    r = json.loads(line)
    for e in r["ev"]:
        if e[0] == "CreateTrailMenu" and menu_at is None:
            menu_at = e[1]
        if e[0] != "UI":
            continue
        if e[1] == "Button":
            (px, py, sx, sy, rot), pts = e[6]
            if e[3] == "button_delete":
                if delete is None:
                    delete = {"points": pts, "scale": sx}
            elif menu_at is not None and len(menu) < 4 and all(b["name"] != e[3] for b in menu):
                menu.append({"name": e[3], "offset": [px - menu_at[0], py - menu_at[1]], "points": pts})
        elif e[7] and e[3] not in items:
            (px, py, sx, sy, rot), pts = e[7]
            items[e[3]] = pts
out = {"trail_menu": menu, "delete_button": delete, "items": items}
p = ROOT / "data/ui.json"
p.write_text(json.dumps(out, indent=1))
print(f"{p}: {len(menu)} trail menu buttons, delete button {'yes' if delete else 'no'}, {len(items)} menu items")
