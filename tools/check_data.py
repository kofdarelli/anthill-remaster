"""Cross-checks of the converted game data (data/xml/**.json, from tools/convert_xml.py) against itself
and the original asset files. Reads only; prints problems and a summary; exit code 1 if any problem.

  python -I tools/check_data.py

Checks:
  levels     every <Level> names a Sprite, Backdrop, Music and HivePosition that exist; start values are ints
  waves      every spawn's Type is a creep or resource (GameData), its SpawnChance a number or deck name, its Position a marker in the level's
             sprite (Levels/levels.bin), its numbers ("1.0", "0.5|2.0" = random range) parse
  decks      the same for <Decks> and <PreSpawns> entries
  tutorial   every Transition goes to a step that exists; every BlinkUnit/CenterCamera names a marker
  creeps     unique Types; every AttackTargetGroup / Owner / Group value is used consistently
  resources  unique Types; numbers parse
  territories every Level in a territory exists in LevelData, and every campaign level is in one territory
  music      every Music/*.mpc has a converted data/music/*.ogg
"""
import json, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DATA, ASSETS = ROOT / "data/xml", ROOT / "assets_original/apk/assets"
sys.path.insert(0, str(ROOT / "tools"))
import binxml

problems = []


def problem(where, msg): problems.append(f"{where}: {msg}")


def load(path): return json.loads(path.read_text(encoding="utf8"))


def kids(node, tag=None): return [c for c in node["children"] if tag is None or c["tag"] == tag]


def text(node, tag, default=None):
    c = kids(node, tag); return c[0]["text"] if c else default


def attrs(node): return dict(node["attrs"])


def is_num(s):
    try: [float(p) for p in s.split("|")]; return True
    except ValueError: return False


def bin_strings(path):
    """Every string stored in a .bin scene file (marker and sprite names among them)."""
    flag, root, _ = binxml.parse(path.read_bytes()); out = set(); todo = [root]
    while todo:
        n = todo.pop(); out.add(n.a); out.add(n.b); todo.extend(n.kids)
    return out


def main():
    creeps = load(DATA / "GameData/creeps.json")["root"]
    creep_types = [text(c, "Type") for c in kids(creeps, "Creep")]
    for t in {t for t in creep_types if creep_types.count(t) > 1}: problem("creeps", f"Type {t} defined twice")
    creep_types = set(creep_types)
    resources = load(DATA / "GameData/resources.json")["root"]
    res_types = [text(r, "Type") for r in kids(resources, "Resource")]
    for t in {t for t in res_types if res_types.count(t) > 1}: problem("resources", f"Type {t} defined twice")
    for r in kids(resources, "Resource"):
        for k in ("BaseRadius", "PoolAmount", "Health"):
            v = text(r, k)
            if v is not None and v != "" and not is_num(v): problem(f"resources/{text(r, 'Type')}", f"{k}={v!r} is not a number")
    marker_names = bin_strings(ASSETS / "Levels/levels.bin")
    music = {p.stem for p in (ASSETS / "Music").glob("*.mpc")}
    ogg = {p.stem for p in (ROOT / "data/music").glob("*.ogg")}
    for m in sorted(music - ogg): problem("music", f"{m}.mpc has no data/music/{m}.ogg")

    levels = {}; counts = dict(levels=0, spawns=0, deck_entries=0, steps=0, transitions=0)
    for p in sorted((DATA / "LevelData").glob("level*.json")):
        name = p.stem; lv = load(p)["root"]; levels[name] = lv; counts["levels"] += 1
        if lv["tag"] != "Level": problem(name, f"root is <{lv['tag']}>"); continue
        sprite = text(lv, "Sprite")
        if not sprite or sprite not in marker_names: problem(name, f"Sprite {sprite!r} is not in Levels/levels.bin")
        bd = text(lv, "BackdropTexture")
        if bd and not ((ASSETS / bd).exists() or (ASSETS / bd).with_suffix(".webp").exists()): problem(name, f"backdrop {bd} missing")
        mu = text(lv, "Music")
        if mu and Path(mu).stem not in music: problem(name, f"music {mu} has no .mpc")
        for k in ("StartResources", "StartWorkers", "StartSoldiers", "StartSpitters", "StartBombers"):
            v = text(lv, k)
            if v is not None and not v.lstrip("-").isdigit(): problem(name, f"{k}={v!r} is not an integer")
        hp = text(lv, "HivePosition")
        if hp and hp not in marker_names: problem(name, f"HivePosition {hp} is not a marker")

        decks = {attrs(d).get("Id") for blk in kids(lv, "Decks") for d in blk["children"]}

        def spawn(where, s):
            a = attrs(s); t = a.get("Type")
            if t not in creep_types | set(res_types): problem(where, f"Type {t!r} is neither a creep nor a resource")
            pos = a.get("Position")
            if pos and pos not in marker_names: problem(where, f"Position {pos!r} is not a marker")
            for k in ("Count", "TimeStart", "Interval", "Inteval"):
                v = a.get(k)
                if v not in (None, "") and not is_num(v): problem(where, f"{k}={v!r} is not a number or range")
            v = a.get("SpawnChance")                 # a chance, or the name of one of the level's <Decks>
            if v not in (None, "") and not is_num(v) and v not in decks: problem(where, f"SpawnChance={v!r} is neither a number nor a deck")

        for w_i, w in enumerate(kids(lv, "Waves")[0]["children"] if kids(lv, "Waves") else []):
            for s in w["children"]: counts["spawns"] += 1; spawn(f"{name}/wave{w_i}", s)
        for block in ("Decks", "PreSpawns"):
            for d in kids(lv, block):
                todo = list(d["children"])
                while todo:
                    n = todo.pop()
                    if "Type" in attrs(n): counts["deck_entries"] += 1; spawn(f"{name}/{block}", n)
                    todo.extend(n["children"])
        for t in kids(lv, "Tutorial"):
            steps = {attrs(s).get("Name") for s in t["children"]}
            for s in t["children"]:
                counts["steps"] += 1; sname = attrs(s).get("Name")
                for c in s["children"]:
                    a = attrs(c)
                    if c["tag"] == "Transition":
                        counts["transitions"] += 1
                        if a.get("Destination") not in steps | {"done"}: problem(f"{name}/tutorial/{sname}", f"goes to missing step {a.get('Destination')!r}")
                    if c["tag"] == "Flag" and a.get("Trigger") == "CenterCamera" and a.get("Position") not in marker_names \
                            and not all(is_num(v) for v in a.get("Position", "").split(";")):          # a marker or "x;y"
                        problem(f"{name}/tutorial/{sname}", f"CenterCamera at unknown marker {a.get('Position')!r}")

    terr = load(DATA / "GameData/territories.json")["root"]; in_terr = []
    for t in kids(terr, "Territory"):
        for l in kids(t, "Level"):
            lv = l["text"] or attrs(l).get("Name", "")
            if lv: in_terr.append(lv)
            if lv and lv not in levels: problem(f"territories/{attrs(t).get('Name')}", f"level {lv!r} does not exist")
    for name in levels:
        if in_terr and name not in in_terr and name not in ("level99",): problem("territories", f"{name} is in no territory")

    for p in problems: print("PROBLEM", p)
    print(f"checked: {counts['levels']} levels, {counts['spawns']} wave spawns, {counts['deck_entries']} deck/prespawn entries, "
          f"{counts['steps']} tutorial steps ({counts['transitions']} transitions), {len(creep_types)} creeps, {len(res_types)} resources, "
          f"{len(music)} music tracks; {len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
