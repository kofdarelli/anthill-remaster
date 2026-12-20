"""Any level: press the tutorial's Next whenever it shows, keep a worker trail to the closest food, and keep soldier
trails towards the enemy closest to the hive (a short trail, 150 along that way, so its end stays on screen), buying
soldiers whenever the food allows. Enough to keep the hive alive long enough for later waves (the bomber bugs)."""

import math, os
from play import Timeout

SECONDS = float(os.environ.get("ANTHILL_PLAY_SECONDS", "300"))
S = {"food": None, "last_soldier": -10**9}


def enemies(bot):
    return [(c[2], c[3]) for c in bot.entities()[0] if c[1] not in ("bunker", "worker", "soldier", "spitter", "bomber", "worker_group")]


def toward(h, p, d):
    dx, dy = p[0] - h[0], p[1] - h[1]; n = math.hypot(dx, dy) or 1.0
    return (h[0] + dx / n * min(d, n), h[1] + dy / n * min(d, n))


def play(bot):
    while bot.ended is None and bot.frame < SECONDS * 60:
        if bot.g.menu_items().get("button_close", (0, 0, 0))[2]:
            bot.item("button_close"); bot.step(30); continue
        h = bot.hive()
        spots = bot.resource_spots()
        if spots and S["food"] not in spots:
            k = min(spots, key=lambda k: math.dist(h, spots[k])); S["food"] = k
            try: bot.trail(h, toward(h, spots[k], 150), "worker")
            except Timeout: pass
            bot.step(30)
        es = enemies(bot)
        if es and bot.frame - S["last_soldier"] > 20 * 60:
            S["last_soldier"] = bot.frame
            e = min(es, key=lambda p: math.dist(h, p))
            try: bot.trail(h, toward(h, e, 150), "soldier")
            except Timeout: pass
            bot.step(30)
        if bot.resources() >= 10:
            try: bot.buy("soldier", seconds=2)
            except Timeout: pass
        bot.step(30)
