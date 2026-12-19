"""Reviews every HD picture, frame by frame and glyph by glyph, against its original, and ranks what looks wrong.
   python tools/hd/review.py [--hd DIR] [--out DIR] [--sheets] [--zoom N] [name...]
Writes OUT/report.md (ranked) and OUT/report.json (every unit, every number); OUT defaults to build/hd_review.
--sheets also draws contact sheets (OUT/sheets/): each unit's original (nearest, at the HD size) beside its HD
version on grey, so every frame and glyph can be looked at; --zoom N draws crops of the worst N units
(OUT/zoom/); --before DIR (an earlier HD folder) draws original | before | after crops of every unit that changed
(OUT/fixes/) and a sheet of the worst 20 of them.

A unit is a frame of a sheet (Sprites/*.txt, Levels/*.txt), a glyph of a font page (Fonts/*.fnt), or a whole picture.
For each unit the HD version is shrunk back to the original's grid (premultiplied area mean) and measured:
  shift     mean signed colour change per channel (R G B), brightness and saturation, on solid pixels
  mae, p99  mean and 99th percentile of the premultiplied colour + alpha difference (0-255)
  ssim      structural similarity of the premultiplied brightness (1 = same structure)
  halo      share of HD pixels visible where the original is clear (1 px around its shape allowed)
  holes     share of the original's solid core that the HD version made clear
  fringe    share of half-transparent HD edge pixels whose colour the original has nowhere near (> 24 off)
  dark_out  share of visible HD pixels darker, laid over black or white, than anything the original shows within a
            pixel (> 32 off): black lines and fringes the original has not; light_out: lighter (glows, halos)
  bleed     HD pixels visible in the unit's outer border where the original's outer two pixels are clear (art from a
            neighbour)
  grid      how much the original's pixel grid shows inside solid areas (steps every N pixels / steps between; 1 = none)
  checker   the 2- and 4-pixel dither pattern left in flat areas of the shrunk HD version, and in the original
  parts     connected shapes (alpha > 128) in the HD version shrunk / in the original (strokes broken or merged)
  sharp     edge sharpness of the HD version / a plain bicubic enlargement (glyphs: < 1 is blurrier)
  banding   share of smooth HD area with steps (flat runs broken by single jumps): contouring
  seam      tiled pictures: the step where a tile meets the next one / the usual step between neighbours, HD and original
"""
import argparse, json, math, os, re, sys
import cv2
import numpy as np
from PIL import Image
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from upscale import OUT, ROOT, SRC, WRAP_X, WRAP_Y, frames, load, names_all, regions
Image.MAX_IMAGE_PIXELS = None

LIMITS = {        # what counts as a problem (value past the limit); score = how far past, summed
    'shift': 6.0, 'lum': 4.0, 'sat': 6.0, 'mae': 6.0, 'p99': 48.0, 'ssim': .80, 'halo': .004, 'holes': .004,
    'fringe': .02, 'dark_out': .01, 'light_out': .01, 'bleed': 0, 'grid': 1.25, 'checker': 1.2, 'parts': 0, 'sharp': .9, 'banding': .02,
    'seam': 2.0}


def shrink(h, n): return h.reshape(h.shape[0] // n, n, h.shape[1] // n, n, *h.shape[2:]).mean((1, 3))
def lum(rgb): return rgb[..., 0] * .299 + rgb[..., 1] * .587 + rgb[..., 2] * .114
def ssim(a, b):
    if min(a.shape) < 7: return 1.0 - min(1.0, np.abs(a - b).mean() / 64)
    g = lambda x: cv2.GaussianBlur(x, (7, 7), 1.5)
    ma, mb = g(a), g(b); va, vb, cv = g(a * a) - ma * ma, g(b * b) - mb * mb, g(a * b) - ma * mb
    c1, c2 = (.01 * 255) ** 2, (.03 * 255) ** 2
    return float((((2 * ma * mb + c1) * (2 * cv + c2)) / ((ma * ma + mb * mb + c1) * (va + vb + c2))).mean())
def checker(g, flat):
    """Mean strength of the 2-pixel and 4-pixel ordered-dither patterns in flat areas."""
    if flat.sum() < 16: return 0.0
    k2 = np.array([[1, -1], [-1, 1]], np.float32) / 4
    v = np.array([1, 1, -1, -1], np.float32); k4 = np.outer(v, v) / 16
    r = np.abs(cv2.filter2D(g, -1, k2)) + np.abs(cv2.filter2D(g, -1, k4))
    return float(r[flat].mean())
def parts(mask):
    n, _, st, _ = cv2.connectedComponentsWithStats(mask.astype(np.uint8), connectivity=8)
    return int((st[1:, 4] >= 3).sum())


def measure(o, h, S, kind):
    """o: original RGBA crop (uint8), h: HD RGBA crop (uint8, S times larger)."""
    o, h = o.astype(np.float32), h.astype(np.float32); oa, ha = o[..., 3], h[..., 3]
    m = {}
    sa = shrink(ha, S); ph = shrink(h[..., :3] * ha[..., None] / 255, S); po = o[..., :3] * oa[..., None] / 255
    hs = ph * 255 / np.maximum(sa, 1)[..., None]
    solid = (oa > 200) & (sa > 200)
    if solid.sum() >= 4:
        d = (hs - o[..., :3])[solid]; m['shift_rgb'] = [round(float(x), 2) for x in d.mean(0)]
        m['shift'] = float(np.abs(d.mean(0)).max()); m['lum'] = float(lum(hs[solid]).mean() - lum(o[..., :3][solid]).mean())
        sat = lambda c: (c.max(-1) - c.min(-1)).mean()
        m['sat'] = float(sat(hs[solid]) - sat(o[..., :3][solid]))
    any_ = (oa > 8) | (sa > 8)
    if any_.any():
        e = np.abs(np.dstack([ph - po, (sa - oa)[..., None]])).max(2)[any_]
        m['mae'] = float(e.mean()); m['p99'] = float(np.percentile(e, 99))
        m['ssim'] = ssim(lum(po), lum(ph))
    # transparency: shapes, halos, holes, fringes
    if oa.min() < 250:
        near = cv2.dilate((oa > 8).astype(np.uint8), np.ones((3, 3), np.uint8))
        near = cv2.resize(near, (h.shape[1], h.shape[0]), interpolation=cv2.INTER_NEAREST) > 0
        vis = ha > 24
        m['halo'] = float((vis & ~near).sum() / max(vis.sum(), 1))
        core = cv2.erode((oa > 200).astype(np.uint8), np.ones((3, 3), np.uint8))
        core = cv2.resize(core, (h.shape[1], h.shape[0]), interpolation=cv2.INTER_NEAREST) > 0
        m['holes'] = float((core & (ha < 8)).sum() / max(core.sum(), 1))
        rim = (ha > 12) & (ha < 243)
        if rim.sum() >= 8:
            from upscale import spread
            c = spread(o[..., :3].astype(np.uint8), o[..., 3].astype(np.uint8)).astype(np.float32)
            k = np.ones((5, 5), np.uint8)
            lo = cv2.resize(cv2.erode(c, k), (h.shape[1], h.shape[0]), interpolation=cv2.INTER_LINEAR)
            hi = cv2.resize(cv2.dilate(c, k), (h.shape[1], h.shape[0]), interpolation=cv2.INTER_LINEAR)
            off = np.maximum(lo - h[..., :3], h[..., :3] - hi).max(2)
            m['fringe'] = float(((off > 24) & rim).sum() / rim.sum())
        # every visible HD pixel, laid over black and over white, against what the original shows nearby (3 x 3 of its
        # pixels) laid over the same: darker = black lines / fringes the original has not, lighter = glows, halos
        pm = o[..., :3] * oa[..., None] / 255; k = np.ones((3, 3), np.uint8)
        ob, ow = pm, pm + (255 - oa)[..., None]
        up = lambda f: cv2.resize(f, (h.shape[1], h.shape[0]), interpolation=cv2.INTER_LINEAR)
        lob, hib, low, hiw = up(cv2.erode(ob, k)), up(cv2.dilate(ob, k)), up(cv2.erode(ow, k)), up(cv2.dilate(ow, k))
        hb = h[..., :3] * ha[..., None] / 255; hw = hb + (255 - ha)[..., None]
        dark = np.maximum(lob - hb, low - hw).max(2); light = np.maximum(hb - hib, hw - hiw).max(2)
        vis = ha > 24
        m['dark_out'] = float(((dark > 32) & vis).sum() / max(vis.sum(), 1))
        m['light_out'] = float(((light > 32) & vis).sum() / max(vis.sum(), 1))
        bo = np.zeros(oa.shape, bool); bo[:2, :] = bo[-2:, :] = True; bo[:, :2] = bo[:, -2:] = True
        bh = np.zeros(ha.shape, bool); bh[:S, :] = bh[-S:, :] = True; bh[:, :S] = bh[:, -S:] = True
        cl = cv2.erode((oa <= 8).astype(np.uint8), np.ones((3, 3), np.uint8), borderType=cv2.BORDER_CONSTANT, borderValue=1)
        clear = cv2.resize((cl & bo).astype(np.uint8), (h.shape[1], h.shape[0]), interpolation=cv2.INTER_NEAREST) > 0
        m['bleed'] = int((bh & clear & (ha > 24)).sum())
        po_, ph_ = parts(oa > 128), parts(sa > 128)
        m['parts'] = abs(ph_ - po_); m['parts_o'], m['parts_h'] = po_, ph_
    # the original pixel grid showing through (only where there is something to see)
    # inside solid areas (outlines may fall on the grid: a 2-pixel bar has its edges there)
    inner = cv2.resize(cv2.erode((oa > 243).astype(np.uint8), np.ones((5, 5), np.uint8)), (h.shape[1], h.shape[0]), interpolation=cv2.INTER_NEAREST) > 0
    if S > 1 and min(o.shape[:2]) >= 24 and inner.sum() > 64 * S * S:
        g = lum(h[..., :3])
        dx = np.abs(np.diff(g, axis=1)) * inner[:, 1:]; dy = np.abs(np.diff(g, axis=0)) * inner[1:]
        on_x = (np.arange(dx.shape[1]) % S) == S - 1; on_y = (np.arange(dy.shape[0]) % S) == S - 1
        a_, b_ = dx[:, on_x].mean() + dy[on_y].mean(), dx[:, ~on_x].mean() + dy[~on_y].mean()
        if a_ + b_ > .2: m['grid'] = float((a_ + .05) / (b_ + .05))
    # dither pattern left in flat areas
    if solid.sum() >= 32:
        go, gh = lum(o[..., :3]), lum(hs)
        sm = cv2.blur(cv2.blur(go, (4, 4)), (3, 3)); var = cv2.blur(sm * sm, (7, 7)) - cv2.blur(sm, (7, 7)) ** 2
        flat = (np.sqrt(np.maximum(var, 0)) < 2.5) & cv2.erode(solid.astype(np.uint8), np.ones((5, 5), np.uint8)).astype(bool)
        if flat.sum() >= 16:
            m['checker'] = checker(gh, flat); m['checker_o'] = checker(go, flat); m['flat'] = float(flat.mean())
        # banding: in smooth HD areas, single steps between flat runs
        gH = lum(h[..., :3]); sH = cv2.resize(flat.astype(np.uint8), (h.shape[1], h.shape[0]), interpolation=cv2.INTER_NEAREST) > 0
        if sH.sum() > 64:
            q = np.round(gH)
            d = np.diff(q, axis=1); z = d == 0
            step = np.zeros_like(z); step[:, 1:-1] = (np.abs(d[:, 1:-1]) >= 2) & z[:, :-2] & z[:, 2:]
            m['banding'] = float((step & sH[:, 1:]).sum() / sH.sum())
    if kind == 'glyph' and oa.max() > 128:
        def edge_strength(img):
            gx, gy = cv2.Sobel(img, cv2.CV_32F, 1, 0), cv2.Sobel(img, cv2.CV_32F, 0, 1)
            return np.hypot(gx, gy)
        big = cv2.resize(oa, (h.shape[1], h.shape[0]), interpolation=cv2.INTER_CUBIC).clip(0, 255)
        e0, e1 = edge_strength(big), edge_strength(ha)
        top = e0 > np.percentile(e0, 90)
        if top.any(): m['sharp'] = float((np.sort(e1.ravel())[-top.sum():].mean() + 1) / (e0[top].mean() + 1))
    return m


def seam(img, axis):
    """Step where the tile meets its next copy / median step between neighbours, along an axis (colour + alpha)."""
    a = img.astype(np.float32); a = np.dstack([lum(a[..., :3]) * a[..., 3] / 255, a[..., 3]])
    if axis == 1: a = a.transpose(1, 0, 2)
    inner = np.abs(np.diff(a, axis=0)).max(2).mean(1)
    wrap = np.abs(a[0] - a[-1]).max(1).mean()
    return float((wrap + .5) / (np.median(inner) + .5))


def score(m):
    s, why = 0.0, []
    def past(k, v, lim, low=False):
        nonlocal s
        if v is None: return
        bad = v < lim if low else v > lim
        if bad:
            r = (lim / max(v, 1e-6)) if low else ((v + 1e-6) / (lim + 1e-6) if lim else 1 + v / 50)
            s += min(r, 10.0); why.append(f'{k} {v:.3g}')
    past('shift', m.get('shift'), LIMITS['shift']); past('lum', abs(m.get('lum', 0)), LIMITS['lum']); past('sat', abs(m.get('sat', 0)), LIMITS['sat'])
    past('mae', m.get('mae'), LIMITS['mae']); past('p99', m.get('p99'), LIMITS['p99']); past('ssim', m.get('ssim'), LIMITS['ssim'], True)
    for k in ('halo', 'holes', 'fringe', 'dark_out', 'light_out', 'grid', 'banding'): past(k, m.get(k), LIMITS[k])
    past('bleed', m.get('bleed'), 0)
    if m.get('parts'): past('parts', m['parts'], 0)
    if 'checker' in m and m['checker'] > LIMITS['checker'] and m['checker'] > .5 * m.get('checker_o', 0): past('checker', m['checker'], LIMITS['checker'])
    past('sharp', m.get('sharp'), LIMITS['sharp'], True)
    for ax in ('seam_x', 'seam_y'):
        if ax in m and m[ax] > LIMITS['seam'] and m[ax] > 1.5 * m[ax + '_o']: past(ax, m[ax], LIMITS['seam'])
    return s, why


def units(name):
    o = load(name); f = frames(name, (o.shape[1], o.shape[0]))
    kind = 'glyph' if name.startswith('Fonts/') else 'frame'
    return o, ([(r, kind) for r in f] if f else [((0, 0, o.shape[1], o.shape[0]), 'picture')])


def review(names, hd):
    rows = []
    for n in names:
        o, us = units(n); S = OUT(n, (o.shape[1], o.shape[0]))
        p = os.path.join(hd, n + '.png')
        if not os.path.exists(p): rows.append({'name': n, 'unit': None, 'score': 99, 'why': ['missing']}); continue
        H = np.array(Image.open(p).convert('RGBA'))
        for (x, y, w, t), kind in us:
            m = measure(o[y:y + t, x:x + w], H[y * S:(y + t) * S, x * S:(x + w) * S], S, kind)
            if kind == 'picture':
                if re.fullmatch(WRAP_X, n): m['seam_x'], m['seam_x_o'] = seam(H, 1), seam(o, 1)
                if re.fullmatch(WRAP_Y, n): m['seam_y'], m['seam_y_o'] = seam(H, 0), seam(o, 0)
            s, why = score(m)
            rows.append(dict(name=n, unit=[x, y, w, t], kind=kind, S=S, score=round(s, 3), why=why,
                             **{k: (round(float(v), 4) if isinstance(v, (float, np.floating)) else int(v) if isinstance(v, np.integer) else v) for k, v in m.items()}))
    return rows


# ---------------------------------------------------------------- pictures

GREY = (96, 96, 96)
def on_grey(rgba, bg=GREY):
    a = rgba[..., 3:].astype(np.float32) / 255
    return (rgba[..., :3] * a + np.array(bg, np.float32) * (1 - a)).astype(np.uint8)
def pair(o, h, S, cap=None):
    """Original (nearest to the HD size) | HD, on grey. cap: longest side of each half (shrunk if larger)."""
    big = cv2.resize(o, (h.shape[1], h.shape[0]), interpolation=cv2.INTER_NEAREST)
    L, R = on_grey(big), on_grey(h)
    if cap and max(h.shape[:2]) > cap:
        f = cap / max(h.shape[:2]); sz = (max(1, round(h.shape[1] * f)), max(1, round(h.shape[0] * f)))
        L, R = cv2.resize(L, sz, interpolation=cv2.INTER_AREA), cv2.resize(R, sz, interpolation=cv2.INTER_AREA)
    gap = np.full((L.shape[0], 4, 3), 30, np.uint8)
    return np.hstack([L, gap, R])
def label(img, text):
    bar = np.full((14, max(img.shape[1], 8 * len(text) // 1), 3), 20, np.uint8)
    cv2.putText(bar, text, (2, 11), cv2.FONT_HERSHEY_PLAIN, .8, (230, 230, 230), 1, cv2.LINE_AA)
    out = np.full((img.shape[0] + 14, bar.shape[1], 3), 20, np.uint8); out[:14] = bar; out[14:, :img.shape[1]] = img
    return out
def pack(tiles, width=1560):
    rows, row, w, hmax = [], [], 0, 0
    for t in tiles:
        if row and w + t.shape[1] + 6 > width: rows.append((row, hmax)); row, w, hmax = [], 0, 0
        row.append(t); w += t.shape[1] + 6; hmax = max(hmax, t.shape[0])
    if row: rows.append((row, hmax))
    H = sum(hm + 6 for _, hm in rows); out = np.full((max(H, 1), width, 3), 45, np.uint8); y = 0
    for r, hm in rows:
        x = 0
        for t in r: out[y:y + t.shape[0], x:x + t.shape[1]] = t[:, :width - x]; x += t.shape[1] + 6
        y += hm + 6
    return out


def sheets(names, hd, out, flagged):
    """Contact sheets: one set per sheet or font page, the loose pictures of a folder together. Flagged units are
    marked with *."""
    os.makedirs(out, exist_ok=True); made = []; groups = {}
    for n in names:
        o, us = units(n); S = OUT(n, (o.shape[1], o.shape[0])); H = np.array(Image.open(os.path.join(hd, n + '.png')).convert('RGBA'))
        g = groups.setdefault(n if us[0][1] != 'picture' else n.split('/')[0], [])
        for (x, y, w, t), kind in us:
            cap = 360 if kind == 'picture' else 200
            tag = ('*' if (n, (x, y, w, t)) in flagged else '') + (f'{x},{y}' if kind != 'picture' else n.split('/')[-1][:44])
            g.append(label(pair(o[y:y + t, x:x + w], H[y * S:(y + t) * S, x * S:(x + w) * S], S, cap), tag))
    for gname, tiles in groups.items():
        tiles.sort(key=lambda t: -t.shape[0]); sheet = pack(tiles); k = 0
        for at in range(0, sheet.shape[0], 1500):
            k += 1; p = os.path.join(out, re.sub(r'[^\w\[\]-]+', '_', gname) + f'_{k}.png')
            Image.fromarray(sheet[at:at + 1500]).save(p); made.append(p)
    return made


def zooms(rows, hd, out, top):
    os.makedirs(out, exist_ok=True); made = []
    for r in rows[:top]:
        n, (x, y, w, t), S = r['name'], r['unit'], r['S']
        o = load(n)[y:y + t, x:x + w]; H = np.array(Image.open(os.path.join(hd, n + '.png')).convert('RGBA'))[y * S:(y + t) * S, x * S:(x + w) * S]
        if max(o.shape[:2]) > 96:                               # the worst 96 x 96 window (by shrunk difference)
            sa = shrink(H[..., 3].astype(np.float32), S); d = np.abs(shrink(H[..., :3].astype(np.float32) * H[..., 3:] / 255, S) - o[..., :3] * (o[..., 3:] / 255)).max(2) + np.abs(sa - o[..., 3])
            k = cv2.blur(d, (min(96, w), min(96, t))); yy, xx = np.unravel_index(k.argmax(), k.shape)
            x0, y0 = int(np.clip(xx - 48, 0, max(0, w - 96))), int(np.clip(yy - 48, 0, max(0, t - 96)))
            o, H = o[y0:y0 + 96, x0:x0 + 96], H[y0 * S:(y0 + 96) * S, x0 * S:(x0 + 96) * S]
        z = max(1, min(8, 700 // max(H.shape[:2])))
        img = pair(o, H, S); img = cv2.resize(img, None, fx=z, fy=z, interpolation=cv2.INTER_NEAREST)
        p = os.path.join(out, re.sub(r'[^\w\[\]-]+', '_', f'{n}_{x}_{y}') + '.png')
        Image.fromarray(label(img, f"{n} {x},{y} {w}x{t} score {r['score']}: {', '.join(r['why'])}"[:200])).save(p); made.append(p)
    return made


def triple(o, b, a, S, zoom):
    """Original (nearest) | before | after, on grey, zoomed."""
    big = cv2.resize(o, (b.shape[1], b.shape[0]), interpolation=cv2.INTER_NEAREST)
    gap = np.full((b.shape[0], 4, 3), 30, np.uint8)
    img = np.hstack([on_grey(big), gap, on_grey(b), gap, on_grey(a)])
    return cv2.resize(img, None, fx=zoom, fy=zoom, interpolation=cv2.INTER_NEAREST) if zoom > 1 else img


def fixes(rows_before, rows_after, before, after, out, top=20):
    """Before / after crops of every unit that changed (OUT/fixes/), and one sheet of the 20 worst before."""
    os.makedirs(out, exist_ok=True); after_by = {(r['name'], tuple(r['unit'] or ())): r for r in rows_after}; made = []
    cache = {}
    def pics(n):
        if n not in cache: cache.clear(); cache[n] = (load(n), np.array(Image.open(os.path.join(before, n + '.png')).convert('RGBA')), np.array(Image.open(os.path.join(after, n + '.png')).convert('RGBA')))
        return cache[n]
    changed = []
    for r in sorted(rows_before, key=lambda r: (r['name'], -r['score'])):
        if not r['unit'] or not os.path.exists(os.path.join(after, r['name'] + '.png')): continue
        n, (x, y, w, t), S = r['name'], r['unit'], r['S']; o, B, A = pics(n)
        b, a = B[y * S:(y + t) * S, x * S:(x + w) * S], A[y * S:(y + t) * S, x * S:(x + w) * S]
        if np.abs(b.astype(int) - a).max() <= 2: continue
        oc = o[y:y + t, x:x + w]
        if max(oc.shape[:2]) > 96:                                  # where they differ most, 96 x 96 original pixels
            d = cv2.blur(shrink(np.abs(b.astype(np.float32) - a).max(2), S), (min(96, w), min(96, t)))
            yy, xx = np.unravel_index(d.argmax(), d.shape)
            x0, y0 = int(np.clip(xx - 48, 0, max(0, w - 96))), int(np.clip(yy - 48, 0, max(0, t - 96)))
            oc, b, a = oc[y0:y0 + 96, x0:x0 + 96], b[y0 * S:(y0 + 96) * S, x0 * S:(x0 + 96) * S], a[y0 * S:(y0 + 96) * S, x0 * S:(x0 + 96) * S]
        ra = after_by.get((n, tuple(r['unit'])), {})
        img = label(triple(oc, b, a, S, max(1, min(6, 480 // max(b.shape[:2])))),
                    f"{n} {x},{y}: before {r['score']:.2f} ({', '.join(r['why'][:4])}) -> after {ra.get('score', 0):.2f}"[:180])
        p = os.path.join(out, re.sub(r'[^\w\[\]-]+', '_', f'{n}_{x}_{y}') + '.png'); Image.fromarray(img).save(p); made.append(p)
        changed.append((r['score'], img))
    worst = [i for _, i in sorted(changed, key=lambda z: -z[0])[:top]]
    if worst:
        p = os.path.join(out, f'worst{top}_before_after.png'); Image.fromarray(pack(worst, 1900)).save(p); made.append(p)
    return made


def write(rows, out, hd):
    os.makedirs(out, exist_ok=True)
    json.dump(rows, open(os.path.join(out, 'report.json'), 'w'), indent=0, default=float)
    flagged = [r for r in rows if r['score'] > 0]
    by = {}
    for r in flagged:
        for w in r['why']: by.setdefault(w.split()[0], []).append(r)
    L = ['# HD art review', '', f'Pictures from `{os.path.relpath(hd, ROOT)}`. {len({r["name"] for r in rows})} pictures, '
         f'{len(rows)} units (frames, glyphs, whole pictures), {len(flagged)} flagged. Limits: '
         + ', '.join(f'{k} {v}' for k, v in LIMITS.items()) + ' (see tools/hd/review.py for what each measures).', '',
         '## Flags by kind', '', '| measure | units | pictures |', '|---|---|---|']
    for k, v in sorted(by.items(), key=lambda kv: -len(kv[1])):
        L.append(f'| {k} | {len(v)} | {len({r["name"] for r in v})} |')
    L += ['', '## Per picture', '', '| picture | units | flagged | worst score | median mae | median ssim | checker (HD / orig) |', '|---|---|---|---|---|---|---|']
    for n in sorted({r['name'] for r in rows}):
        rs = [r for r in rows if r['name'] == n]; f = [r for r in rs if r['score'] > 0]
        med = lambda k: np.median([r[k] for r in rs if k in r]) if any(k in r for r in rs) else float('nan')
        L.append(f"| {n} | {len(rs)} | {len(f)} | {max([r['score'] for r in rs]):.2f} | {med('mae'):.2f} | {med('ssim'):.3f} | {med('checker'):.2f} / {med('checker_o'):.2f} |")
    L += ['', '## Ranked (worst first)', '', '| # | picture | unit (x, y, w, h) | score | why |', '|---|---|---|---|---|']
    for i, r in enumerate(sorted(flagged, key=lambda r: -r['score'])):
        L.append(f"| {i + 1} | {r['name']} | {r['unit']} | {r['score']:.2f} | {', '.join(r['why'])} |")
    open(os.path.join(out, 'report.md'), 'w', encoding='utf-8').write('\n'.join(L) + '\n')
    return flagged


def main():
    ap = argparse.ArgumentParser(); ap.add_argument('names', nargs='*')
    ap.add_argument('--hd', default=os.path.join(ROOT, 'assets_hd')); ap.add_argument('--out', default=os.path.join(ROOT, 'build', 'hd_review'))
    ap.add_argument('--sheets', action='store_true'); ap.add_argument('--zoom', type=int, default=0)
    ap.add_argument('--before', help='an earlier HD folder: also draw before / after crops of what changed (OUT/fixes/)')
    o = ap.parse_args()
    names = o.names or names_all()
    rows = review(names, o.hd); flagged = write(rows, o.out, o.hd)
    ranked = sorted(flagged, key=lambda r: -r['score'])
    print(f"{len(rows)} units in {len(names)} pictures, {len(flagged)} flagged -> {os.path.join(o.out, 'report.md')}")
    for r in ranked[:25]: print(f"  {r['score']:6.2f} {r['name']} {r['unit']}: {', '.join(r['why'])}")
    if o.sheets: print(len(sheets(names, o.hd, os.path.join(o.out, 'sheets'), {(r['name'], tuple(r['unit'])) for r in flagged})), 'contact sheets')
    if o.zoom: print(len(zooms(ranked, o.hd, os.path.join(o.out, 'zoom'), o.zoom)), 'zoomed crops')
    if o.before:
        rb = review(names, o.before); json.dump(rb, open(os.path.join(o.out, 'report_before.json'), 'w'), indent=0, default=float)
        fb = [r for r in rb if r['score'] > 0]
        print(f"before: {len(fb)} flagged, sum of scores {sum(r['score'] for r in rb):.1f}; after: {len(flagged)} flagged, {sum(r['score'] for r in rows):.1f}")
        print(len(fixes(rb, rows, o.before, o.hd, os.path.join(o.out, 'fixes'))), 'before / after pictures')


if __name__ == '__main__': main()
