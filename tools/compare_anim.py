"""Compare the creeps' animation labels, port against original (evidence B for Creep::TriggerAnimation's callers).

    python -I tools/compare_anim.py level0
        build/oracle/sprites/<level>.anim.jsonl (tools/oracle/sprite_probe.py) and build/port/sprites/<level>.anim.jsonl
        (game/tests/draw_frames.gd): one row per creep whose label changed. Prints the first rows that differ.
"""
import json, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
level = sys.argv[1] if len(sys.argv) > 1 else "level0"
def rows(who):
    return [json.loads(l) for l in open(ROOT / f"build/{who}/sprites/{level}.anim.jsonl")]
a, b = rows("oracle"), rows("port")
last = min(max(r["frame"] for r in a), max(r["frame"] for r in b))
ka = {(r["frame"], r["id"], r["label"]) for r in a if r["frame"] <= last}
kb = {(r["frame"], r["id"], r["label"]) for r in b if r["frame"] <= last}
print(f"{level}: oracle {len(ka)} label changes, port {len(kb)} (to frame {last}); only oracle {len(ka - kb)}, only port {len(kb - ka)}")
for k in sorted(ka - kb)[:8]: print("  only oracle", k)
for k in sorted(kb - ka)[:8]: print("  only port  ", k)
print("MATCH" if ka == kb else "DIFFER")
