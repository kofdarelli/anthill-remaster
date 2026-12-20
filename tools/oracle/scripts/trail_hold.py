"""Level 0 played as tools/oracle/scripts/level0.py does up to the "clean up" step ("Victory! Now quickly draw worker
trails to collect the corpses!"), then what a player does who presses and HOLDS the handle while the hill has no
trail waiting there (here: just after a trail cancelled on its pop-up, while it retracts, longer than the 0.2 s a
finger needs to become a hold):

  1. a long trail from the handle, cancelled on its pop-up (it retracts for about 0.3 s);
  2. at once a press on the handle, held still 40 frames (a hold: TrailSimulator's hold part selects the nearest
     creep trail within 24, and every trail starts at the hill), then a drag away: nothing is drawn;
  3. a drag from the handle again: still nothing (no build trail while a trail is selected, PostUpdate);
  4. a tap on the handle: the tap clears the selection, the next PostUpdate starts a new build trail;
  5. a drag from the handle and the Worker button: a worker trail.

  .venv/Scripts/python.exe -B tools/oracle/play.py level0 --every 1 --script trail_hold --out level0.trail_hold
"""
import importlib.util
from pathlib import Path

_spec = importlib.util.spec_from_file_location("script_level0_base", Path(__file__).parent / "level0.py")
L0 = importlib.util.module_from_spec(_spec); _spec.loader.exec_module(L0)


def hold_then_drag(bot, a, b, hold=40, steps=25):
    bot.touch("Began", a); bot.step(hold)
    for k in range(1, steps + 1):
        bot.touch("Moved", (a[0] + (b[0] - a[0]) * k / steps, a[1] + (b[1] - a[1]) * k / steps)); bot.step()
    bot.touch("Ended", b); bot.step()


def play(bot, max_minutes=15):
    while bot.tut() != "clean up":
        if bot.frame > max_minutes * 3600: raise RuntimeError("no clean up step")
        s = bot.tut()
        if s in L0.NEXT:
            if bot.g.menu_items().get("button_close", (0, 0, 0))[2]: bot.next()
            else: bot.step(5)
        elif s in L0.STEPS: L0.STEPS[s](bot)
        else: bot.step(5)
    bot.wait(2)
    hs = bot.screen(*bot.hive())
    far = (hs[0] - 90, hs[1] + 40)
    bot.stats["clean_up_frame"] = bot.frame
    bot.drag(hs, (hs[0] - 150, hs[1] + 60), steps=25)        # 1. a long trail, cancelled
    bot.until(lambda: "cancel" in bot.g.trail_buttons(), 3, "the trail menu"); bot.step(10)
    bot.trail_button("cancel")
    hold_then_drag(bot, hs, far)                            # 2. held on the handle, then dragged
    bot.step(30)
    bot.drag(hs, far, steps=25)                             # 3. dragged again
    bot.step(30)
    bot.tap(*hs)                                            # 4. a tap on the handle
    bot.step(20)
    bot.trail(bot.hive(), (bot.hive()[0] - 180, bot.hive()[1] + 80), "worker")   # 5. a worker trail
    bot.step(120)
