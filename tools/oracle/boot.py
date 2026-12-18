"""Bring the original game code up in the oracle, step by step, as far as it goes.

  .venv/Scripts/python.exe -B tools/oracle/boot.py

Step 1: static constructors of the game's own source files (imf).
Step 2: imf::FileHandler::Initialize with the fake Godot file layer (godot.py).
Step 3: load GameData through the original loaders (CreepDefinitionTable::LoadDefinitions and the others).
"""
import sys, time
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import emu, godot
from unicorn.arm_const import UC_ARM_REG_C1_C0_2, UC_ARM_REG_FPEXC


def new_emu():
    E = emu.Emu(); u = E.uc
    u.reg_write(UC_ARM_REG_C1_C0_2, u.reg_read(UC_ARM_REG_C1_C0_2) | (0xF << 20)); u.reg_write(UC_ARM_REG_FPEXC, 0x40000000)
    G = godot.Godot(E); return E, G


def std_string(E, s):
    """A guest gnustl std::string holding s (the object is 4 bytes: a pointer to the characters)."""
    obj = E.malloc(16); E.call("_ZNSsC1EPKcRKSaIcE", obj, E.put(s), E.malloc(4)); return obj


def read_std_string(E, obj):
    c = E.r32(obj); n = E.r32(c - 12); return bytes(E.uc.mem_read(c, n)).decode("utf8", "replace") if n else ""


def static_init(E, only=None):
    """Run the .init_array constructors (all, or only those whose name contains one of `only`)."""
    T = E.T; ran, failed = [], []
    for i in range(0, T.get(27, 0), 4):
        f = E.r32(T[25] + i)
        if f in (0, 0xFFFFFFFF): continue
        nm = E.addr_name.get(f & ~1, hex(f))
        if only and not any(k in nm for k in only): continue
        try: E.call(f); ran.append(nm)
        except Exception as ex: failed.append((nm, str(ex)[:160]))
    return ran, failed


def main():
    t0 = time.time(); E, G = new_emu()
    ran, failed = static_init(E)
    print(f"static constructors: {len(ran)} ran, {len(failed)} failed")
    for nm, why in failed[:15]: print("   failed:", nm, why)
    E.call("_ZN3imf11FileHandler10InitializeERKSs", std_string(E, ""))
    print("FileHandler::Initialize done; prefixes:", [G.gstring(E.r32(E.T.get(3)) and 0) for _ in ()] or "ok")
    for cls, path in (("CreepDefinitionTable", "GameData/creeps.xml"), ("ResourceDefinitionTable", "GameData/resources.xml"),
                      ("UpgradeDefinitionTable", "GameData/upgrades.xml"), ("TerritoryDefinitionTable", "GameData/territories.xml")):
        err = std_string(E, ""); fn = f"_ZN3imf{len(cls)}{cls}15LoadDefinitionsERKSsRSs"
        try:
            r = E.call(fn, std_string(E, path), err)[0]
            print(f"{cls}::LoadDefinitions({path}) -> {r}, error text {read_std_string(E, err)!r}")
        except Exception as ex: print(f"{cls}: stopped: {ex}")
    print("files:", [l for l in E.log if l.startswith(("open", "missing"))][:10])
    print("Godot virtuals used:", G.used); print("errors:", E.errors[:10]); print(f"{time.time() - t0:.1f} s")


if __name__ == "__main__":
    main()
