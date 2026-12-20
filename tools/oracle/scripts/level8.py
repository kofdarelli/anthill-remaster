"""Level 8 with no ants bought: the tutorial's two Next taps (they lift FreezeSpawnSystem), then the waves run
until the level is lost or 420 s pass. Brings the terror bugs (Suicide) and AA bugs (FaceTarget, AttackSimultaneous)."""

from play import Timeout


def play(bot):
    for _ in range(2):
        bot.next()
    try:
        bot.until(lambda: bot.ended is not None, 420, "the level's end")
    except Timeout:
        pass
