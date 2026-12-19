"""Compare an oracle event trace (tools/oracle/trace_events.py) with the port's (tests/replay.gd, ANTHILL_TRACE=from:to)
frame by frame: per creep its machine inputs and instructions, and the number of random draws and the randomizer state.

    python -I tools/compare_events.py build/oracle/level3.ev.jsonl build/port/level3.trace.jsonl [--ids 11,28] [--all]

Prints the first frames that differ (all with --all), with both sides' entries.
"""
import json, sys
from pathlib import Path


def load(p):
    return {r["f"]: r for r in map(json.loads, Path(p).read_text(encoding="utf-8").splitlines())}


STATES = set("""FollowPath StraightenDirector RandomDirector RandomTerritoryDirector WobblyDirector MoveTarget MoveForward
MoveForwardTarget FaceTarget TurnLeft TurnRight GatherResource SubGatherResource FindResource FindEnemyToFleeFrom
FindPreferredEnemy FindNewPreferredEnemy FindPreferredEnemyInTerritory FindClosestHive FindClosestResource FindAttacker Flee
Attack AttackSimultaneous Suicide FlyBomb FlyHome Idle HoldTerritory ShieldAttack ShieldDone AttackedSwitchToCreep
FlyWobblyDirector FlyTarget FlyLeft FlyRight SpawnCreeps""".split())
PORT_NAMES = {"RandomTurnLeft": "TurnLeft", "RandomTurnRight": "TurnRight"}


def draws(r):   # Simulator::Aim draws from a copy of the randomizer: not counted
    return [e[2] for e in r["ev"] if e[1] == "rand" and e[2].split()[-1] not in ("Aim", "NextFp", "Next")]


def per_creep(r, ids):
    out = {}
    for cid, what, d in r["ev"]:
        if what == "rand" or (ids and cid not in ids) or cid == -1: continue
        d = PORT_NAMES.get(d, d)
        if what == "fn" and d not in STATES: continue
        out.setdefault(cid, []).append(("" if what == "fn" else "!") + d)
    return out


def main():
    a, b = load(sys.argv[1]), load(sys.argv[2])
    ids = {int(x) for x in sys.argv[sys.argv.index("--ids") + 1].split(",")} if "--ids" in sys.argv else None
    shown = 0
    for f in sorted(set(a) & set(b)):
        ra, rb = a[f], b[f]
        na = len(draws(ra)); nb = len(draws(rb))
        ca, cb = per_creep(ra, ids), per_creep(rb, ids)
        bad = [k for k in sorted(set(ca) | set(cb)) if ca.get(k) != cb.get(k)]
        if bad or na != nb or ra["rng"] != rb["rng"]:
            print(f"frame {f}: draws oracle {na} port {nb}; rng {'equal' if ra['rng'] == rb['rng'] else 'DIFFERS'}")
            for k in bad:
                print(f"  creep {k}\n    oracle {ca.get(k)}\n    port   {cb.get(k)}")
            if na != nb:
                print("  oracle draws:", draws(ra))
            shown += 1
            if shown >= (1000 if "--all" in sys.argv else 3): break
    if not shown: print(f"{len(set(a) & set(b))} common frames: equal")


if __name__ == "__main__":
    main()
