"""Level 0 (the tutorial level), played the way the tutorial asks.

Written as one handler per tutorial step (step names and signals are those of the <Tutorial> in
data/xml/LevelData/level0.json), so it can pick up from whatever step the game is in. Positions come
from the running game (hive and food spots); only the camera gestures use fixed screen points.
"""

from play import Timeout

S = {"fed": set()}   # what earlier steps learned: the hive, the two food spots, which spots have a worker trail


def feed(bot):
    """A worker trail to every food spot that is still there. Spots run out (a dead beetle's body) or
    stay (aphids); the tutorial has the first trail deleted, so its spot needs a new one later."""
    spots = bot.resource_spots()
    S["fed"] &= set(spots)
    for k, pos in sorted(spots.items()):
        if k not in S["fed"]:
            S["fed"].add(k)                          # tried once, whether or not the game takes the trail
            try: bot.trail(bot.hive(), pos, "worker")
            except Timeout: pass                     # e.g. a spot right next to the hive: no trail menu opens
            bot.step(30)


def scroll(bot):
    # "scrolled" counts the camera's total movement: drag back and forth until it fires.
    for k in range(6):
        a, b = ((100, 150), (300, 200)) if k % 2 == 0 else ((300, 200), (100, 150))
        bot.drag(a, b, steps=30); bot.step(10)
        if bot.tut() != "scroll": return


def zoom(bot):
    bot.pinch((240, 160), 40, 120); bot.step(10)


def do_path(bot):
    bot.wait(3.5)                                    # FreezeSimulatorInput lifts at 2 s; the camera recentres on the hive
    S["hive"] = bot.hive(); spots = bot.resource_spots()
    S["ids"] = sorted(spots); S["res1"], S["res2"] = (spots[k] for k in S["ids"])
    bot.trail(S["hive"], S["res1"], "worker"); S["fed"].add(S["ids"][0])


def do_trail_menu(bot):                              # only reached if the trail menu is open without a choice
    bot.trail_button("worker")


def do_build_worker(bot):                            # "worker_bought" once a whole group of larvae is bought
    bot.buy("worker", cost=5); bot.wait(0.3)


def deleting_trails2(bot):
    bot.wait(2)
    h, r = S["hive"], S["res1"]
    bot.select_trail(((h[0] + r[0]) / 2, (h[1] + r[1]) / 2))


def deleting_trails3(bot):
    bot.trail_button("button_delete"); S["fed"].discard(S["ids"][0])


def do_build_worker2(bot):
    bot.wait(2); bot.trail(bot.hive(), S["res2"], "worker"); S["fed"].add(S["ids"][1])


def do_build_soldier2(bot):
    bot.wait(2); hs = bot.screen(*bot.hive())
    bot.drag(hs, (hs[0] + 10, hs[1] - 70), steps=25)            # a short trail for soldiers, away from the food
    bot.trail_button("soldier")


def do_build_soldier4(bot):
    feed(bot); bot.buy("soldier", cost=10, seconds=240); bot.wait(0.3)


def fight(bot):
    """After the tutorial (and during 'interlude'): keep the food coming, spend it on soldiers until the level ends."""
    feed(bot)
    if bot.resources() >= 10: bot.buy("soldier")
    bot.wait(1)


STEPS = {"scroll": scroll, "zoom": zoom, "do_path": do_path, "do_trail_menu": do_trail_menu,
         "do_build_worker": do_build_worker, "deleting_trails2": deleting_trails2, "deleting_trails3": deleting_trails3,
         "deleting_trails4": deleting_trails2, "do_build_worker2": do_build_worker2, "do_build_soldier2": do_build_soldier2,
         "do_build_soldier4": do_build_soldier4, "interlude": fight, "": fight, "done": fight}
NEXT = {"the_basics", "the_hive", "deleting_trails1", "do_build_soldier", "do_build_soldier1", "do_build_soldier3",
        "more_and_more", "pre_exit", "pre_exit2", "exit", "clean up", "good job"}


def play(bot, max_minutes=15):
    while bot.ended is None:
        done = [f for f, sig in bot.signals if sig == "wavesDone"]
        if done and bot.frame > done[0] + 60 * 60: raise RuntimeError("all waves done a minute ago, but no game-over screen")
        if bot.frame > max_minutes * 3600: raise RuntimeError(f"level 0 did not end within {max_minutes} min of game time")
        s = bot.tut()
        if s in NEXT:
            if bot.g.menu_items().get("button_close", (0, 0, 0))[2]: bot.next()
            else: bot.step(5)                        # the message (and its button) is still sliding in
        elif s in STEPS: STEPS[s](bot)
        else: bot.step(5)                            # pre_welcome, welcome: timed steps


def after(bot):
    """The level-won screen: press Continue until the campaign menus are back. While the score is still
    counting up, the first press only finishes the count (GameWonMenu::FinalizeScore); the next one leaves."""
    if not bot.ended or bot.ended[1] != "won": return
    bot.wait(1)
    bot.stats["end_screen_buttons"] = sorted(k for k, v in bot.g.menu_items().items() if v[2])
    for _ in range(4):
        bot.item("button_continue")
        try: bot.until(lambda: bot.g.state == 1, 2, "the campaign menus"); return
        except Exception as ex:
            if type(ex).__name__ != "Timeout": raise
    raise RuntimeError("Continue did not lead back to the campaign menus")
