"""Makes HD pictures from the original ones: same names, same frame layout, N times the size (assets_hd/).
   python tools/hd/upscale.py [--out DIR] [--models-only] [name...]     (names relative to the assets folder,
                                                                         without extension; none = every picture)
Adapted from the 9 Heroes remaster's tools/hd/upscale.py (copied, not imported: the projects stay independent).

Every frame of a sheet (Sprites/*.txt, Levels/*.txt) and every glyph of a font page (Fonts/*.fnt) is cut out on its
own, so neighbours cannot bleed into each other; its colours are spread under the transparent part (otherwise edges
turn dark), colour and transparency go through Real-ESRGAN separately (4x), and the frame is put back at 4x its
place. Two models are mixed (one draws clean lines, one keeps texture); the result is shrunk and compared with the
original, what is missing is added back, and edges are crispened without halos.
Tiled pictures (the backdrops, the panel pieces) are padded with their own opposite edge, so the tiles still meet
without a seam. Pictures whose 4x would be very large (the two big sheets) are kept at 2x (area-shrunk from the 4x
result), see OUT. At the end the colour of every fully transparent pixel is filled from its nearest visible pixel,
so linear filtering and mipmaps never pull black into an edge.
The models' answers are kept in build/hd_cache, so changing the steps after them costs no GPU time.
Each picture prints how far its shrunk version is from the original (0 = nothing lost). Check with tools/hd/check.py.

Real-ESRGAN (ncnn-vulkan) is the one already on this PC for 9 Heroes; set ESRGAN to use another copy.

Overrides (tools/hd/overrides/settings.json, written after reviewing every picture with tools/hd/review.py; why and
before / after pictures in tools/hd/overrides/LOG.md) change the steps per picture, or per frame / glyph: settings
(models, mixing, sharpening, hold), a dither smoothing before the models, a clamp that keeps every pixel laid over
black and over white within what the original shows nearby, a colour match, a clean resample instead of the models,
and scripted pixel edits. They are always applied; rules later in the file win."""
import argparse, glob, hashlib, json, os, re, shutil, subprocess, sys, tempfile
import cv2
import numpy as np
from PIL import Image
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, 'assets_original', 'apk', 'assets')
EXE = os.environ.get('ESRGAN', r'C:\Users\PC\Downloads\9heroes\project\build\tools\esrgan\realesrgan-ncnn-vulkan.exe')
CACHE = os.path.join(ROOT, 'build', 'hd_cache')
S, PAD = 4, 10
LINES, TEXTURE = 'realesrgan-x4plus-anime', 'realesrgan-x4plus'
# share of the texture model beside outlines / in calm areas, boost of faint detail, sharpening, contrast that counts as an outline
# HOLD: how firmly outlines are held to the original (more = closer, less = cleaner lines)
MIX, MIX_CALM, GAIN, SHARP, EDGE, HOLD = .3, .55, .6, .5, 45.0, .2
# the folders the game draws from; the CJK font pages (batang, moebius) wait for the language choice (Stage 3)
DIRS = ('Backdrops', 'Fonts', 'Levels', 'Menus', 'Sprites', 'Textures')
SKIP = r'Fonts/(batang|moebius).*'
# lettering drawn as a fill and an outline only
INK = r'(?!)'   # none: the fonts are white letters with a soft shadow, the fill/outline split of 9 Heroes' lettering smears them
# tiny shapes of a few pixels: held as close to the original as possible
TINY = r'Textures/path_dot.*|Menus/menus_\$sym_3(38|40)\[4444\]'
# soft photo-like ground (the backdrops): only the texture model, which keeps grain; the line model inks contours into it
SOFT = r'Backdrops/.*'
# drawn tiled (TextureFill): padded with the opposite edge along the axes they repeat in. The backdrops, the panel's
# middle and the small 8 x 8 fills repeat both ways; the panel's top and bottom sides across, its left and right
# sides down; its corners not at all
WRAP_X = r'Backdrops/.*|Textures/menubg(_top|_bottom)?\[4444\]|Menus/menus_\$sym_3(38|40)\[4444\]'
WRAP_Y = r'Backdrops/.*|Textures/menubg(_left|_right)?\[4444\]|Menus/menus_\$sym_3(38|40)\[4444\]'


OVERRIDES = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'overrides')
DEFAULT = dict(models='both', mix=MIX, mix_calm=MIX_CALM, gain=GAIN, sharp=SHARP, hold=HOLD, room=45.0,
               dedither=0.0, clamp=0.0, colour=False, resample=False, edits=[])


def rules():
    p = os.environ.get('HD_OVERRIDES') or os.path.join(OVERRIDES, 'settings.json')      # HD_OVERRIDES: try another file
    return json.load(open(p, encoding='utf-8'))['rules'] if os.path.exists(p) else []
RULES = rules()


def settings(n, frame=None):
    """Steps for a picture (frame None) or one of its frames / glyphs (x, y, w, h): defaults, then every override rule
    whose `match` (a regular expression on the name) fits and whose `frames` (list of [x, y], optional) has it.
      models    'both' (lines and texture mixed), 'lines' or 'texture'
      mix, mix_calm, gain, sharp, hold: as MIX ... HOLD above; tiny, soft: as TINY, SOFT
      room      how far a colour may go past the original's nearby range (45; 12 on half-transparent edges)
      dedither  strength (colour difference, 0-255) of the dither smoothing before the models; 0 = off
      clamp     room of the over-black / over-white clamp (e.g. 6); 0 = off
      colour    true: the frame's mean colour (solid pixels, shrunk) is moved back to the original's
      resample  true: a clean resample of the original (held to it, lightly sharpened) instead of the models
      edits     scripted pixel edits on the finished picture (see edit())"""
    s = dict(DEFAULT, tiny=bool(re.fullmatch(TINY, n)), soft=bool(re.fullmatch(SOFT, n)))
    for r in RULES:
        if not re.fullmatch(r['match'], n): continue
        if 'frames' in r and (frame is None or [frame[0], frame[1]] not in [list(f[:2]) for f in r['frames']]): continue
        if frame is None and 'frames' in r: continue
        s.update(r['set'])
    return s


def OUT(name, size):
    """Output scale: 4, or 2 for the big sheets (4x of a 1858 x 1792 sheet would be 53 million pixels)."""
    return 2 if max(size) > 1024 else 4


def box(r): return np.ones((2 * r + 1, 2 * r + 1), np.uint8)
def src(n): return os.path.join(SRC, n + '.webp')
def names_all():
    out = []
    for d in DIRS:
        for f in glob.glob(os.path.join(SRC, d, '*.webp')):
            n = os.path.relpath(f, SRC).replace('\\', '/')[:-5]
            if not re.fullmatch(SKIP, n): out.append(n)
    return sorted(out)


def frames(name, size):
    """Places of the frames (sheet list) or glyphs (font file) of a picture, or None when it is one picture."""
    out = set()
    txt = os.path.join(SRC, name + '.txt')
    if os.path.exists(txt):              # "ingame_$sym_942[4444] = x y w h" in sheet pixels
        for line in open(txt, encoding='utf-8'):
            m = re.match(r'^\S+\s*=\s*(\d+) (\d+) (\d+) (\d+)', line)
            if m: out.add(tuple(int(v) for v in m.groups()))
    elif name.startswith('Fonts/'):      # every .fnt whose page is this picture
        page = os.path.basename(name) + '.webp'
        for fnt in glob.glob(os.path.join(SRC, 'Fonts', '*.fnt')):
            t = open(fnt, encoding='utf-8', errors='replace').read()
            if f'file="{page}"' not in t: continue
            for m in re.finditer(r'^char id=\d+ x=(\d+)\s+y=(\d+)\s+width=(\d+)\s+height=(\d+)', t, re.M):
                out.add(tuple(int(v) for v in m.groups()))
    else:
        return None
    clip = set()
    for x, y, w, h in out:
        x2, y2 = min(x + w, size[0]), min(y + h, size[1])
        if x2 > x and y2 > y: clip.add((x, y, x2 - x, y2 - y))
    return sorted(clip)


def regions(name, im):
    """Frames, plus art that no frame uses (first, so real frames are drawn over it)."""
    out = frames(name, (im.shape[1], im.shape[0]))
    if out is None: return [(0, 0, im.shape[1], im.shape[0])], False
    seen = im[..., 3].copy()
    for x, y, w, h in out: seen[y:y + h, x:x + w] = 0
    n, _, boxes, _ = cv2.connectedComponentsWithStats(cv2.dilate((seen > 0).astype(np.uint8), box(2)))
    return sorted(tuple(int(v) for v in b[:4]) for b in boxes[1:n]) + out, True


def spread(rgb, a):
    """Fill the colour of transparent pixels from their nearest visible neighbours."""
    c, known = rgb.astype(np.float32), a > 8
    if not known.any(): return rgb
    for _ in range(PAD + 6):
        if known.all(): break
        s, n = np.zeros_like(c), np.zeros(a.shape, np.float32)
        pc, pk = np.pad(c * known[..., None], ((1, 1), (1, 1), (0, 0))), np.pad(known, 1).astype(np.float32)
        for dy in (0, 1, 2):
            for dx in (0, 1, 2):
                s += pc[dy:dy + a.shape[0], dx:dx + a.shape[1]]; n += pk[dy:dy + a.shape[0], dx:dx + a.shape[1]]
        new = (~known) & (n > 0)
        c[new] = s[new] / n[new][:, None]
        known = known | new
    c[~known] = c[known].mean(0)
    return c.round().clip(0, 255).astype(np.uint8)


def bleed(rgba):
    """Every fully transparent pixel takes the colour of the nearest visible one (alpha stays 0)."""
    vis = rgba[..., 3] > 0
    if vis.all() or not vis.any(): return rgba
    _, lab = cv2.distanceTransformWithLabels((~vis).astype(np.uint8), cv2.DIST_L2, 3, labelType=cv2.DIST_LABEL_PIXEL)
    ys, xs = np.nonzero(vis)                      # labels number the zero pixels (the visible ones) in scan order
    lut = np.zeros((lab.max() + 1, 3), np.uint8); lut[1:len(ys) + 1] = rgba[ys, xs, :3]
    out = rgba.copy(); out[~vis, :3] = lut[lab[~vis]]
    return out


def dedither(rgb, s):
    """Smooths the original's ordered dither (RGBA4444, then lossy WebP): every pixel takes the mean of the neighbours
    whose colour is close (a bilateral filter, spread 1.5 px, colour reach s), so the 2- and 4-pixel pattern goes
    and edges and texture stronger than the dither stay. The models then see the colours the art was painted in."""
    if not s: return rgb
    return cv2.bilateralFilter(rgb.astype(np.float32), 7, float(s), 1.5).round().clip(0, 255).astype(np.uint8)


def load(n): return np.array(Image.open(src(n)).convert('RGBA'))
def cut(n):
    """For each frame: its place, and the padded colour and transparency pictures that go to the models."""
    im = load(n); rs, sheet = regions(n, im)
    mode = 'constant' if sheet else 'edge'
    mx, my = ('wrap' if re.fullmatch(r, n) else mode for r in (WRAP_X, WRAP_Y))
    for x, y, w, h in rs:
        st = settings(n, (x, y, w, h))
        p = np.pad(np.pad(im[y:y + h, x:x + w], ((0, 0), (PAD, PAD), (0, 0)), mode=mx), ((PAD, PAD), (0, 0), (0, 0)), mode=my)
        yield (x, y, w, h), dedither(spread(p[..., :3], p[..., 3]), st['dedither']), p[..., 3] if im[y:y + h, x:x + w, 3].min() < 255 else None, st


def key(a, model): return os.path.join(CACHE, model, hashlib.sha1(repr(a.shape).encode() + a.tobytes()).hexdigest()[:20] + '.png')
def run_models(pics):
    for m in (LINES, TEXTURE):
        os.makedirs(os.path.join(CACHE, m), exist_ok=True)
        todo = {key(a, m): a for a in pics if not os.path.exists(key(a, m))}
        if not todo: continue
        os.makedirs(os.path.join(ROOT, 'build'), exist_ok=True)
        tmp = tempfile.mkdtemp(prefix='hd_', dir=os.path.join(ROOT, 'build')); i_, o_ = os.path.join(tmp, 'i'), os.path.join(tmp, 'o'); os.mkdir(i_); os.mkdir(o_)
        for k, a in todo.items(): Image.fromarray(a).convert('RGB').save(os.path.join(i_, os.path.basename(k)))
        r = subprocess.run([EXE, '-i', i_, '-o', o_, '-n', m, '-s', '4', '-f', 'png', '-m', os.path.join(os.path.dirname(EXE), 'models')], capture_output=True, text=True)
        if r.returncode or len(os.listdir(o_)) != len(todo): sys.exit('upscaler failed: ' + r.stderr[-600:])
        for k in todo: os.replace(os.path.join(o_, os.path.basename(k)), k)
        shutil.rmtree(tmp)
def answers(a): return [np.array(Image.open(key(a, m)).convert('RGB')).astype(np.float32) for m in (LINES, TEXTURE)]


def grow(r): return cv2.resize(r.astype(np.float32), (r.shape[1] * S, r.shape[0] * S), interpolation=cv2.INTER_CUBIC).reshape(r.shape[0] * S, r.shape[1] * S, *r.shape[2:])
def shrink(h): return h.reshape(h.shape[0] // S, S, h.shape[1] // S, S, *h.shape[2:]).mean((1, 3))
def calm(g, r, p): return 1 / (1 + ((cv2.dilate(g, box(r)) - cv2.erode(g, box(r))) / EDGE) ** p)                    # 1 in calm areas, 0 beside strong outlines
def reach(o, r): return [cv2.resize(f(o, box(r)), None, fx=S, fy=S, interpolation=cv2.INTER_LINEAR) for f in (cv2.erode, cv2.dilate)]      # range of the original's values nearby
def add_back(h, goal, w, times, where=1):
    for _ in range(times): h = np.clip(h + grow((goal - shrink(h)) * w) * where, 0, 255)
    return h


def paint(l, x, o, rim, tiny, soft=False, P=DEFAULT):
    """Pictures. l, x: the two models' answers; o: the original; rim: half-transparent edge pixels; P: settings."""
    o = o.astype(np.float32); g = o.mean(2)
    if P['models'] == 'texture': l = x
    if P['models'] == 'lines': x = l
    m = 1.0 if soft else P['mix'] + (P['mix_calm'] - P['mix']) * grow(calm(g, 2, 2)).clip(0, 1)[..., None]
    h = l * (1 - m) + x * m
    w, far = np.maximum(calm(g, 1, 2), 1 if tiny else P['hold'])[..., None], calm(g, 3, 4)[..., None]               # no boost close to outlines: it would glow
    goal = o + (0 if soft else P['gain']) * far * (o - cv2.blur(o, (5, 5), borderType=cv2.BORDER_REPLICATE))   # soft ground: no boost, it inks every leaf
    h = add_back(h, goal, w, 3)
    sharp = h + (P['sharp'] / 3 if soft else P['sharp']) * (h - cv2.GaussianBlur(h, (0, 0), 1.6))   # never past the neighbours: no halos
    h = add_back(np.clip(sharp, cv2.erode(h, box(2)), cv2.dilate(h, box(2))), goal, w, 20 if tiny else 2)
    lo, hi = reach(o, 2)
    room = np.where(rim[..., None], min(12, P['room']), P['room'])               # colours the original has nowhere near: specks and fringes
    return np.clip(h, lo - room, hi + room)


def near(o, core):
    """For every pixel the colour of the nearest `core` pixels."""
    c, done = np.zeros(o.shape, np.float32) + o[core].mean(0), np.zeros(o.shape[:2], bool)
    for s in (.8, 2, 5, 15, 60):
        k = cv2.GaussianBlur(core.astype(np.float32), (0, 0), s); v = cv2.GaussianBlur(o * core[..., None].astype(np.float32), (0, 0), s)
        new = ~done & (k > .04); c[new] = v[new] / k[new][:, None]; done |= new
    return c


def ink(l, x, o, a):
    """Lettering: a fill and an outline with nothing between, so no specks, no colour shift and no blur."""
    o = o.astype(np.float32); g = o.max(2); seen = a > 200                        # brightest channel: white and yellow letters count the same
    if not seen.any(): return grow(o)
    mid = cv2.threshold(g[seen].round().astype(np.uint8), 0, 255, cv2.THRESH_OTSU)[0]; up, dn = seen & (g > mid), seen & (g <= mid)
    if not up.any() or not dn.any() or g[up].mean() - g[dn].mean() < 50: return grow(near(o, seen))
    f = near(o, up & (g >= cv2.dilate(np.where(up, g, 0), box(2)) * .96))         # colours from the cleanest pixels near each place
    b = near(o, dn & (g <= cv2.erode(np.where(dn, g, 255), box(2)) + 8))
    def share(v, f, b): return ((v.max(2) - b.max(2)) / np.maximum(f.max(2) - b.max(2), 20)).clip(0, 1)      # 1 = fill, 0 = outline
    t = share(o, f, b); goal = (t + .5 * (t - cv2.blur(t, (3, 3)))) * 255         # keeps narrow gaps open, like under the dot of an i
    f, b = grow(f), grow(b)
    t = add_back(share((l + x) / 2, f, b) * 255, goal.clip(0, 255), np.float32(.5), 3) / 255
    t = np.clip((cv2.GaussianBlur(t, (0, 0), .8) - .5) * 2.5 + .5, 0, 1)[..., None]
    return f * t + b * (1 - t)


def resample(c, sharp=.3):
    """A clean enlargement of the original (no model): bicubic, lightly sharpened without halos, held to the original."""
    o = c.astype(np.float32); h = grow(o)
    h = np.clip(h + sharp * (h - cv2.GaussianBlur(h, (0, 0), 1.6)), cv2.erode(h, box(2)), cv2.dilate(h, box(2)))
    return add_back(h, o, 1, 6)


def composite(see, alpha, c, a, room):
    """Every pixel laid over black and laid over white stays within what the original shows within a pixel laid over
    the same (plus room). Removes the black lines the models draw where a white letter meets its soft dark shadow (an
    opaque black pixel is darker over white than anything there), halos and glows the original has not; alpha and
    colour are then solved back from the two."""
    f = a.astype(np.float32)[..., None]; ob = c.astype(np.float32) * f / 255; ow = ob + 255 - f
    (lob, hib), (low, hiw) = reach(ob, 1), reach(ow, 1)
    A = alpha[..., None]; hb = see * A / 255
    for i in range(4):                                     # clamp, then hold the shrunk result to the original again
        if i: hb = hb + grow(ob - shrink(hb)); A = A + grow(f - shrink(A))
        hw = hb + 255 - A
        hb, hw = np.clip(hb, lob - room, hib + room), np.clip(hw, low - room, hiw + room)
        A = np.clip(255 + hb - hw, 0, 255).mean(2, keepdims=True); hb = np.clip(hb, 0, A)
    A2 = A[..., 0]
    col = np.where(A2[..., None] > 1, hb * 255 / np.maximum(A2, 1)[..., None], see)
    lo, hi = reach(c.astype(np.float32), 2)                # and the colour itself one the original has nearby (edges)
    return np.clip(col, lo - 12, hi + 12).clip(0, 255), A2


def match_colour(see, c, a, q, w, h):
    """Moves the frame's mean colour (its solid pixels, shrunk) back to the original's: no tint, no paler or more
    saturated frames."""
    core = a[PAD:PAD + h, PAD:PAD + w] > 200
    if core.sum() < 4: return see
    d = (shrink(see[q:q + h * S, q:q + w * S]) - c[PAD:PAD + h, PAD:PAD + w].astype(np.float32))[core].mean(0)
    return (see - d).clip(0, 255)


def edit(out, n, n_out, ops):
    """Scripted pixel edits on a finished picture (orig. coordinates, x n_out). Ops:
      {"op": "resample", "rect": [x, y, w, h]}   that part from a clean resample of the original (premultiplied)
      {"op": "alpha_floor", "rect": [...], "below": v}  alpha under v becomes 0 (dust)
    Every op names why in the rule; the log has the pictures."""
    if not ops: return out
    o = load(n)
    for e in ops:
        x, y, w, h = e['rect']; sl = (slice(y * n_out, (y + h) * n_out), slice(x * n_out, (x + w) * n_out))
        if e['op'] == 'resample':
            p = np.pad(o[y:y + h, x:x + w], ((PAD, PAD), (PAD, PAD), (0, 0)), mode='edge')
            col = resample(spread(p[..., :3], p[..., 3])); al = add_back(grow(p[..., 3].astype(np.float32)), p[..., 3].astype(np.float32), 1, 6)
            q = PAD * S; piece = np.dstack([col, al])[q:q + h * S, q:q + w * S]
            out[sl] = to_scale(piece, n_out)
        elif e['op'] == 'alpha_floor':
            part = out[sl]; part[part[..., 3] < e['below'], 3] = 0
        else: sys.exit(f'unknown edit {e}')
    return out


def to_scale(rgba, n_out):
    """A 4x frame at n_out x: area shrink of the premultiplied colours, so transparent colours do not leak in."""
    if n_out == S: return rgba.round().clip(0, 255).astype(np.uint8)
    pm = np.dstack([rgba[..., :3] * rgba[..., 3:] / 255, rgba[..., 3]])
    pm = cv2.resize(pm, (rgba.shape[1] * n_out // S, rgba.shape[0] * n_out // S), interpolation=cv2.INTER_AREA)
    a = pm[..., 3:]; rgb = np.where(a > 0, pm[..., :3] * 255 / np.maximum(a, 1e-6), 0)
    return np.dstack([rgb, a]).round().clip(0, 255).astype(np.uint8)


def make(n, out_dir):
    size = Image.open(src(n)).size; n_out = OUT(n, size)
    out = np.zeros((size[1] * n_out, size[0] * n_out, 4), np.uint8); q, lost, k = PAD * S, [], 0
    for (x, y, w, h), c, a, P in cut(n):
        k += 1; tiny = P['tiny']
        if a is None: glow = None; a = np.full(c.shape[:2], 255, np.uint8); alpha = np.full((c.shape[0] * S, c.shape[1] * S), 255, np.float32)
        elif P['resample']:
            f = a.astype(np.float32); alpha = np.clip(add_back(grow(f), f, 1, 6), *reach(f, 1)); glow = None
        else:
            u, v = answers(a); f = a.astype(np.float32)
            lo, hi = reach(f, 2 if tiny else 1)                                                  # nothing may stick out where the original is clear: no halos
            if tiny: hi += .5 * (hi - lo)                                         # lines one pixel wide need a brighter core to weigh the same
            alpha = (u * (1 - MIX) + v * MIX).mean(2); beside = 1 if tiny else cv2.blur(cv2.dilate(alpha, box(2)), (3, 3)) / 255      # no loose dust around the outline
            alpha = np.clip(add_back(alpha, f, np.maximum(calm(f, 1, 2), 1 if tiny else .85), 40 if tiny else 8, beside), lo, hi)
            edge = cv2.dilate(f, box(1)) - cv2.erode(f, box(1)); glow = grow(1 / (1 + (edge / 140) ** 6)).clip(0, 1) * (not tiny)
            # soft glows stay soft: the models draw lines in them
            alpha = alpha * (1 - glow) + add_back(grow(f), f, 1, 4) * glow
            alpha = np.where((alpha < 6) & (glow < .5), 0, np.where((alpha > 249) & (glow < .5), 255, alpha)); glow *= (alpha < 250) * .5
        if P['resample']: see = resample(c)
        elif re.fullmatch(INK, n): see = ink(*answers(c), c, a)
        else: see = paint(*answers(c), c, (alpha > 0) & (alpha < 250), tiny, P['soft'], P)
        if glow is not None: see = see * (1 - glow[..., None]) + add_back(grow(c), c.astype(np.float32), 1, 4) * glow[..., None]
        if P['clamp'] and a.min() < 255: see, alpha = composite(see, alpha, c, a, P['clamp'])
        if P['colour']: see = match_colour(see, c, a, q, w, h)
        see, solid = see[q:q + h * S, q:q + w * S], a[PAD:-PAD, PAD:-PAD] > 128
        if solid.any(): lost.append(np.abs(shrink(see) - c[PAD:-PAD, PAD:-PAD])[solid].mean())
        out[y * n_out:(y + h) * n_out, x * n_out:(x + w) * n_out] = to_scale(np.dstack([see, alpha[q:q + h * S, q:q + w * S]]), n_out)
    out = bleed(edit(out, n, n_out, settings(n)['edits']))
    p = os.path.join(out_dir, n + '.png'); os.makedirs(os.path.dirname(p), exist_ok=True)
    Image.fromarray(out).save(p, compress_level=4)
    print(n, k, 'frames', out.shape[1], 'x', out.shape[0], f'({n_out}x)', ' difference %.2f' % (np.mean(lost) if lost else 0), flush=True)


def main():
    ap = argparse.ArgumentParser(); ap.add_argument('names', nargs='*'); ap.add_argument('--out', default=os.path.join(ROOT, 'assets_hd'))
    ap.add_argument('--models-only', action='store_true'); o = ap.parse_args()
    if not os.path.exists(EXE): sys.exit(f'Real-ESRGAN not found: {EXE} (set ESRGAN)')
    names = o.names or names_all(); os.makedirs(o.out, exist_ok=True)
    for at in range(0, len(names), 12):
        part = names[at:at + 12]; run_models([a for n in part for _, c, t, P in cut(n) if not P['resample'] for a in (c, t) if a is not None])
        if o.models_only: print(at + len(part), '/', len(names), flush=True); continue
        for n in part: make(n, o.out)
    missing = [n for n in names_all() if not os.path.exists(os.path.join(o.out, n + '.png'))]
    print(len(missing), 'pictures have no HD version yet')


if __name__ == '__main__': main()
