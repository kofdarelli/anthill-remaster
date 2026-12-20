"""A pinch in the level's first frames, then the same pinch once the level's LoadingMenu is gone (PORT.md, "The
pinch gate"): Ingame::Input hands the input to the overlay (Ingame+0x50) on level frames 0-53, so the first pinch
zooms nothing; the second (from frame 60) zooms out. The camera's zoom is written into the rows' stats ("zoom").

  .venv/Scripts/python.exe -B tools/oracle/play.py level21 --every 1 --script pinch_start --out level21.pinch_start
"""
import struct


def _zoom(bot):
    g = bot.g; E = g.E
    cam = E.r32(g.world + 0x5c)
    return round(struct.unpack("<f", bytes(E.uc.mem_read(cam + 0x30, 4)))[0], 5)


def play(bot):
    snap = bot.snap
    def snap2():
        bot.stats["zoom"] = _zoom(bot); snap()
    bot.snap = snap2
    bot.step(1)
    bot.pinch((240, 160), 110, 45)      # frames 1-22: held back by the loading menu
    while bot.frame < 60: bot.step()
    bot.pinch((240, 160), 110, 45)      # frames 60-81: zooms out
    bot.step(30)
