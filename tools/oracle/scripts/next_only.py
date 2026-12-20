"""Any level: only the tutorial's Next button, whenever it shows; no trails, no ants bought. The spawn system runs once
the tutorial lifts FreezeSpawnSystem, so the level's waves come (used to record the bomber bugs: play.py --script)."""

import os

SECONDS = float(os.environ.get("ANTHILL_PLAY_SECONDS", "200"))


def play(bot):
    while bot.ended is None and bot.frame < SECONDS * 60:
        if bot.g.menu_items().get("button_close", (0, 0, 0))[2]:
            bot.item("button_close"); bot.step(30)
        else:
            bot.step(5)
