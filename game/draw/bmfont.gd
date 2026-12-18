## An AngelCode BMFont text font of the original (Fonts/*.fnt + its .webp page) and imf::FontLayout, the original's
## text layout, ported from the code (CreateMultiline 0x265100, CreateSimpleLinear 0x264ad8, Align 0x2632f4,
## CalculateBounds 0x262b1c, fpRect::GetAlignedPosition 0x2f97a0, FontLayout::Draw 0x2640b8) and checked entry for
## entry against the original on 356 layouts (tools/oracle/font_probe.py -> build/oracle/fonts.json,
## game/tests/font_check.gd).
##
## imf::Font keeps every number in content units: the page rect, size and offsets / 2 as floats, the advance
## int(xadvance / 2) and the line height int(lineHeight / 2) (all eight fonts, every glyph, equal to the original's
## tables). A code the font lacks takes the file's first glyph. Kerning pairs (map_title only) add amount / 2.
##
## A layout is a list of entries [glyph, x, y, offset x, offset y, line]: the pen starts at 0 on each line and moves
## int(pen + advance + kerning); a glyph sits at (pen + xoffset + kerning, line top + yoffset). The quad of an entry is
## drawn at (x + offset x, y + offset y) through the label's matrix (FontLayout::Draw).
class_name BmFont
extends RefCounted

var name := ""
var page := ""
var line_height := 0  # int(lineHeight / 2)
var chars := {}  # code -> [code, x, y, w, h, xoff, yoff, advance(int)] (content units)
var first: Array = []
var kerning := {}  # (first << 16 | second & 0xffff) -> amount / 2

static var _fonts := {}


static func get_font(fname: String) -> BmFont:
	if _fonts.has(fname):
		return _fonts[fname]
	var f := BmFont.new()
	f.name = fname
	var fa := FileAccess.open(Atlas.assets_dir().path_join("Fonts/%s.fnt" % fname), FileAccess.READ)
	var re := RegEx.create_from_string("(\\w+)=(\"[^\"]*\"|\\S+)")
	while fa != null and not fa.eof_reached():
		var line := fa.get_line()
		var kv := {}
		for m in re.search_all(line):
			kv[m.get_string(1)] = m.get_string(2).trim_prefix("\"").trim_suffix("\"")
		if line.begins_with("common "):
			f.line_height = int(kv.lineHeight) / 2
		elif line.begins_with("page "):
			f.page = "Fonts/" + String(kv.file)
		elif line.begins_with("char "):
			var g := [int(kv.id), float(kv.x) / 2, float(kv.y) / 2, float(kv.width) / 2, float(kv.height) / 2,
				float(kv.xoffset) / 2, float(kv.yoffset) / 2, int(int(kv.xadvance) / 2)]
			f.chars[int(kv.id)] = g
			if f.first.is_empty():
				f.first = g
		elif line.begins_with("kerning "):
			f.kerning[(int(kv.first) << 16) | (int(kv.second) & 0xffff)] = float(kv.amount) / 2
	_fonts[fname] = f
	return f


func glyph(code: int) -> Array:
	return chars.get(code, first)


func _kern(prev: int, code: int) -> float:
	if kerning.is_empty():
		return 0.0
	return kerning.get(((prev << 16) | (code & 0xffff)) & 0xffffffff, 0.0)


static func _codes(text: String) -> Array:
	var out := []
	for ch in text:
		out.append(ch.unicode_at(0))
	return out


## FontLayout::CreateMultiline(font, text, rect, alignment, line alignment): lines while (line top + line height)
## fits the rect's height; leading spaces of a line dropped; "\n" ends a line; a glyph past the rect's width breaks
## the line at the last space (glyphs after it are taken back, also from earlier lines if no space is found).
func create_multiline(text: String, rect: Rect2, align: int, line_align: int) -> Array:
	var cs := _codes(text)
	var ents: Array = []
	var y := 0
	var li := 0
	var pos := 0
	while float(y + line_height) <= rect.size.y:
		while pos < cs.size() and cs[pos] == 32:
			cs.remove_at(pos)
		var pen := 0
		var prev := -1
		var placed := false
		var i := pos
		var next_start := cs.size()
		while i < cs.size():
			var c: int = cs[i]
			var g := glyph(c)
			if c == 10:
				cs.remove_at(i)
				next_start = i
				break
			if rect.size.x < float(pen) + g[5] + g[3]:
				var j := i
				while true:
					if cs[j] == 32:
						next_start = j + 1
						break
					j -= 1
					if j < 0:
						next_start = j + 1
						if cs[next_start] == 32:
							next_start += 1
						break
					if cs[j] == 32:
						next_start = j + 1
						if cs[next_start] == 32:
							next_start += 1
						break
					ents.pop_back()
				break
			var k := _kern(prev, c)
			ents.append([g, float(pen) + g[5] + k, float(y) + g[6], 0.0, 0.0, li])
			pen = int(float(pen) + float(g[7]) + k)
			placed = true
			prev = c
			i += 1
		if placed:
			li += 1
		y += line_height
		pos = next_start
	align_entries(ents, rect, align, line_align)
	return ents


## FontLayout::CreateSimpleLinear(font, text, rect, alignment): one line, no wrapping, then Align (per line).
func create_simple_linear(text: String, rect: Rect2, align: int) -> Array:
	var ents: Array = []
	var pen := 0
	var prev := -1
	for c in _codes(text):
		var g := glyph(c)
		var k := _kern(prev, c)
		ents.append([g, float(pen) + g[5] + k, g[6], 0.0, 0.0, 0])
		pen = int(float(pen) + float(g[7]) + k)
		prev = c
	align_entries(ents, rect, align, 0)
	return ents


## FontLayout::CalculateBounds(entries, first, count): the box of the glyphs that have a size (spaces do not count),
## each glyph from its pen position to pen + advance, a line height high from its line's top.
func bounds(ents: Array, from := 0, count := -1) -> Rect2:
	if ents.is_empty():
		return Rect2()
	if count < 0:
		count = ents.size() - from
	var l := INF
	var t := INF
	var r := -INF
	var b := -INF
	for n in range(from, from + count):
		var e: Array = ents[n]
		var g: Array = e[0]
		if not (g[3] > 0.0 or g[4] > 0.0):
			continue
		var top: float = e[2] - g[6]
		var left: float = e[1] - g[5]
		l = minf(l, left)
		t = minf(t, top)
		r = maxf(r, left + float(g[7]))
		b = maxf(b, top + float(line_height))
	return Rect2(l, t, r - l, b - t)


## fpRect::GetAlignedPosition(alignment, size): 0 centre, 1 top centre, 2 top right, 3 right middle, 4 bottom right,
## 5 bottom centre, 6 bottom left, 7 left middle, 8 top left.
static func aligned(rect: Rect2, align: int, size: Vector2) -> Vector2:
	var x := rect.position.x
	var y := rect.position.y
	match align:
		0, 1, 5:
			x = rect.position.x + (rect.size.x - size.x) * 0.5
		2, 3, 4:
			x = (rect.size.x + rect.position.x) - size.x
	match align:
		0, 3, 7:
			y = rect.position.y + (rect.size.y - size.y) * 0.5
		4, 5, 6:
			y = (rect.size.y + rect.position.y) - size.y
	return Vector2(x, y)


## FontLayout::Align: x offsets per line (line alignment 0) or for the whole block (1), y offset for the whole block.
func align_entries(ents: Array, rect: Rect2, align: int, line_align: int) -> void:
	if line_align == 1:
		var bb := bounds(ents)
		var p := aligned(rect, align, bb.size)
		for e in ents:
			e[3] = p.x
	else:
		var start := 0
		var line := 0
		for i in ents.size():
			if i + 1 >= ents.size() or int(ents[i + 1][5]) != line:
				var bb := bounds(ents, start, i + 1 - start)
				var p := aligned(rect, align, bb.size)
				for n in range(start, i + 1):
					ents[n][3] = p.x
				start = i + 1
				line += 1
	var all := bounds(ents)
	var py := aligned(rect, align, all.size).y
	for e in ents:
		e[4] = py


## FontLayout::Draw(batch, colour, matrix): one quad per entry (the first `count` entries; -1 all), its model the
## matrix moved to the matrix x (x + offset x, y + offset y). Quads in the Visualizer's format.
func draw(ents: Array, xf: Transform2D, color: Color, count := -1) -> Array:
	var out := []
	var n := ents.size() if count < 0 else mini(count, ents.size())
	for i in n:
		var e: Array = ents[i]
		var g: Array = e[0]
		var t := xf
		t.origin = xf * Vector2(e[1] + e[3], e[2] + e[4])
		out.append([page, Rect2(g[1], g[2], g[3], g[4]), Vector2.ZERO, t, color])
	return out


## The pen width of a single line (no alignment), as CreateSimpleLinear measures it.
func text_width(t: String) -> float:
	var pen := 0
	var prev := -1
	for c in _codes(t):
		var k := _kern(prev, c)
		pen = int(float(pen) + float(glyph(c)[7]) + k)
		prev = c
	return float(pen)
