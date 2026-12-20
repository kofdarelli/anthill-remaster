"""Level 1 (the bomber tutorial), played the way the tutorial asks: buy a bomber, tap to send it, tap the ladybug.

After the tutorial the bombers are sent at the enemy closest to the hive whenever one is home, and more are bought.
Every airstrike is a tap the trail input does not take (Simulator::Input -> TryOrderAirstrike, 10 above the tap).
"""

from play import Timeout

ON_SCREEN = lambda p: 20 <= p[0] <= 460 and 40 <= p[1] <= 280   # away from the toolbar and the screen's edges


def enemies(bot):
    creeps = bot.entities()[0]
    return [c for c in creeps if c[1] not in ("worker", "soldier", "spitter", "bomber")]


def strike_at(bot, pos):
    """Tap the world point 10 below pos (the bomber's target is 10 above the tap), if it is on the screen."""
    p = bot.screen(pos[0], pos[1])
    q = bot.screen(pos[0], pos[1] + 10)
    if ON_SCREEN(q):
        bot.tap(*q); return True
    if ON_SCREEN(p):
        bot.tap(*p); return True
    return False


def strike_closest(bot):
    h = bot.hive(); es = enemies(bot)
    es.sort(key=lambda c: (c[2] - h[0]) ** 2 + (c[3] - h[1]) ** 2)
    for c in es:
        if strike_at(bot, (c[2], c[3])): return True
    return False


def do_build_bomber(bot):
    bot.buy("bomber", 30); bot.step(10)


def do_bombing(bot):
    h = bot.hive()
    if not strike_closest(bot):
        strike_at(bot, (h[0] + 150, h[1] - 100))
    bot.step(10)


def death_from_above(bot):
    lb = [c for c in enemies(bot) if c[1] == "ladybug"]
    if lb and strike_at(bot, (lb[0][2], lb[0][3])): bot.wait(2)
    else: bot.step(10)


def fight(bot):
    if bot.resources() >= 30: bot.buy("bomber")
    strike_closest(bot)
    bot.wait(1)


STEPS = {"do_build_bomber": do_build_bomber, "do_bombing": do_bombing, "death_from_above": death_from_above,
         "": fight, "done": fight}
NEXT = {"welcome", "intro", "do_bomb_units", "they_live", "they_die", "pre_exit", "exit1"}


def play(bot, max_minutes=6):
    while bot.ended is None:
        if bot.frame > max_minutes * 3600: return          # long enough to compare
        s = bot.tut()
        if s in NEXT:
            if bot.g.menu_items().get("button_close", (0, 0, 0))[2]: bot.next()
            else: bot.step(5)
        elif s in STEPS: STEPS[s](bot)
        else: bot.step(5)
