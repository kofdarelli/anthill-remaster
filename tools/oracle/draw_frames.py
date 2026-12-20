"""The original's own draw list for chosen frames of a replayed level (evidence B for the port's drawing).

    .venv/Scripts/python.exe -B tools/oracle/draw_frames.py level0 300,1500,5000,10400 [--every]
        -> build/oracle/draws/level0_<frame>.json      (render with: python -I tools/render_draws.py <json>)

Replays the recorded touches of build/oracle/<level>.play.jsonl as replay_play.py does and, on each chosen frame,
runs imf::System::Draw after System::Update with hooks on the batch layer (GL itself is a no-op in the oracle):

  QuadBatch::Begin(blend, effect, view)    starts a batch: blend mode and the view matrix (world/menu -> screen)
  QuadBatch::AddEntry(entry, i, view)      one textured quad, in the order End submits them (End sorts): the
                                           BatchEntry is +0 Texture*, +4 Color4B, +8 source rect (x, y, w, h in
                                           sheet pixels), +0x18 origin, +0x20 flags, +0x24 model matrix (4x4)
  StaticBatch::Draw*                       recorded while the level is built; StaticBatch::Render(blend, view)
                                           then draws that batch's quads with the view
  TextureFill::Draw                        the tiled ground (texture, mode, rect, scale, colour, view)
  PrimitiveBatch::Begin / DrawFilled(rect) untextured rectangles (the tutorial panel's dimming)
  ShadedQuad::Draw                         a quad of 4 points with a colour per point (the toolbar's red damage flash)
  FontLayout::Draw                         marks text: its glyph quads arrive through AddEntry
Texture names: the path each imf::Texture was made from (its constructor is hooked from the boot on); source
rects are in content units (sheet pixels / 2).

Boot mode (level "boot"): the frames are boot frames (System::Update calls since AnthillMainLoop::init) and the game
is driven from the start, with no level picked by hand: logos, the loading menu, the main menu (title) over the
menu.xml world, then the taps of BOOT_TAPS (Play, the first territory on the campaign map, level 0 on its level map)
and the loading menu of level 0. A tap is Began before boot frame F's update and Ended before F + 2's, at the centre
of the named ButtonMenuItem's polygon. The oracle's user:// is a fresh folder (build/oracle_user_boot) seeded with
RatingCounter = -1 (the rate prompt, a removed service, would otherwise take the place of the campaign map). Menu
constructions, Menus calls and taps go to build/oracle/draws/boot_log.jsonl.

    .venv/Scripts/python.exe -B tools/oracle/draw_frames.py boot 60,300,330,420,560,700

--every runs System::Draw on every frame (slower) to check that drawing does not change what is drawn later.

Level mode options: --name NAME writes NAME_<frame>.json (and NAME_log.jsonl) instead of <level>_...; --taps F:item,...
taps the named menu item (ButtonMenuItem polygon centre, from the items that took input on the frame before: ui_top's
button_pause, a menu's button_continue...) Began before frame F's update, Ended before F + 2's; the taps go to
build/oracle/NAME.taps.jsonl in the recordings' touch format so the port replays the same touches. Without a
build/oracle/<level>.play.jsonl the level runs with no other input.

    .venv/Scripts/python.exe -B tools/oracle/draw_frames.py level11 300,320,400 --name level11_pause --taps 300:button_pause

--play REC replays the touches of build/oracle/REC.play.jsonl (a recording made with play.py --out REC) and names the
dumps REC_<frame>.json; --script NAME runs tools/oracle/scripts/NAME.py's before(bot) ahead of the level (as play.py
does: e.g. level1_burn's upgrade); --heal keeps the hive alive after every update, before the drawing, as
scripts/immortal_hive.py does (+0x4C put back to +0x48). The port replays the same with draw_frames.gd and
ANTHILL_UPGRADES / ANTHILL_IMMORTAL_HIVE=1.

    .venv/Scripts/python.exe -B tools/oracle/draw_frames.py level1 300,600 --play level1.burn --script level1_burn --heal
"""
import json, struct, sys, time
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import boot, emu, record, godot
from unicorn import UC_HOOK_CODE

level = sys.argv[1]
want = sorted(int(x) for x in sys.argv[2].split(","))
every = "--every" in sys.argv
def opt(k, d=None):
    return sys.argv[sys.argv.index(k) + 1] if k in sys.argv else d
PLAY = opt("--play", None)
NAME = opt("--name", PLAY or level)
HEAL = "--heal" in sys.argv
SCRIPT = opt("--script", None)
LEVEL_TAPS = {int(a): b for a, b in (x.split(":") for x in opt("--taps", "").split(",") if x)}
BOOT = level == "boot"
# boot frame -> menu item to tap (Play on the main menu, territory 0 on the campaign map, level 0 on its map)
BOOT_TAPS = {400: "button_play", 520: "button_minimap0", 640: "button_level0"}
if BOOT and LEVEL_TAPS:         # boot mode with --taps: these taps instead (boot_options: 400:button_options, ...)
    BOOT_TAPS = dict(LEVEL_TAPS); LEVEL_TAPS = {}
touches = {}
if BOOT:
    import shutil
    godot.USER = emu.ROOT / "build/oracle_user_boot"
    shutil.rmtree(godot.USER, ignore_errors=True); godot.USER.mkdir(parents=True)
    def setting(key, val):      # SettingsHandler's file entry: string key, then type 3 (float) and the value
        k = key.encode(); return struct.pack("<II", 4, len(k)) + k + bytes(-len(k) % 4) + struct.pack("<If", 3, val)
    body = struct.pack("<II", 0x14, 1) + setting("RatingCounter", -1.0)
    (godot.USER / ".anthill.settings").write_bytes(struct.pack("<I", len(body)) + body)
else:
    pf = emu.ROOT / f"build/oracle/{PLAY or level}.play.jsonl"
    rec = [json.loads(l) for l in open(pf)] if pf.exists() and NAME == (PLAY or level) else []
    for r in rec:
        if "touch" in r: touches.setdefault(r["frame"], []).append((r["touch"], [tuple(p) for p in r["points"]]))

t0 = time.time()
paths = {}
def setup(E):
    """imf::Texture::Texture(std::string const& path, ...): remember each texture object's picture file."""
    def h(uc, ad, s, _):
        paths[uc.reg_read(emu.REGS[0])] = record.std_str(E, uc.reg_read(emu.REGS[1]))
    for n in ("_ZN3imf7TextureC1ERKSsjjjj", "_ZN3imf7TextureC2ERKSsjjjj"):
        E.uc.hook_add(UC_HOOK_CODE, h, begin=E.sym[n], end=E.sym[n])
g = boot.Game(setup=setup); E = g.E
SP = emu.SP
def fl(a, n): return [E.rf(a + 4 * i) for i in range(n)]
def arg(i): return E.arg(i)
def tex_name(t):
    return paths.get(t, f"tex@{t:#x}") if t else ""

on = [False]; ops = []; static = {}
def H(name, fn):
    a = E.sym[name]
    def h(uc, ad, s, _):
        try: fn()
        except Exception as ex: ops.append(["error", name, str(ex)])
    E.uc.hook_add(UC_HOOK_CODE, h, begin=a, end=a)

QB = "_ZN3imf9QuadBatch"
def begin():
    if on[0]: ops.append(["begin", arg(0), arg(1), fl(arg(3), 16), E.where(E.uc.reg_read(emu.LR)).split("+")[0]])
H(QB + "5BeginENS_13BlendModeEnumEPNS_14ITextureEffectERKNS_9fpMatrix4E", begin)
def add():
    if not on[0]: return
    e = arg(1)
    ops.append(["quad", arg(0), tex_name(E.r32(e)), E.r32(e + 4), fl(e + 8, 4), fl(e + 0x18, 2), E.r32(e + 0x20), fl(e + 0x24, 16), fl(arg(3), 16)])
H(QB + "8AddEntryERNS0_10BatchEntryEiRKNS_9fpMatrix4E", add)
def font():
    if on[0]: ops.append(["font", E.where(E.uc.reg_read(emu.LR)).split("+")[0]])
H("_ZN3imf10FontLayout4DrawERNS_9QuadBatchENS_7Color4BERKNS_9fpMatrix4E", font)
H("_ZN3imf10FontLayout4DrawERNS_9QuadBatchENS_7Color4BE", font)

SB = "_ZN3imf11StaticBatch"
def sdraw_m():   # Draw(Texture, fpMatrix4, fpRect, Color4B, fpVector2, int, float)
    sp = E.uc.reg_read(SP); this = arg(0)
    static.setdefault(this, []).append(["m", tex_name(arg(1)), fl(arg(2), 16), fl(arg(3), 4), E.r32(E.r32(sp)), fl(E.r32(sp + 4), 2), E.r32(sp + 8), E.rf(sp + 12)])
H(SB + "4DrawERKNS_7TextureERKNS_9fpMatrix4ERKNS_6fpRectERKNS_7Color4BERKNS_9fpVector2Eif", sdraw_m)
def sdraw_v(kind):
    def f():
        sp = E.uc.reg_read(SP); this = arg(0)
        static.setdefault(this, []).append([kind, tex_name(arg(1)), fl(arg(2), 2)] + ([fl(arg(3), 4), E.r32(E.r32(sp))] if kind == "vr" else []))
    return f
H(SB + "4DrawERKNS_7TextureERKNS_9fpVector2E", sdraw_v("v"))
H(SB + "4DrawERKNS_7TextureERKNS_9fpVector2ERKNS_6fpRectERKNS_7Color4BEfS6_S6_if", sdraw_v("vr"))
H(SB + "4DrawERKNS_7TextureERKNS_9fpVector2ERKNS_7Color4BE", sdraw_v("vc"))
H(SB + "4DrawERKNS_7TextureERKNS_9fpVector2ERKNS_7Color4BEfS6_S6_if", sdraw_v("vcx"))
def srender():
    if on[0]: ops.append(["static", arg(0), arg(1), fl(arg(2), 16)])
H(SB + "6RenderENS_13BlendModeEnumERKNS_9fpMatrix4E", srender)
def fill():   # TextureFill::Draw(shared_ptr<Texture>, blend, mode, fpRect const&, float, Color4B (by address), fpMatrix4 const&)
    if not on[0]: return
    sp = E.uc.reg_read(SP)
    ops.append(["fill", tex_name(E.r32(arg(1))), arg(2), arg(3), fl(E.r32(sp), 4), E.rf(sp + 4), E.r32(E.r32(sp + 8)), fl(E.r32(sp + 12), 16)])
H("_ZN3imf11TextureFill4DrawEN5boost10shared_ptrINS_7TextureEEENS_13BlendModeEnumENS0_12DrawModeEnumERKNS_6fpRectEfNS_7Color4BERKNS_9fpMatrix4E", fill)
PB = "_ZN3imf14PrimitiveBatch"
def pbegin():
    if on[0]: ops.append(["pbegin", arg(1), fl(arg(3), 16)])
H(PB + "5BeginENS_13BlendModeEnumEPNS_11ColorEffectERKNS_9fpMatrix4E", pbegin)
def pview():
    if on[0]: ops.append(["pview", fl(arg(1), 16)])
H(PB + "17set_view_overrideERKNS_9fpMatrix4E", pview)
def pfill():
    if on[0]: ops.append(["prect", fl(arg(1), 4), E.r32(arg(2))])
H(PB + "10DrawFilledERKNS_6fpRectERKNS_7Color4BE", pfill)
def pother(kind):
    def f():
        if on[0]: ops.append(["prim", kind])
    return f
for n in ("10DrawFilledERKNS_6fpRectEPNS_7Color4BE", "10DrawFilledERKNS_8fpCircleERKNS_7Color4BE", "4DrawERKNS_14fpLineSegment2ERKNS_7Color4BE",
          "4DrawERKNS_6fpRectERKNS_7Color4BE", "4DrawERKNS_8fpCircleERKNS_7Color4BE", "4DrawERKNS_9fpVector2ERKNS_7Color4BE"):
    H(PB + n, pother(n))
def shaded():   # ShadedQuad::Draw(this, blend, fpVector2 const* pts[4], float, Color4B* cols[4], fpMatrix4 const&)
    if not on[0]: return
    sp = E.uc.reg_read(SP); c = E.r32(sp)
    ops.append(["shaded", arg(1), fl(arg(2), 8), [E.r32(c + 4 * i) for i in range(4)], fl(E.r32(sp + 4), 16)])
H("_ZN3imf10ShadedQuad4DrawENS_13BlendModeEnumEPKNS_9fpVector2EfPNS_7Color4BERKNS_9fpMatrix4E", shaded)
# Context for the port (written to build/oracle/draws/<level>_log.jsonl, every frame):
#   ["tbtime", frame, GameTime floats]   Toolbar::Update's GameTime (+0 dt, +4 ...): the wave bar pulse's clock
#   ["settext", frame, item, text, align, line align]   LabelMenuItem::SetText (text fields of every menu)
#   ["floaters", frame, [[addr, x, y, scale, left, total, text]...]]   Simulator+0xb8 (Floater entities)
#   ["alert", frame, title, text, button]   MessageBoxHandler::ShowAlert (a native dialog, not drawn by the game)
log = []
def tbtime():
    log.append(["tbtime", g.frame, fl(arg(1), 4)])
H("_ZN3imf7Toolbar6UpdateERKNS_8GameTimeE", tbtime)
def settext():
    sp = E.uc.reg_read(SP)
    log.append(["settext", g.frame, arg(0), record.std_str(E, arg(1)), arg(2), arg(3)])
H("_ZN3imf13LabelMenuItem7SetTextERKSsNS_6fpRect13AlignmentEnumENS_10FontLayout17LineAlignmentEnumE", settext)
def menu_draw():
    if on[0]: ops.append(["menu", arg(0), [n for n in g._names(arg(0), 0x100) if n.isprintable()][:4]])
H("_ZN3imf12AbstractMenu4DrawEv", menu_draw)
def label_draw():
    if on[0]: ops.append(["label", arg(0), [n for n in g._names(arg(0), 0x100) if n.isprintable()][:4]])
H("_ZN3imf13LabelMenuItem4DrawEv", label_draw)
def menu_ctor():
    log.append(["menu", g.frame, E.arg(0), record.std_str(E, E.arg(3)), E.where(E.uc.reg_read(emu.LR)).split("+")[0]])
H("_ZN3imf12AbstractMenuC2ERKNS_16SystemComponentsERNS_13SpriteManagerERKSs", menu_ctor)
H("_ZN3imf12AbstractMenuC1ERKNS_16SystemComponentsERNS_13SpriteManagerERKSs", menu_ctor)
for n in [k for k in E.sym if k.startswith(("_ZN3imf5Menus", "_ZN3imf12CampaignMenu", "_ZN3imf7MapMenu"))
          and any(w in k for w in ("Start", "Outro", "Pressed", "Selected", "Open"))]:
    H(n, (lambda n=n: log.append(["call", g.frame, n])))
def anim():     # SwitchMenuItem::StartAnimation(this, n): the menu whose switch it is (+0x2c its sprite)
    log.append(["anim", g.frame, E.arg(0), E.arg(1), E.where(E.uc.reg_read(emu.LR)).split("+")[0]])
H("_ZN3imf14SwitchMenuItem14StartAnimationENS0_19SwitchAnimationEnumE", anim)
def rand_at(what):  # the shared imf::Randomizer (MathTools::pRandomizer: w +4, z +8) when a LoadingMenu or a Level is made
    def f():
        r = E.r32(E.sym["_ZN3imf9MathTools11pRandomizerE"]); log.append(["rand", g.frame, what, E.r32(r + 8), E.r32(r + 4)])
    return f
for n in [k for k in E.sym if k.startswith(("_ZN3imf11LoadingMenuC", "_ZN3imf5LevelC"))]:
    H(n, rand_at(n))
def logos_done():
    log.append(["logos_done", g.frame])
H("_ZN3imf5Logos6OnDoneEv", logos_done)
E.uc.ctl_flush_tb()

def floaters():
    if not g.sim: return
    b, e = E.r32(g.sim + 0xb8), E.r32(g.sim + 0xbc)
    if not 0 <= e - b < 0x1000: return
    out = []
    for k in range(b, e, 4):
        f = E.r32(k)
        out.append([f, E.rf(f + 0x14), E.rf(f + 0x18), E.rf(f + 0x2c), E.rf(f + 0x30), E.rf(f + 0x34), record.std_str(E, f + 0x4c)])
    if out: log.append(["floaters", g.frame, out])

if SCRIPT:     # the script's hooks that must be in place when the level is made (play.py's before(bot))
    import importlib.util, types
    _spec = importlib.util.spec_from_file_location("script_" + SCRIPT, Path(__file__).parent / "scripts" / f"{SCRIPT}.py")
    _mod = importlib.util.module_from_spec(_spec); _spec.loader.exec_module(_mod)
    if hasattr(_mod, "before"): _mod.before(types.SimpleNamespace(E=E, g=g))
def heal():
    if HEAL and g.sim:
        for p in range(E.r32(g.sim + 0x64), E.r32(g.sim + 0x68), 4):
            h = E.r32(p); E.uc.mem_write(h + 0x4C, bytes(E.uc.mem_read(h + 0x48, 4)))
if not BOOT:
    while not g.menus or g.frame < 300: g.step()
    g.start_level(level); g.sim = None
    while g.state != 4 or not g.sim: g.step()
out = emu.ROOT / "build/oracle/draws"; out.mkdir(parents=True, exist_ok=True)
f = 1 if BOOT else 0; last = want[-1]
while f <= last:
    if BOOT:
        if f - 1 in BOOT_TAPS:       # the item list is from the update before (boot frame f - 1)
            items = g.menu_items(); name = BOOT_TAPS[f - 1]
            if name not in items: raise RuntimeError(f"boot frame {f}: no {name} in {sorted(items)}")
            x, y, vis = items[name]; touches[f] = [("Began", [(x, y)])]; touches[f + 2] = [("Ended", [(x, y)])]
            log.append(["tap", f, name, x, y])
    elif f in LEVEL_TAPS:
        items = g.menu_items(); name = LEVEL_TAPS[f]
        if name not in items: raise RuntimeError(f"frame {f}: no {name} in {sorted(items)}")
        x, y, vis = items[name]; touches.setdefault(f, []).append(("Began", [(x, y)])); touches.setdefault(f + 2, []).append(("Ended", [(x, y)]))
        log.append(["tap", f, name, x, y])
    for kind, pts in touches.get(f, []): g.touch(kind, *pts)
    g.step()
    heal()
    floaters()
    while g.G.alerts:          # native alerts (godot.py: noted, then the game goes on as after their OK)
        log.append(["alert", g.frame] + g.G.alerts.pop(0))
    if BOOT and g.menus:       # Menus+0x60 (fade direction), +0x68 (fade time), +0x58 (the current menu)
        log.append(["menus", g.frame, E.r32(g.menus + 0x58), E.r32(g.menus + 0x60), E.rf(g.menus + 0x68), g.state])
    if every or f in want:
        on[0] = f in want; ops.clear()
        E.call("_ZN3imf6System4DrawEv")
        if on[0]:
            cam = E.r32(g.world + 0x5c) if g.world else 0
            info = {"level": level, "frame": f, "boot": g.frame, "screen": [480, 320], "pixels": list(g.G.screen), "camera": fl(cam, 32) if cam else [],
                    "statics": {str(k): v for k, v in static.items()}, "ops": ops}
            p = out / f"{NAME}_{f}.json"; p.write_text(json.dumps(info, separators=(",", ":")))
            print(f"frame {f}: {sum(o[0] == 'quad' for o in ops)} quads, {len(ops)} ops -> {p} ({time.time() - t0:.0f} s)", flush=True)
        on[0] = False
    f += 1
# boot: the log of a run that stops before the last tap would lose the later taps the port's test replays
if LEVEL_TAPS:
    with open(emu.ROOT / f"build/oracle/{NAME}.taps.jsonl", "w") as fh:
        for fr in sorted(touches):
            for kind, pts in touches[fr]: fh.write(json.dumps({"frame": fr, "touch": kind, "points": [list(p) for p in pts]}) + "\n")
log_name = f"{NAME}_log.jsonl" if not BOOT or max(want) > max(BOOT_TAPS) + 3 else f"{NAME}_log_partial.jsonl"
with open(out / log_name, "w") as fh:
    for r in log: fh.write(json.dumps(r) + "\n")
