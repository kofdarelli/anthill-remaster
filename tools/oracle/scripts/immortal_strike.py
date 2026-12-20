"""Any level: the hive kept alive as scripts/immortal_hive.py does (+0x4C put back to +0x48 after every frame), the
tutorial's Next pressed whenever it shows, and the ant bomber used: one bought whenever the food allows, airstrikes
sent at the anti-air bug when there is one (the camera is dragged towards it while it is off the screen), else at
the enemy closest to the hive. Made to record the AA bug (FaceTarget, AttackSimultaneous: it only shoots at flyers)
and the terror bug in the later waves. Port: replay_play.gd with ANTHILL_IMMORTAL_HIVE=1.

  ANTHILL_PLAY_SECONDS=300 .venv/Scripts/python.exe -B tools/oracle/play.py level8 --script immortal_strike --out level8.strike
"""
import importlib.util, os
from pathlib import Path
from play import Timeout

_spec = importlib.util.spec_from_file_location("script_level1_base", Path(__file__).parent / "level1.py")
base = importlib.util.module_from_spec(_spec); _spec.loader.exec_module(base)
SECONDS = float(os.environ.get("ANTHILL_PLAY_SECONDS", "300"))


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
        items = g.menu_items()
        if items.get("button_close", (0, 0, 0))[2]:
            bot.item("button_close"); bot.step(30); continue
        if bot.resources() >= 30 and items.get("button_bomber", (0, 0, 0))[2]:
            bot.item("button_bomber"); bot.step(10)
        aa = [c for c in base.enemies(bot) if c[1] == "aabug"]
        if aa:
            s = bot.screen(aa[0][2], aa[0][3])
            if base.strike_at(bot, (aa[0][2], aa[0][3])):
                bot.wait(1); continue
            dx = max(-150, min(150, (s[0] - 240) * 0.6)); dy = max(-100, min(100, (s[1] - 160) * 0.6))
            bot.drag((240 + dx / 2, 160 + dy / 2), (240 - dx / 2, 160 - dy / 2)); bot.step(10); continue
        base.strike_closest(bot)
        bot.wait(1)
