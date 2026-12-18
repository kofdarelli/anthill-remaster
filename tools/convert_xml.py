"""Convert the game's XML files (LevelData, GameData, Menus/Sprites xml) to JSON, reading them the way
the original does.

  python -I tools/convert_xml.py            -> data/xml/<folder>/<name>.json  (+ prints counts)

The original reads these files with RapidXML through boost::property_tree (read_xml). Several files are
not valid XML, and a strict parser refuses them. The rules below are RapidXML's default behaviour:
- a closing tag's name is not checked (</StartResouces> closes <StartResources>);
- attributes need no space between them (a="1"b="2");
- an element name is anything up to whitespace, '/', '>' or '?', so "<<Wave" (level20.xml line 44)
  is an element named "<Wave" (checked in the oracle: the original reads all 62 spawn objects of level 20);
- comments, the <?xml ...?> declaration (wherever it is) and a byte-order mark are skipped;
- property_tree keeps the text of an element as its value, trimmed, and attributes under "<xmlattr>".
Each element becomes {"tag", "attrs" (in file order), "text", "children"}. Names are kept exactly as
written (the misspelled "Inteval" stays misspelled: the original then does not find "Interval").
"""
import json, re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets_original/apk/assets"
OUT = ROOT / "data/xml"
ELEMENT_NAME = r"[^\s/>?\0]+"          # RapidXML lookup_node_name: anything but whitespace / > ? and NUL ('<' included)
ATTR_NAME = r"[^\s/<>=?!\0]+"          # RapidXML lookup_attribute_name
ENTITIES = {"&lt;": "<", "&gt;": ">", "&amp;": "&", "&quot;": '"', "&apos;": "'"}


def unescape(s):
    s = re.sub(r"&#x([0-9a-fA-F]+);", lambda m: chr(int(m.group(1), 16)), s)
    s = re.sub(r"&#([0-9]+);", lambda m: chr(int(m.group(1))), s)
    for k, v in ENTITIES.items(): s = s.replace(k, v)
    return s


def parse(text, errors=None):
    """Returns the list of top-level elements. Places where RapidXML would stop with an error are added
    to `errors`; the returned tree is then the repaired reading (see DECISIONS.md)."""
    if errors is None: errors = []
    if text.startswith("﻿"): text = text[1:]
    pos, n = 0, len(text); root = {"tag": "", "attrs": [], "text": "", "children": []}; stack = [root]
    while pos < n:
        lt = text.find("<", pos)
        if lt < 0: stack[-1]["text"] += text[pos:]; break
        if lt > pos: stack[-1]["text"] += text[pos:lt]
        if text.startswith("<!--", lt): pos = text.index("-->", lt) + 3; continue
        if text.startswith("<?", lt): pos = text.index("?>", lt) + 2; continue
        if text.startswith("<![CDATA[", lt):
            e = text.index("]]>", lt); stack[-1]["text"] += text[lt + 9:e]; pos = e + 3; continue
        if text.startswith("<!", lt): pos = text.index(">", lt) + 1; continue
        if text.startswith("</", lt):                      # closing tag: the name is not checked
            pos = text.index(">", lt) + 1
            if len(stack) > 1: stack.pop()
            continue
        m = re.compile(ELEMENT_NAME).match(text, lt + 1)
        if m is None:                                     # RapidXML stops here: "expected element name"
            line = text.count("\n", 0, lt) + 1; errors.append(f"line {line}: '<' without an element name (RapidXML: expected element name)")
            pos = lt + 1; continue                        # the repaired reading skips the stray '<'
        el = {"tag": m.group(0), "attrs": [], "text": "", "children": []}; pos = m.end()
        while True:
            while text[pos].isspace(): pos += 1
            if text.startswith("/>", pos): pos += 2; stack[-1]["children"].append(el); break
            if text[pos] == ">": pos += 1; stack[-1]["children"].append(el); stack.append(el); break
            a = re.compile(ATTR_NAME).match(text, pos); pos = a.end()
            while text[pos].isspace(): pos += 1
            if text[pos] != "=": raise ValueError(f"attribute without value at {pos}")
            pos += 1
            while text[pos].isspace(): pos += 1
            q = text[pos]; e = text.index(q, pos + 1); el["attrs"].append([a.group(0), unescape(text[pos + 1:e])]); pos = e + 1
    def tidy(el):
        el["text"] = unescape(el["text"].strip())
        for c in el["children"]: tidy(c)
    tidy(root); return root["children"]


def count(el, tag):
    return (el["tag"] == tag) + sum(count(c, tag) for c in el["children"])


def main():
    files = sorted(list((SRC / "LevelData").glob("*.xml")) + list((SRC / "GameData").glob("*.xml")))
    total = {}
    for f in files:
        errors = []; roots = parse(f.read_text(encoding="utf-8-sig"), errors)
        for e in errors: print(f"  {f.parent.name}/{f.name}: {e}")
        if len(roots) != 1: raise ValueError(f"{f.name}: {len(roots)} top-level elements")
        out = OUT / f.parent.name / (f.stem + ".json"); out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(json.dumps({"source": f"{f.parent.name}/{f.name}", "original_parse_errors": errors, "root": roots[0]}, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
        for t in ("Wave", "SpawnObject", "Deck", "TutorialStep", "Creep", "Resource", "Upgrade", "Territory", "Level"):
            total[(f.parent.name, t)] = total.get((f.parent.name, t), 0) + count(roots[0], t)
    print(f"{len(files)} files -> {OUT.relative_to(ROOT)}")
    for (folder, t), v in sorted(total.items()):
        if v: print(f"  {folder:9} {t:13} {v}")


if __name__ == "__main__":
    main()
