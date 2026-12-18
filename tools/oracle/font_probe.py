"""The original's text layout (imf::FontLayout) on chosen inputs, as the answer key for the port's BmFont.

    .venv/Scripts/python.exe -B tools/oracle/font_probe.py [cases.json] -> build/oracle/fonts.json

Boots the game to its menus (every Font is made by then; imf::Font::Font(path) is hooked to name them), dumps each
font's numbers (line height at +0xc, glyphs from the code -> glyph map at +0x34/+0x38: code, page rect, size, offsets,
advance) and runs FontLayout::CreateMultiline / CreateSimpleLinear on each case:
    {"font": "white_small", "text": "...", "rect": [x, y, w, h], "align": 0..8, "line": 0|1, "fn": "multi"|"linear"}
writing every LayoutEntry (glyph code, x +8, y +0xc, offset x +0x10, offset y +0x14, line +0x18) and the layout's
bounds (+0xc..+0x18). Without a cases file it runs a built-in set (the level 0 texts, alignments, wrapping).
"""
import json, struct, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import boot, emu, record
from unicorn import UC_HOOK_CODE

fonts = {}
def setup(E):
    def h(uc, ad, s, _):
        fonts[uc.reg_read(emu.REGS[0])] = record.std_str(E, uc.reg_read(emu.REGS[1]))
    for n in ("_ZN3imf4FontC1ERKSs", "_ZN3imf4FontC2ERKSs"):
        E.uc.hook_add(UC_HOOK_CODE, h, begin=E.sym[n], end=E.sym[n])

g = boot.Game(setup=setup); E = g.E
while not g.menus or g.frame < 200: g.step()
byname = {Path(p).stem: a for a, p in fonts.items()}


def glyphs(f):
    """The font's code -> glyph map (boost::unordered_map: buckets +0x34, count +0x38, size +0x40)."""
    out = {}
    b, n = E.r32(f + 0x34), E.r32(f + 0x38)
    for i in range(n):
        node = E.r32(b + 4 * i)
        while node:
            code = E.r32(node + 4); gl = node + 8
            out[code] = [E.r32(gl)] + [E.rf(gl + 4 * k) for k in range(1, 7)] + [emu.s32(E.r32(gl + 28))]
            node = E.r32(node)
    return out


def layout(case):
    f = byname[case["font"]]
    out = E.malloc(8); E.uc.mem_write(out, bytes(8))
    rect = E.malloc(16); E.uc.mem_write(rect, struct.pack("<4f", *case["rect"]))
    s = boot.std_string(E, case["text"])
    if case.get("fn", "multi") == "multi":
        E.call("_ZN3imf10FontLayout15CreateMultilineERKNS_4FontERKSsRKNS_6fpRectENS6_13AlignmentEnumENS0_17LineAlignmentEnumE",
               out, f, s, rect, case.get("align", 8), case.get("line", 0))
    else:
        E.call("_ZN3imf10FontLayout18CreateSimpleLinearERKNS_4FontERKSsRKNS_6fpRectENS6_13AlignmentEnumE",
               out, f, s, rect, case.get("align", 8))
    lay = E.r32(out); b, e = E.r32(lay), E.r32(lay + 4)
    ents = []
    for a in range(b, e, 0x1c):
        gl = E.r32(a + 4)
        ents.append([E.r32(gl), E.rf(a + 8), E.rf(a + 12), E.rf(a + 16), E.rf(a + 20), E.r32(a + 24)])
    return {"case": case, "entries": ents, "bounds": [E.rf(lay + 0xc + 4 * k) for k in range(4)]}


CASES = []
for font in ("white_small", "white_small_bold", "white_menu_medium", "white_menu_big"):
    for text in ("Welcome to Anthill!", "wave", "Food:", "1/2", "10", "+5", "Score:", "Final wave!", "a b  c"):
        for align in range(9):
            CASES.append({"font": font, "text": text, "rect": [10.25, 20.5, 200.0, 40.0], "align": align})
    CASES.append({"font": font, "text": "+15", "rect": [0, 0, 480.0, 320.0], "align": 8, "fn": "linear"})
long = ("I'm Mike McMinion, my job is to tell you how to get started. Drag a trail from the hive to the yellow "
        "aphids and back to the hive.")
for w in (363.0, 200.0, 120.0, 60.0):
    for line in (0, 1):
        for align in (0, 7, 8):
            CASES.append({"font": "white_small", "text": long, "rect": [5.0, 3.0, w, 65.0], "align": align, "line": line})
CASES.append({"font": "white_small", "text": "one\ntwo lines\n\nthree", "rect": [0, 0, 300.0, 200.0], "align": 0})
CASES.append({"font": "white_small", "text": "  lead and trail  ", "rect": [0, 0, 300.0, 200.0], "align": 0})
CASES.append({"font": "white_small", "text": "toolongwordthatdoesnotfit at all", "rect": [0, 0, 60.0, 200.0], "align": 8})
CASES.append({"font": "white_small", "text": "tall", "rect": [0, 0, 100.0, 5.0], "align": 8})

cases = json.loads(Path(sys.argv[1]).read_text()) if len(sys.argv) > 1 else CASES
res = {"fonts": {n: {"path": fonts[a], "line_height": emu.s32(E.r32(a + 0xc)), "base": emu.s32(E.r32(a + 8)),
                     "raw": [E.r32(a + 4 * k) for k in range(0, 0x18)], "glyphs": glyphs(a)} for n, a in byname.items()},
       "layouts": [layout(c) for c in cases]}
p = emu.ROOT / "build/oracle/fonts.json"; p.write_text(json.dumps(res))
print(f"{len(byname)} fonts ({', '.join(sorted(byname))}), {len(res['layouts'])} layouts -> {p}")
