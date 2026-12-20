"""Level 1 as scripts/level1.py plays it (buy bombers, send them at the enemy closest to the hive), with the bomber's
Burn upgrade owned: SessionSystem::HasUpgrade answers yes for "bomber_upgrade2" only (a fresh profile owns nothing),
so ProjectileDefinitionTable::UpdateOverrides gives bomber_bomb / bomber_bomb_small their burner follow-ups when the
level is made. The hive is kept alive as scripts/immortal_hive.py does, so the bombing goes on.

  .venv/Scripts/python.exe -B tools/oracle/play.py level1 --script level1_burn --out level1.burn
Port: ANTHILL_UPGRADES=bomber_upgrade2 ANTHILL_IMMORTAL_HIVE=1 replay_play.gd -- level1 <frames> touches level1.burn
"""
import importlib.util, os
from pathlib import Path
import record

_spec = importlib.util.spec_from_file_location("script_level1_base", Path(__file__).parent / "level1.py")
base = importlib.util.module_from_spec(_spec); _spec.loader.exec_module(base)
OWNED = ("bomber_upgrade2",)
SECONDS = float(os.environ.get("ANTHILL_PLAY_SECONDS", "120"))


def before(bot):
    E = bot.E
    bot._tut_off = 0x1c   # TutorialSystem+0x1c, the current step (the search for the first string finds a stray one here)
    E.replace("_ZNK3imf13SessionSystem10HasUpgradeERKSs", lambda e: 1 if record.std_str(e, e.arg(1)) in OWNED else 0)


def play(bot):
    g, E = bot.g, bot.E
    step = g.step

    def step_and_heal():
        step()
        if g.sim:
            for p in range(E.r32(g.sim + 0x64), E.r32(g.sim + 0x68), 4):
                h = E.r32(p)
                E.uc.mem_write(h + 0x4C, bytes(E.uc.mem_read(h + 0x48, 4)))
    g.step = step_and_heal
    while bot.ended is None and bot.frame < SECONDS * 60:
        s = bot.tut()
        if s in base.NEXT:
            if g.menu_items().get("button_close", (0, 0, 0))[2]: bot.next()
            else: bot.step(5)
        elif s in base.STEPS: base.STEPS[s](bot)
        else: bot.step(5)
