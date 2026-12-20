"""Any level, played by simple rules to record the pieces of play the no-input sweep never reaches: the soldier's
grenades and the spitter's upgrades (shots, slowing, splash), milk larvae carried home (food every second), healing
food (earth) carried to a hurt hive, groups broken up when an enemy bites a carrier (DisbandGroup), and trails drawn
across obstacles.

  ANTHILL_PLAY_SECONDS=240 ANTHILL_OWNED=soldier_upgrade2,spitter_upgrade1 \
    .venv/Scripts/python.exe -B tools/oracle/play.py level19 --script gameplay --out level19.army

Settings (environment):
  ANTHILL_PLAY_SECONDS  game seconds to play (default 240)
  ANTHILL_OWNED         upgrades the profile owns: SessionSystem::HasUpgrade answers yes for these only
  ANTHILL_IMMORTAL      1: the hive's hit points are put back to its maximum after every frame (immortal_hive.py)
  ANTHILL_HIVE_FLOOR    N: after every frame the hive's hit points are raised to N when lower (it stays hurt,
                        so healing food is taken, but lives on)
  ANTHILL_WORKER_TO     resource kinds the worker trails go to first (e.g. milk_larva, earth_pool), else the closest
  ANTHILL_FIGHTERS      ant kinds sent at the enemy closest to the hive (default soldier,spitter)
  ANTHILL_OBSTACLE      1: first draw one trail from the hive straight across the nearest obstacle polygon
The rules: the tutorial's Next whenever it shows; zoom out once; worker trails (at most 2) to the wanted food, a
soldier and a spitter trail to the enemy closest to the hive (drawn again when it dies or moves 150 away); ants bought
whenever the food allows (workers up to 4 per worker trail, at least 8 when a milk larva is wanted). Every snapshot
also gets the hive's hit points and the Player's food per second (+0x18) and generator count (+0x1c).
Port: replay_play.gd -- <level> <frames> touches <name>, with ANTHILL_UPGRADES / ANTHILL_IMMORTAL_HIVE /
ANTHILL_HIVE_FLOOR as here (tools/gameplay_compare.sh).
"""
import json, math, os, struct
from pathlib import Path
import record
from play import Timeout

SECONDS = float(os.environ.get("ANTHILL_PLAY_SECONDS", "240"))
OWNED = tuple(x for x in os.environ.get("ANTHILL_OWNED", "").split(",") if x)
IMMORTAL = os.environ.get("ANTHILL_IMMORTAL") == "1"
FLOOR = float(os.environ.get("ANTHILL_HIVE_FLOOR", "0"))
WORKER_TO = tuple(x for x in os.environ.get("ANTHILL_WORKER_TO", "").split(",") if x)
FIGHTERS = tuple(x for x in os.environ.get("ANTHILL_FIGHTERS", "soldier,spitter").split(",") if x)
OBSTACLE = os.environ.get("ANTHILL_OBSTACLE") == "1"
ANTS = ("worker", "soldier", "spitter", "bomber", "worker_group", "spitter_bunker")
ON = lambda p: 20 <= p[0] <= 460 and 40 <= p[1] <= 270      # away from the toolbar and the screen's edges
S = {"trails": {}, "zoomed": False, "obstacle_done": False}


def before(bot):
    E = bot.E
    bot._tut_off = 0x1c   # TutorialSystem+0x1c, the current step (as scripts/level1_burn.py)
    E.replace("_ZNK3imf13SessionSystem10HasUpgradeERKSs", lambda e: 1 if record.std_str(e, e.arg(1)) in OWNED else 0)


def vec(E, a):
    return [E.r32(p) for p in range(E.r32(a), E.r32(a + 4), 4)]


def f32(E, a):
    return struct.unpack("<f", bytes(E.uc.mem_read(a, 4)))[0]


def resources(bot):
    """[(id, kind, x, y)] of the living resources (Simulator+0x70; the definition's Type at +0x6c -> +4)."""
    E, S_ = bot.E, bot.g.sim
    out = []
    for r in vec(E, S_ + 0x70):
        if not E.uc.mem_read(r + 0xC, 1)[0]: continue
        out.append((E.r32(r + 0x10), record.std_str(E, E.r32(r + 0x6C) + 4), f32(E, r + 0x14), f32(E, r + 0x18)))
    return out


def enemies(bot):
    return [c for c in bot.entities()[0] if c[1] not in ANTS and c[1] != "bunker" and not c[1].endswith("_bunker")]


def visible(bot, name):
    return bot.g.menu_items().get(name, (0, 0, 0))[2]


def end_on_screen(bot, a, b):
    """The point of the line a -> b (world) closest to b that is still on the screen, in screen space."""
    sa, sb = bot.screen(*a), bot.screen(*b)
    if ON(sb): return sb
    for k in range(20, 0, -1):
        p = (sa[0] + (sb[0] - sa[0]) * k / 20, sa[1] + (sb[1] - sa[1]) * k / 20)
        if ON(p): return p
    return None


def centre_on(bot, pt):
    """Drag the camera (from a point away from pt) until pt is near the screen's centre."""
    for _ in range(4):
        s = bot.screen(*pt); dx, dy = s[0] - 240, s[1] - 160
        if abs(dx) < 60 and abs(dy) < 50: return
        dx, dy = max(-100, min(100, dx)), max(-60, min(60, dy))
        bot.drag((240 - dx / 2, 160 - dy / 2), (240 - 3 * dx / 2, 160 - 3 * dy / 2)); bot.step(10)


def lay(bot, kind, target_pos, target_id):
    h = bot.hive(); centre_on(bot, h)
    sh = bot.screen(*h); e = end_on_screen(bot, h, target_pos)
    if e is None or math.hypot(e[0] - sh[0], e[1] - sh[1]) < 60: return False
    before = set(bot.g.trail_buttons())
    bot.drag(sh, e, 25)
    try:
        bot.until(lambda: kind in bot.g.trail_buttons(), 3, f"the trail menu ({kind})")
    except Timeout:
        return False
    bot.step(10)
    x, y = bot.g.trail_buttons()[kind]; bot.tap(*bot.screen(x, y)); bot.step(10)
    S["trails"][target_id] = {"kind": kind, "end": target_pos}
    return True


def obstacle_trail(bot):
    """One trail from the hive straight across the obstacle (an inner polygon of the level) nearest to it."""
    S["obstacle_done"] = True
    data = json.loads((Path(__file__).resolve().parents[3] / f"data/levels/{bot.level}.json").read_text())
    polys = data["pf_init"]["polygons"][1:]
    if not polys: return
    h = bot.hive()
    cen = lambda p: (sum(x for x, _ in p[:-1]) / (len(p) - 1), sum(y for _, y in p[:-1]) / (len(p) - 1))
    c = min((cen(p) for p in polys), key=lambda q: math.hypot(q[0] - h[0], q[1] - h[1]))
    d = math.hypot(c[0] - h[0], c[1] - h[1])
    far = (c[0] + (c[0] - h[0]) / d * 120, c[1] + (c[1] - h[1]) / d * 120)
    kind = next((k for k in ("worker", "soldier", "spitter") if visible(bot, "button_" + k)), None)
    if kind: lay(bot, kind, far, -1)


def heal_and_stats(bot):
    g, E = bot.g, bot.E
    step, snap = g.step, bot.snap

    def step2():
        step()
        if IMMORTAL and g.sim:
            for p in vec(E, g.sim + 0x64):
                E.uc.mem_write(p + 0x4C, bytes(E.uc.mem_read(p + 0x48, 4)))
        if FLOOR and g.sim:
            for p in vec(E, g.sim + 0x64):
                if f32(E, p + 0x4C) < FLOOR: E.uc.mem_write(p + 0x4C, struct.pack("<f", FLOOR))

    def snap2():
        snap()
        S_ = g.sim; pl = E.r32(S_ + 0x18); hv = vec(E, S_ + 0x64)
        st = bot.rows[-1]["stats"]
        st["hive_hp"] = [round(f32(E, hv[0] + 0x4C), 3), round(f32(E, hv[0] + 0x48), 3)] if hv else None
        st["food_per_second"] = [round(f32(E, pl + 0x18), 3), E.r32(pl + 0x1C)]
    g.step = step2; bot.snap = snap2


def play(bot):
    heal_and_stats(bot)
    bot.wait(2)   # the original takes no touch while the level's start holds the game (the port's replay does: PORT.md)
    while bot.ended is None and bot.frame < SECONDS * 60:
        if visible(bot, "button_close"):
            bot.item("button_close"); bot.step(30); continue
        if not S["zoomed"]:
            S["zoomed"] = True; bot.pinch((240, 160), 110, 45); bot.step(10)
        if OBSTACLE and not S["obstacle_done"]:
            obstacle_trail(bot); continue
        rs = resources(bot); live = {r[0] for r in rs}; es = {c[0]: c for c in enemies(bot)}
        h = bot.hive()
        # trails whose target is gone (or, for fighters, moved away) are forgotten (the ants keep walking them)
        for tid, t in list(S["trails"].items()):
            if tid == -1: continue
            if t["kind"] == "worker" and tid not in live: del S["trails"][tid]
            if t["kind"] != "worker" and (tid not in es or math.hypot(es[tid][2] - t["end"][0], es[tid][3] - t["end"][1]) > 150):
                del S["trails"][tid]
        wt = [k for k, t in S["trails"].items() if t["kind"] == "worker"]
        if len(wt) < 2 and visible(bot, "button_worker"):
            food = [r for r in rs if r[0] not in S["trails"] and r[1] not in ("aphid", "larva", "earth")]
            dist = lambda r: math.hypot(r[2] - h[0], r[3] - h[1])
            food.sort(key=lambda r: (0 if r[1] in WORKER_TO else 1, dist(r)))
            for r in food[:3]:
                if lay(bot, "worker", (r[2], r[3]), r[0]): break
        if es:
            e = min(es.values(), key=lambda c: math.hypot(c[2] - h[0], c[3] - h[1]))
            for kind in FIGHTERS:
                if visible(bot, "button_" + kind) and not any(t["kind"] == kind for t in S["trails"].values()):
                    lay(bot, kind, (e[2], e[3]), e[0])
        want = max(4 * len(wt), 12 if "milk_larva" in WORKER_TO else 0)
        if visible(bot, "button_worker") and S.get("workers", 0) < want and bot.resources() >= 5:
            S["workers"] = S.get("workers", 0) + 1; bot.item("button_worker"); bot.step(5)
        for kind in FIGHTERS:
            if visible(bot, "button_" + kind) and any(t["kind"] == kind for t in S["trails"].values()) and bot.resources() >= 20:
                bot.item("button_" + kind); bot.step(5)
        bot.wait(1)
