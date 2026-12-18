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
  FontLayout::Draw                         marks text: its glyph quads arrive through AddEntry
Texture names: the path each imf::Texture was made from (its constructor is hooked from the boot on); source
rects are in content units (sheet pixels / 2).

--every runs System::Draw on every frame (slower) to check that drawing does not change what is drawn later.
"""
import json, struct, sys, time
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import boot, emu, record
from unicorn import UC_HOOK_CODE

level = sys.argv[1]
want = sorted(int(x) for x in sys.argv[2].split(","))
every = "--every" in sys.argv
rec = [json.loads(l) for l in open(emu.ROOT / f"build/oracle/{level}.play.jsonl")]
touches = {}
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
# Context for the port (written to build/oracle/draws/<level>_log.jsonl, every frame):
#   ["tbtime", frame, GameTime floats]   Toolbar::Update's GameTime (+0 dt, +4 ...): the wave bar pulse's clock
#   ["settext", frame, item, text, align, line align]   LabelMenuItem::SetText (text fields of every menu)
#   ["floaters", frame, [[addr, x, y, scale, left, total, text]...]]   Simulator+0xb8 (Floater entities)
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

while not g.menus or g.frame < 300: g.step()
g.start_level(level); g.sim = None
while g.state != 4 or not g.sim: g.step()
out = emu.ROOT / "build/oracle/draws"; out.mkdir(parents=True, exist_ok=True)
f = 0; last = want[-1]
while f <= last:
    for kind, pts in touches.get(f, []): g.touch(kind, *pts)
    g.step()
    floaters()
    if every or f in want:
        on[0] = f in want; ops.clear()
        E.call("_ZN3imf6System4DrawEv")
        if on[0]:
            cam = E.r32(g.world + 0x5c)
            info = {"level": level, "frame": f, "boot": g.frame, "screen": [480, 320], "pixels": list(g.G.screen), "camera": fl(cam, 32),
                    "statics": {str(k): v for k, v in static.items()}, "ops": ops}
            p = out / f"{level}_{f}.json"; p.write_text(json.dumps(info, separators=(",", ":")))
            print(f"frame {f}: {sum(o[0] == 'quad' for o in ops)} quads, {len(ops)} ops -> {p} ({time.time() - t0:.0f} s)", flush=True)
        on[0] = False
    f += 1
with open(out / f"{level}_log.jsonl", "w") as fh:
    for r in log: fh.write(json.dumps(r) + "\n")
