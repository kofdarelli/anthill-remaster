"""Any level: press the tutorial's Next whenever it shows, nothing else, and after every frame the hive's hit points
are put back to its maximum (GameObject +0x4C = +0x48), so the waves keep coming with no defence (used to record the
bomber bugs). A port replay must do the same: replay_play.gd with ANTHILL_IMMORTAL_HIVE=1."""

import os, struct

SECONDS = float(os.environ.get("ANTHILL_PLAY_SECONDS", "200"))


def play(bot):
    g, E = bot.g, bot.E
    step = g.step

    def step_and_heal():
        step()
        if g.sim:
            n0, n1 = E.r32(g.sim + 0x64), E.r32(g.sim + 0x68)
            for p in range(n0, n1, 4):
                h = E.r32(p)
                E.uc.mem_write(h + 0x4C, bytes(E.uc.mem_read(h + 0x48, 4)))
    g.step = step_and_heal
    while bot.ended is None and bot.frame < SECONDS * 60:
        if g.menu_items().get("button_close", (0, 0, 0))[2]:
            bot.item("button_close"); bot.step(30)
        else:
            bot.step(5)
