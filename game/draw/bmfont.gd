## An AngelCode BMFont text font of the original (Fonts/*.fnt + its .webp page), laid out into glyph quads in content
## units (page pixels / 2), the way the oracle shows imf::FontLayout's glyphs arriving at the batch (one quad per
## glyph, source rect = the glyph's page rect / 2). Measured on the tutorial message (oracle frame 1500): a glyph's
## pen advances (xadvance - 1) / 2 inside a word and (xadvance + 1) / 2 for a space (as close as half units
## allow), lines are lineHeight / 2 apart, and the lines are centred in the label's box. Line breaking: words
## wrapped at the box width (an approximation of FontLayout::CreateMultiline).
class_name BmFont
extends RefCounted

var page := ""
var line_height := 0.0
var base := 0.0
var chars := {}  # code -> [x, y, w, h, xoff, yoff, xadvance] (page pixels)

static var _fonts := {}


static func get_font(name: String) -> BmFont:
	if _fonts.has(name):
		return _fonts[name]
	var f := BmFont.new()
	var fa := FileAccess.open(Atlas.assets_dir().path_join("Fonts/%s.fnt" % name), FileAccess.READ)
	var re := RegEx.create_from_string("(\\w+)=(\"[^\"]*\"|\\S+)")
	while fa != null and not fa.eof_reached():
		var line := fa.get_line()
		var kv := {}
		for m in re.search_all(line):
			kv[m.get_string(1)] = m.get_string(2).trim_prefix("\"").trim_suffix("\"")
		if line.begins_with("common "):
			f.line_height = float(kv.lineHeight)
			f.base = float(kv.base)
		elif line.begins_with("page "):
			f.page = "Fonts/" + String(kv.file)
		elif line.begins_with("char "):
			f.chars[int(kv.id)] = [float(kv.x), float(kv.y), float(kv.width), float(kv.height), float(kv.xoffset),
				float(kv.yoffset), float(kv.xadvance)]
	_fonts[name] = f
	return f


func advance(code: int) -> float:
	var g: Array = chars.get(code, [0, 0, 0, 0, 0, 0, 1])
	return (g[6] + 1) / 2.0 if code == 32 else (g[6] - 1) / 2.0


## The width the line breaking measures: the full xadvance / 2 per glyph (the oracle's message breaks before
## "yellow" at 363 wide, which the drawn width would still fit).
func wrap_width(t: String) -> float:
	var w := 0.0
	for ch in t:
		w += chars.get(ch.unicode_at(0), [0, 0, 0, 0, 0, 0, 0])[6] / 2.0
	return w


func text_width(t: String) -> float:
	var w := 0.0
	for ch in t:
		w += advance(ch.unicode_at(0))
	return w


## Glyph quads for `text` with its top-left at `pos` (content units), wrapped at `width` (0: no wrapping).
## align: 0 left, 1 centre, 2 right (of `width` measured from pos.x).
## box_h > 0: the lines are centred vertically in a box that high.
func layout(text: String, pos: Vector2, width := 0.0, color := Color.WHITE, align := 0, box_h := 0.0) -> Array:
	var lines: Array = []
	for para in text.split("\n"):
		var cur := ""
		for word in para.split(" "):
			var cand := word if cur.is_empty() else cur + " " + word
			if width > 0.0 and not cur.is_empty() and wrap_width(cand) > width:
				lines.append(cur)
				cur = word
			else:
				cur = cand
		lines.append(cur)
	var out := []
	var y := pos.y
	if box_h > 0.0:
		y += (box_h - lines.size() * line_height / 2) / 2
	for line in lines:
		var x := pos.x
		if align == 1:
			x += (width - text_width(line)) / 2
		elif align == 2:
			x += width - text_width(line)
		for ch in line:
			var g: Array = chars.get(ch.unicode_at(0), [])
			if g.is_empty():
				continue
			if true:  # a space too: the oracle's lists hold it as an empty quad
				out.append([page, Rect2(g[0] / 2, g[1] / 2, g[2] / 2, g[3] / 2), Vector2.ZERO,
					Transform2D(0.0, Vector2(x + g[4] / 2, y + g[5] / 2)), color])
			x += advance(ch.unicode_at(0))
		y += line_height / 2
	return out
