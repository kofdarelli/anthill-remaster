"""Export what the port needs from a loaded level, read from the original's own objects in the oracle.

  .venv/Scripts/python.exe -B tools/oracle/export_level.py level11 [level0 ...]   -> data/levels/<level>.json

The level geometry lives in the compact scene file (Levels/levels.bin), whose layout is positional and
only defined by the code that walks it; rather than re-implement that walker first, this tool lets the
original load the level and reads the result (evidence B):
  markers   imf::Level+0x44: std::map<string, fpVector2> (fixed points, e.g. "hive")
  areas     imf::Level+0x5c: std::map<string, fpRect> (spawn areas: GetPosition picks a random point inside,
            x = NextFp(x, x + w), then y = NextFp(y, y + h))
  pathfinder  the arguments of imf::PathFinder::Init (world rect, obstacle polygons, depth, float)
  random    the shared imf::Randomizer (MathTools::pRandomizer; w at +4, z at +8) when imf::Level::Level
            starts, and when the first in-game Simulator::Update starts, so a port can start from the same
            state (the original seeds it once at boot from the clock; menus draw from it before a level).
"""
import json, struct, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import boot, emu, record
from unicorn import UC_HOOK_CODE
from unicorn.arm_const import UC_ARM_REG_SP

OUT = emu.ROOT / "data/levels"


def rb_tree(E, header):
    """In-order nodes of a gnustl std::map whose header (_Rb_tree_impl node) is at `header`."""
    out = []
    def walk(n):
        if not n: return
        walk(E.r32(n + 8)); out.append(n); walk(E.r32(n + 12))
    walk(E.r32(header + 4))
    return out


def polygon(E, p):
    b, e = E.r32(p + 0x14), E.r32(p + 0x18)
    raw = bytes(E.uc.mem_read(b, e - b)) if 0 <= e - b < 1 << 16 else b""
    return [list(struct.unpack_from("<ff", raw, i)) for i in range(0, len(raw), 8)]


def int_vec_map(E, header):
    """gnustl std::map<int, fpVector2> given the address of its header node -> {key: [x, y]}."""
    return {E.r32(n + 0x10): [record.f32(E, n + 0x14), record.f32(E, n + 0x18)] for n in rb_tree(E, header)}


def pathfinder(E, pf):
    """imf::PathFinder after the level's Init and GenerateDirectionsToGoals: goal positions (map at +0x44)
    and the quadtree from +0x18. QuadNode: +0x08..+0x14 children (x<cx,y<cy / x>=cx,y<cy / x<cx,y>=cy /
    x>=cx,y>=cy), +0x18 min, +0x20 max, +0x28 centre, +0x30 overlapped (blocked), +0x31 split,
    +0x38 depth, +0x40 id, +0x4c map goal -> direction (only some leaves)."""
    nodes = []
    def walk(n):
        i = len(nodes); nodes.append(None)
        b = bytes(E.uc.mem_read(n + 0x30, 2))
        d = {"id": E.r32(n + 0x40), "min": [record.f32(E, n + 0x18), record.f32(E, n + 0x1c)],
             "max": [record.f32(E, n + 0x20), record.f32(E, n + 0x24)], "c": [record.f32(E, n + 0x28), record.f32(E, n + 0x2c)],
             "blocked": b[0], "depth": E.r32(n + 0x38)}
        if b[1]: d["kids"] = [walk(E.r32(n + o)) for o in (8, 0xc, 0x10, 0x14)]
        else:
            dirs = int_vec_map(E, n + 0x50)
            if dirs: d["dirs"] = dirs
        nodes[i] = d
        return i
    walk(E.r32(pf + 0x18))
    return {"goals": int_vec_map(E, pf + 0x48), "nodes": nodes}


def rand_state(E):
    r = E.r32(E.sym["_ZN3imf9MathTools11pRandomizerE"]); return {"w": E.r32(r + 4), "z": E.r32(r + 8)}


def export(g, level):
    E = g.E; cap = {}
    def at(name, fn):
        a = E.sym[name]; return E.uc.hook_add(UC_HOOK_CODE, lambda uc, addr, size, _: fn(uc), begin=a, end=a)
    hooks = [
        at("_ZN3imf5LevelC1ERKNS_16SystemComponentsERKSsS5_RNS_14TutorialSystemE", lambda uc: cap.setdefault("rand_level_ctor", rand_state(E))),
        at("_ZN3imf5LevelC2ERKNS_16SystemComponentsERKSsS5_RNS_14TutorialSystemE", lambda uc: cap.setdefault("rand_level_ctor", rand_state(E))),
        at("_ZN3imf9Simulator6UpdateERKNS_8GameTimeE", lambda uc: cap.setdefault("rand_first_update", rand_state(E)) if g.state == 4 else None),
        at("_ZN3imf10PathFinder4InitERKNS_6fpRectERKSt6vectorINS_7PolygonESaIS5_EEif", lambda uc: cap.setdefault("pf_init", dict(
            rect=[record.f32(E, uc.reg_read(emu.REGS[1]) + 4 * i) for i in range(4)],
            polygons=[polygon(E, p) for p in range(E.r32(uc.reg_read(emu.REGS[2])), E.r32(uc.reg_read(emu.REGS[2]) + 4), 0x40)],
            depth=uc.reg_read(emu.REGS[3]), arg_float=record.f32(E, uc.reg_read(UC_ARM_REG_SP)))) ),
    ]
    E.uc.ctl_flush_tb()
    g.start_level(level); g.sim = None
    while g.state != 4 or not g.sim: g.step()
    for h in hooks: E.uc.hook_del(h)
    lv = E.r32(g.sim + 4)
    markers = {record.std_str(E, n + 0x10): [record.f32(E, n + 0x14), record.f32(E, n + 0x18)] for n in rb_tree(E, lv + 0x44)}
    areas = {record.std_str(E, n + 0x10): [record.f32(E, n + 0x14 + 4 * i) for i in range(4)] for n in rb_tree(E, lv + 0x5c)}
    decks = {}
    for n in rb_tree(E, lv + 0x2c):
        d = E.r32(n + 0x14)
        cards = lambda b, e: [[E.r32(p) & 0xFF, record.f32(E, p + 4)] for p in range(b, e, 8)]
        decks[record.std_str(E, n + 0x10)] = {"cards": cards(E.r32(d + 16), E.r32(d + 20)),
                                              "after_load": cards(E.r32(d + 4), E.r32(d + 8)), "total_after_load": record.f32(E, d)}
    pf = pathfinder(E, E.r32(g.sim + 8))
    ss = E.r32(g.sim + 0x20)
    entry = lambda p: [E.r32(p), record.std_str(E, p + 4), record.std_str(E, p + 8)] + [record.f32(E, p + 12 + 4 * i) for i in range(3)]
    # SpawnSystem: +0x0c waves (0x10 each), +0x24 due entries, +0x34 queue (a binary heap, earliest time first), +0x44 time
    queue = [entry(p) for p in range(E.r32(ss + 0x34), E.r32(ss + 0x38), 0x18)]
    due = [entry(p) for p in range(E.r32(ss + 0x24), E.r32(ss + 0x28), 0x18)]
    waves = [[record.std_str(E, p)] + [E.r32(p + 4)] + [record.f32(E, p + 8), record.f32(E, p + 12)] for p in range(E.r32(ss + 0xc), E.r32(ss + 0x10), 0x10)]
    return {"level": level, "markers": markers, "areas": areas, "decks": decks, "spawn_waves": waves,
            "spawn_time_after_first_update": record.f32(E, ss + 0x44), "wave_index": E.r32(ss + 0x48),
            "spawn_queue_heap": queue, "spawn_due_after_first_update": due, "pathfinder_tree": pf, **cap}


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for level in sys.argv[1:]:
        g = boot.Game()
        while not g.menus or g.frame < 300: g.step()
        d = export(g, level)
        (OUT / f"{level}.json").write_text(json.dumps(d, indent=1) + "\n", encoding="utf-8")
        print(level, len(d["markers"]), "markers,", len(d["areas"]), "areas,", len(d.get("pf_init", {}).get("polygons", [])), "obstacles;",
              "random at Level::Level", d.get("rand_level_ctor"), "at first update", d.get("rand_first_update"))


if __name__ == "__main__":
    main()
