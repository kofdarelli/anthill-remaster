"""Whole-level oracle: run one level of the original game in the emulated CPU and record it.

  .venv/Scripts/python.exe -B tools/oracle/record.py level11 [seconds=120] [--every 6] [--out NAME]

Boots the original (boot.Game), waits for the menus, picks the level the way the campaign map does
(Menus::StartGame), then steps imf::System::Update at a fixed 1/60 s with no player input. Every
`--every` frames it writes the Simulator's entities to build/oracle/<level>.jsonl:
  {"frame", "t", "creeps": [[id, definition name, x, y, rotation, hp, max hp, radius], ...],
   "other": {"0x58": n, "0x64": [[id, x, y], ...], ...}}
Field offsets were read from the constructors (Entity::Entity, GameObject::GameObject, Creep::Creep):
  Entity +0x0C alive flag, +0x10 id, +0x14/+0x18 position, +0x1C rotation; GameObject +0x44 radius,
  +0x48 max hp, +0x4C hp (Simulator::HitTarget lowers +0x4C; the hive warning shows +0x4C / +0x48); Creep +0x138 CreepDefinition*. Simulator: +0x4C vector<Creep*>, and four
  more entity vectors at +0x58, +0x64, +0x70, +0x7C (resources, hives, ... named as they are identified), and the
  projectiles at +0x94 (Simulator::CreateProjectile pushes onto param_1[0x25]).
Two runs give the same file (checked by --twice): the oracle is deterministic.
"""
import hashlib, json, struct, sys, time
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import boot, emu
from unicorn import UC_HOOK_CODE

OUT = emu.ROOT / "build/oracle"


def f32(E, a): return struct.unpack("<f", struct.pack("<I", E.r32(a)))[0]


def std_str(E, p):
    """A gnustl std::string at p, or "" if p does not hold one."""
    try:
        c = E.r32(p)
        if c < 12: return ""
        n = E.r32(c - 12)
        return bytes(E.uc.mem_read(c, n)).decode("utf8") if 0 < n < 200 else ""
    except Exception: return ""


def vec(E, a):
    b, e = E.r32(a), E.r32(a + 4)
    return [E.r32(b + 4 * i) for i in range((e - b) // 4)] if 0 <= e - b < 1 << 20 else []


def def_name(E, d, cache={}):
    if d not in cache:
        cache[d] = next((s for s in (std_str(E, d + o) for o in range(0, 0x20, 4)) if s and s.isidentifier()), f"def@{d:#x}")
    return cache[d]


def snapshot(E, S):
    creeps = []
    for c in vec(E, S + 0x4C):
        if not E.uc.mem_read(c + 0xC, 1)[0]: continue
        creeps.append([E.r32(c + 0x10), def_name(E, E.r32(c + 0x138)), round(f32(E, c + 0x14), 3), round(f32(E, c + 0x18), 3),
                       round(f32(E, c + 0x1C), 4), round(f32(E, c + 0x48), 3), round(f32(E, c + 0x4C), 3), round(f32(E, c + 0x44), 3)])
    other = {}
    for off in (0x58, 0x64, 0x70, 0x7C, 0x94):                     # 0x94: projectiles (Simulator::CreateProjectile)
        other[f"{off:#x}"] = [[E.r32(o + 0x10), round(f32(E, o + 0x14), 3), round(f32(E, o + 0x18), 3)] for o in vec(E, S + off)
                              if E.uc.mem_read(o + 0xC, 1)[0]]
    return creeps, other


def run(level, seconds, every):
    g = boot.Game(); E = g.E; sim = {}
    a = E.sym["_ZN3imf9Simulator6UpdateERKNS_8GameTimeE"]
    E.uc.hook_add(UC_HOOK_CODE, lambda uc, addr, s, _: sim.__setitem__("p", uc.reg_read(emu.REGS[0])), begin=a, end=a)
    E.uc.ctl_flush_tb()                                          # a hook added late only sees code translated after it
    while not g.menus or g.frame < 300: g.step()
    g.start_level(level); sim.clear()
    while g.state != 4 or "p" not in sim: g.step()               # 4 = in game
    start = g.frame; rows = []; t0 = time.time()
    for i in range(int(seconds * 60)):
        g.step()
        if i % every == 0:
            creeps, other = snapshot(E, sim["p"])
            rows.append({"frame": i, "t": round(i / 60, 4), "creeps": creeps, "other": other})
    return rows, {"level": level, "frames": int(seconds * 60), "ingame_from_frame": start, "seconds_wall": round(time.time() - t0, 1),
                  "godot_errors": g.G.godot_errors, "oracle_errors": E.errors[3:]}


def main():
    level = sys.argv[1]; seconds = float(sys.argv[2]) if len(sys.argv) > 2 and not sys.argv[2].startswith("--") else 120
    every = int(sys.argv[sys.argv.index("--every") + 1]) if "--every" in sys.argv else 6
    # --out NAME: write build/oracle/NAME.jsonl / NAME.json instead of the level's own files (never overwrite those)
    name = sys.argv[sys.argv.index("--out") + 1] if "--out" in sys.argv else level
    OUT.mkdir(parents=True, exist_ok=True)
    rows, info = run(level, seconds, every)
    text = "".join(json.dumps(r, separators=(",", ":")) + "\n" for r in rows)
    (OUT / f"{name}.jsonl").write_text(text, encoding="utf-8")
    info["sha256"] = hashlib.sha256(text.encode()).hexdigest()
    if "--twice" in sys.argv:
        rows2, _ = run(level, seconds, every)
        info["second_run_identical"] = rows2 == rows
    (OUT / f"{name}.json").write_text(json.dumps(info, indent=1) + "\n", encoding="utf-8")
    names = {}
    for r in rows:
        for c in r["creeps"]: names.setdefault(c[1], set()).add(c[0])
    print(f"{level}: {info['frames']} frames ({seconds} s of game) in {info['seconds_wall']} s; {len(rows)} snapshots")
    print("creeps seen:", {k: len(v) for k, v in sorted(names.items())})
    print("most at once:", max(len(r["creeps"]) for r in rows), " sha256", info["sha256"][:16], " twice:", info.get("second_run_identical"))


if __name__ == "__main__":
    main()
