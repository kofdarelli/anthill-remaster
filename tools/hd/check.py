"""Checks every HD picture against its original. Stops with an error when anything fails.
   python tools/hd/check.py [--hd DIR] [name...]
Adapted from the 9 Heroes remaster's tools/hd/check.py. Places are compared on the original's grid:
1 px = 1 original pixel = N HD pixels (N = 4, or 2 for the big sheets: upscale.OUT)."""
import argparse, collections, os, sys
import cv2
import numpy as np
from PIL import Image
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from upscale import OUT, ROOT, box, dedither, frames, load, names_all, regions, settings, spread
Image.MAX_IMAGE_PIXELS = None
OUTLINE = 1.0        # px the visible outline of a frame may move
CLOSE = 10.0         # mean colour difference (0-255) of the shrunk HD picture
FINE = 1.0           # fine detail, HD / plain enlargement
KEPT = .90           # detail the original had, share still there after shrinking
FRINGE = .01         # share of edge pixels whose colour the original does not have nearby


def grow(r, n): return cv2.resize(r.astype(np.float32), (r.shape[1] * n, r.shape[0] * n), interpolation=cv2.INTER_CUBIC).reshape(r.shape[0] * n, r.shape[1] * n, *r.shape[2:])
def shrink(h, n): return h.reshape(h.shape[0] // n, n, h.shape[1] // n, n, *h.shape[2:]).mean((1, 3))
def bounds(a, level):
    ys, xs = np.where((a > level).any(1))[0], np.where((a > level).any(0))[0]
    return None if not len(ys) else np.array([xs[0], ys[0], xs[-1] + 1, ys[-1] + 1], float)
def fine(h): return np.abs(h - cv2.GaussianBlur(h, (0, 0), 2.0))


def check(name, hd_dir):
    bad = collections.defaultdict(list); path = os.path.join(hd_dir, name + '.png')
    if not os.path.exists(path): return {'file exists': ['missing']}, {}
    o = load(name); hi = Image.open(path); S = OUT(name, (o.shape[1], o.shape[0]))
    if hi.size != (o.shape[1] * S, o.shape[0] * S): return {'size is Nx': [f'{hi.size}, expected {S}x']}, {}
    h = np.array(hi.convert('RGBA')); listed = frames(name, (o.shape[1], o.shape[0])) or [(0, 0, o.shape[1], o.shape[0])]
    inside = np.zeros(h.shape[:2], bool)
    for x, y, w, t in regions(name, o)[0]: inside[y * S:(y + t) * S, x * S:(x + w) * S] = True
    out = int(((h[..., 3] > 0) & ~inside).sum())
    if out: bad['nothing outside the frames'].append(f'{out} pixels')
    sums = np.zeros(8)
    for r in listed:
        x, y, w, t = r; a, b = o[y:y + t, x:x + w], h[y * S:(y + t) * S, x * S:(x + w) * S]
        oa, ha = a[..., 3].astype(np.float32), b[..., 3].astype(np.float32); big = grow(oa, S).clip(0, 255)
        if (oa > 32).any() != (ha > 32).any(): bad['frames in their places'].append(f'{r} empty in one of the two'); continue
        if not (oa > 32).any(): continue
        for level in {32, max(32, round(oa.max() / 2))}:                          # faint, and half as solid as the original frame gets
            p, q = bounds(big, level), bounds(ha, level); e = [z for z in (bounds(big, level * .6), p, bounds(big, level * 1.5)) if z is not None]
            if (p is None) != (q is None): bad['outline'].append(f'{r} level {level}: gone'); continue
            if p is None or q is None: continue
            move = np.maximum(np.min(e, 0) - q, q - np.max(e, 0)).max() / S       # a soft edge has no exact place: anywhere from 60% to 150% of the level
            if move > OUTLINE: bad['outline'].append(f'{r} level {level}: moved {move:.2f} px')
        c = spread(a[..., :3], a[..., 3]).astype(np.float32); hc = b[..., :3].astype(np.float32)
        wa = oa[..., None] / 255; pa = c * wa; pb = shrink(hc * (ha[..., None] / 255), S); see = oa > 8
        sums[0] += np.abs(pa - pb)[see].mean(1).sum() + np.abs(oa - shrink(ha, S))[see].sum(); sums[1] += see.sum()
        # detail is measured against what went to the models: where an override smooths the dither first, the dither
        # is not detail to keep
        cd = dedither(c.astype(np.uint8), settings(name, r)['dedither']).astype(np.float32); pd = cd * wa
        g0, g1 = (grow(cd, S) * big[..., None] / 255).clip(0, 255).mean(2), (hc * ha[..., None] / 255).mean(2)
        sums[2] += fine(g0).sum(); sums[3] += fine(g1).sum()
        s0, s1 = pd.mean(2), pb.mean(2); sums[4] += np.abs(s0 - cv2.blur(s0, (3, 3))).sum(); sums[5] += np.abs(s1 - cv2.blur(s1, (3, 3))).sum()
        rim = (ha > 12) & (ha < 243)
        if rim.any():
            lo, up = [cv2.resize(f(c, box(2)), None, fx=S, fy=S, interpolation=cv2.INTER_LINEAR) for f in (cv2.erode, cv2.dilate)]
            off = np.maximum(lo - hc, hc - up).max(2); sums[6] += ((off > 24) & rim).sum(); sums[7] += rim.sum()
    val = {'close': sums[0] / max(sums[1], 1), 'fine': (sums[3] + 1) / (sums[2] + 1), 'kept': (sums[5] + 1) / (sums[4] + 1), 'fringe': sums[6] / max(sums[7], 1)}
    if val['close'] > CLOSE: bad['close to the original'].append(f"{val['close']:.2f}")
    if val['fine'] < FINE: bad['fine detail'].append(f"{val['fine']:.3f} of a plain enlargement")
    if val['kept'] < KEPT: bad['original detail kept'].append(f"{val['kept']:.3f}")
    if val['fringe'] > FRINGE: bad['clean transparent edges'].append(f"{val['fringe'] * 100:.1f}% of edge pixels")
    return bad, dict(val, frames=len(listed), px=h.shape[0] * h.shape[1], side=max(h.shape[:2]))


def main():
    ap = argparse.ArgumentParser(); ap.add_argument('names', nargs='*'); ap.add_argument('--hd', default=os.path.join(ROOT, 'assets_hd')); o = ap.parse_args()
    names = o.names or names_all(); all_ = {n: check(n, o.hd) for n in names}; v = {n: r[1] for n, r in all_.items() if r[1]}
    for k, t in (('close', 'difference after shrinking'), ('fine', 'fine detail / plain enlargement'), ('kept', 'original detail kept'), ('fringe', 'edge pixels off colour')):
        z = sorted((v[n][k], n) for n in v)
        if z: print(f'{t}: middle {z[len(z) // 2][0]:.3f}, lowest', ', '.join(f'{n} {a:.3f}' for a, n in z[:3]), '| highest', ', '.join(f'{n} {a:.3f}' for a, n in z[-3:]))
    px = sum(i['px'] for i in v.values()); print(f"{len(v)} pictures, {sum(i['frames'] for i in v.values())} frames, {px / 1e6:.0f} million pixels")
    print(f'memory when all are loaded: {px * 4 / 2**30:.2f} GiB, with mipmaps {px * 16 / 3 / 2**30:.2f} GiB; longest side', max((i['side'], n) for n, i in v.items()) if v else '-')
    failed = 0
    for c in ('file exists', 'size is Nx', 'frames in their places', 'outline', 'nothing outside the frames', 'clean transparent edges', 'close to the original', 'fine detail', 'original detail kept'):
        f = {n: r[0][c] for n, r in all_.items() if c in r[0]}; failed += len(f)
        print(f"{'FAIL' if f else 'ok  '} {c}: {len(names) - len(f)} of {len(names)} pictures pass")
        for n, w in f.items(): print('      ', n, '; '.join(w[:3]), f'(+{len(w) - 3} more)' if len(w) > 3 else '')
    if failed: sys.exit(f'{failed} failures')
    print('ALL CHECKS PASS')


if __name__ == '__main__': main()
