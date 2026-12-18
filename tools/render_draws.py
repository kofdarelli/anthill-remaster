"""Paint a draw list (the oracle's, tools/oracle/draw_frames.py, or the port's, same format) into a picture of the
phone's 960x640 screen, with the original sheets. Needs Pillow (system Python).

    python tools/render_draws.py build/oracle/draws/level0_300.json [out.png]

Geometry, as the batch layer builds it (imf::QuadBatch::AddEntry, evidence C + the oracle's entries):
  a quad's corners are (-origin) .. (-origin + (w, h)) in content units, through the model matrix M, then the
  batch's view V (world or menu -> the logical 480x320 screen), then x2 to pixels (AddEntry's matrix argument is
  already content scale x V; static batches and fills get the logical V). Matrices are column-major
  4x4 (x' = m0 x + m4 y + m12, y' = m1 x + m5 y + m13). The source rect is in content units: sheet pixels / 2.
  Colours are Color4B premultiplied, bytes R G B A. TextureFill tiles its texture over the screen rect in world
  units (one texture pixel = half a world unit), shifted by the view.
Not drawn: PrimitiveBatch rectangles (the two in level 0 are clip masks of the tutorial panel and the banner).
"""
import json, sys
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
A = ROOT / "assets_original/apk/assets"
_img = {}


def picture(name):
    if name not in _img:
        p = A / name
        if not p.is_file() or p.stat().st_size == 0:
            p = p.with_suffix(".webp")
        _img[name] = Image.open(p).convert("RGBA") if p.is_file() else None
    return _img[name]


def mul(a, b):   # 2D affine (a, b, c, d, e, f): x' = a x + c y + e, y' = b x + d y + f; a after b
    return (a[0] * b[0] + a[2] * b[1], a[1] * b[0] + a[3] * b[1], a[0] * b[2] + a[2] * b[3], a[1] * b[2] + a[3] * b[3],
            a[0] * b[4] + a[2] * b[5] + a[4], a[1] * b[4] + a[3] * b[5] + a[5])


def aff(m): return (m[0], m[1], m[4], m[5], m[12], m[13])


def inv(t):
    a, b, c, d, e, f = t; det = a * d - b * c
    if abs(det) < 1e-12: return None
    ia, ib, ic, id_ = d / det, -b / det, -c / det, a / det
    return (ia, ib, ic, id_, -(ia * e + ic * f), -(ib * e + id_ * f))


def color(c):
    return (c & 255, c >> 8 & 255, c >> 16 & 255, c >> 24 & 255)


def put(canvas, img, rect, origin, model, view, col, scale):
    """Draw the rect of img (content units) with its corner -origin through view x model, x scale to pixels."""
    if img is None or rect[2] <= 0 or rect[3] <= 0: return
    x0, y0 = int(round(rect[0] * 2)), int(round(rect[1] * 2)); w, h = max(1, int(round(rect[2] * 2))), max(1, int(round(rect[3] * 2)))
    src = img.crop((x0, y0, x0 + w, y0 + h))
    r, g, b, a = color(col)
    if (r, g, b, a) != (255, 255, 255, 255):
        if a == 0: return
        # premultiplied tint: rgb scaled by (c / a), alpha by a
        ch = src.split(); k = [min(1.0, v / a) if a else 0 for v in (r, g, b)]
        ch = [c.point(lambda p, k=k[i]: int(p * k)) for i, c in enumerate(ch[:3])] + [ch[3].point(lambda p: p * a // 255)]
        src = Image.merge("RGBA", ch)
    # src pixel (u, v) -> local content (-ox + u / 2, -oy + v / 2) -> screen pixels
    t = mul((scale, 0, 0, scale, 0, 0), mul(aff(view), mul(aff(model), (0.5, 0, 0, 0.5, -origin[0], -origin[1]))))
    it = inv(t)
    if it is None: return
    layer = src.transform(canvas.size, Image.AFFINE, data=(it[0], it[2], it[4], it[1], it[3], it[5]), resample=Image.BILINEAR)
    canvas.alpha_composite(layer)


FOCAL = 160.0                  # System::UpdateProjection: perspective (H/W, 1, -1, w = -z) on the 960 x 640 screen:
CENTRE = (240.0, 160.0)        # H/2 = 320 px = 160 units from the screen's centre per unit of x / -z


def layer_view(v, depth):
    """A static batch view with a z translation (the parallax layers: view = (-camera centre, -161 / zoom)) is a
    perspective one: an entry of depth N lands at (240, 160) + (p - c) x 160 / (161 / zoom - N). Without z: v itself."""
    if abs(v[14]) < 1e-9: return v
    k = FOCAL / (-v[14] - depth)
    return [k, 0, 0, 0, 0, k, 0, 0, 0, 0, 1, 0, CENTRE[0] + k * v[12], CENTRE[1] + k * v[13], 0, 1]


def render(d):
    px = d.get("pixels", [960, 640]); scale = px[0] / d["screen"][0]
    canvas = Image.new("RGBA", tuple(px), (0, 0, 0, 255))
    pview = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
    for o in d["ops"]:
        k = o[0]
        if k == "quad":
            _, batch, tex, col, rect, origin, flags, model, view = o
            if abs(view[11] + 1) < 1e-6:
                # the air group: AddEntry's matrix is the parallax perspective P (System::UpdateProjection x the
                # world view); a quad at model z lands at pixel (P (x, y, z, 1)).xy / (D - z), D = P[15]
                zm, d = model[14], view[15]
                k = 320.0 / (d - zm)
                view = [k, 0, 0, 0, 0, k, 0, 0, 0, 0, 1, 0, (view[12] - 480 * zm) / (d - zm), (view[13] - 320 * zm) / (d - zm), 0, 1]
                view = [v * 2 / scale for v in view]
            put(canvas, picture(tex), rect, origin, model, view, col, scale / 2)   # AddEntry's view has the content scale
        elif k == "pbegin":
            pview = o[2]
        elif k == "prect":
            # PrimitiveBatch::DrawRect through the batch's view, a premultiplied colour
            r, c = o[1], color(o[2])
            if c[3] == 0: continue
            t = mul((scale, 0, 0, scale, 0, 0), aff(pview))
            pts = [(t[0] * x + t[2] * y + t[4], t[1] * x + t[3] * y + t[5]) for x, y in
                   ((r[0], r[1]), (r[0] + r[2], r[1]), (r[0] + r[2], r[1] + r[3]), (r[0], r[1] + r[3]))]
            layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
            a = c[3]
            ImageDraw.Draw(layer).polygon(pts, fill=(min(255, c[0] * 255 // a), min(255, c[1] * 255 // a), min(255, c[2] * 255 // a), a))
            canvas.alpha_composite(layer)
        elif k == "shaded":
            # ShadedQuad::Draw: triangles (v0, v2, v1), (v1, v2, v3), a colour per point (r, g, b, a bytes), drawn
            # by the canvas with plain alpha blending; points in screen units
            p = [(o[2][2 * i] * scale, o[2][2 * i + 1] * scale) for i in range(4)]
            cs = [((c & 255), (c >> 8) & 255, (c >> 16) & 255, (c >> 24) & 255) for c in o[3]]
            layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0)); lp = layer.load()
            for tri in ((0, 2, 1), (1, 2, 3)):
                (x0, y0), (x1, y1), (x2, y2) = (p[i] for i in tri)
                den = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2)
                if abs(den) < 1e-9: continue
                for y in range(max(0, int(min(y0, y1, y2))), min(canvas.size[1], int(max(y0, y1, y2)) + 1)):
                    for x in range(max(0, int(min(x0, x1, x2))), min(canvas.size[0], int(max(x0, x1, x2)) + 1)):
                        px_, py_ = x + 0.5, y + 0.5
                        a = ((y1 - y2) * (px_ - x2) + (x2 - x1) * (py_ - y2)) / den
                        b = ((y2 - y0) * (px_ - x2) + (x0 - x2) * (py_ - y2)) / den
                        g = 1 - a - b
                        if a < 0 or b < 0 or g < 0: continue
                        lp[x, y] = tuple(int(a * cs[tri[0]][i] + b * cs[tri[1]][i] + g * cs[tri[2]][i]) for i in range(4))
            canvas.alpha_composite(layer)
        elif k == "static":
            for e in d["statics"].get(str(o[1]), []):
                if e[0] == "m":
                    _, tex, model, rect, col, origin, flags, depth = e
                    put(canvas, picture(tex), rect, origin, model, layer_view(o[3], depth), col, scale)
        elif k == "fill":
            _, tex, blend, mode, rect, s, col, view = o
            img = picture(tex)
            if img is None: continue
            tw, th = img.size[0] / 2, img.size[1] / 2         # world units per tile
            v = aff(view); iv = inv(v)
            # screen rect -> world rect, then tiles covering it
            xs = [iv[0] * x + iv[2] * y + iv[4] for x in (rect[0], rect[0] + rect[2]) for y in (rect[1], rect[1] + rect[3])]
            ys = [iv[1] * x + iv[3] * y + iv[5] for x in (rect[0], rect[0] + rect[2]) for y in (rect[1], rect[1] + rect[3])]
            import math
            for ty in range(math.floor(min(ys) / th), math.ceil(max(ys) / th)):
                for tx in range(math.floor(min(xs) / tw), math.ceil(max(xs) / tw)):
                    m = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, tx * tw, ty * th, 0, 1]
                    put(canvas, img, [0, 0, tw, th], [0, 0], m, view, col if col else 0xFFFFFFFF, scale)
    return canvas.convert("RGB")


if __name__ == "__main__":
    src = Path(sys.argv[1]); d = json.loads(src.read_text())
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else src.with_suffix(".png")
    render(d).save(out); print(out)
