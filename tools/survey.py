"""Inventory of the unpacked APK: XML tags and attributes, languages, pictures, fonts, sounds.

The original XML files are not well formed (comment before the declaration, mismatched closing tags,
missing spaces between attributes), so this reads them with a tolerant regex instead of an XML parser.
Usage: python -I tools/survey.py  (needs Pillow for picture sizes) -> prints a report
"""
import collections, csv, io, re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
A = ROOT / "assets_original" / "apk" / "assets"
TAG = re.compile(r"<([A-Za-z_][\w.]*)((?:\s*[\w.]+\s*=\s*\"[^\"]*\")*)\s*/?>")
ATTR = re.compile(r"([\w.]+)\s*=\s*\"([^\"]*)\"")
TEXT = re.compile(r"<([A-Za-z_][\w.]*)>([^<]+)</")


def strip_comments(s): return re.sub(r"<!--.*?-->", "", s, flags=re.S)


def xml_survey(files, title):
    tags, attrs, ex, parents = collections.Counter(), collections.defaultdict(collections.Counter), {}, collections.defaultdict(set)
    for f in files:
        s = strip_comments(f.read_text("utf-8-sig", errors="replace"))
        stack = []
        for m in re.finditer(r"<(/?)([A-Za-z_][\w.]*)((?:\s*[\w.]+\s*=\s*\"[^\"]*\")*)\s*(/?)>", s):
            close, name, at, selfc = m.groups()
            if close:
                if name in stack:
                    while stack and stack.pop() != name: pass
                continue
            tags[name] += 1
            if stack: parents[name].add(stack[-1])
            for k, v in ATTR.findall(at):
                attrs[name][k] += 1; ex.setdefault((name, k), set())
                if len(ex[(name, k)]) < 4 and v: ex[(name, k)].add(v)
            if not selfc: stack.append(name)
        for name, v in TEXT.findall(s):
            v = v.strip()
            if v:
                ex.setdefault((name, None), set())
                if len(ex[(name, None)]) < 4: ex[(name, None)].add(v)
    print(f"\n## {title} ({len(files)} files)\n")
    print("| Tag | Count | Inside | Attributes (count) | Example values |\n|---|---|---|---|---|")
    for t, c in sorted(tags.items(), key=lambda x: -x[1]):
        at = ", ".join(f"{k} ({n})" for k, n in attrs[t].most_common())
        exs = []
        if (t, None) in ex: exs.append("text: " + " / ".join(sorted(ex[(t, None)])[:3]))
        for k in attrs[t]:
            if (t, k) in ex and ex[(t, k)]: exs.append(f"{k}=" + " / ".join(sorted(ex[(t, k)])[:3]))
        print(f"| `{t}` | {c} | {', '.join(sorted(parents[t])) or '-'} | {at or '-'} | {'; '.join(exs)[:220].replace('|', '/')} |")


def languages():
    # Tab separated: key <TAB> "text" <TAB> "comment"
    def load(f):
        rows = [r for r in csv.reader(io.StringIO(f.read_text("utf-8-sig", errors="replace")), delimiter="\t") if r and r[0].strip()]
        return {r[0].strip(): (r[1] if len(r) > 1 else "") for r in rows}
    en = load(A / "Language/en.csv")
    print("\n## Languages\n\n| File | Keys | Missing vs en | Extra vs en |\n|---|---|---|---|")
    for f in sorted((A / "Language").glob("*.csv")):
        d = load(f); print(f"| {f.name} | {len(d)} | {len(set(en) - set(d))} | {len(set(d) - set(en))} |")
    print("\nFirst keys of en.csv:", list(en.items())[:3])
    pre = collections.Counter(k.split("_")[0] for k in en)
    print("Key prefixes:", pre.most_common(20))


def pictures():
    from PIL import Image
    print("\n## Pictures\n\n| File | Size | Mode |\n|---|---|---|")
    n = collections.Counter(); big = []
    for f in sorted(A.rglob("*")):
        if f.suffix.lower() in (".webp", ".png", ".gif") and f.stat().st_size:
            try:
                im = Image.open(f); n[f.parent.name] += 1; big.append((im.size[0] * im.size[1], f.relative_to(A).as_posix(), im.size, im.mode))
            except Exception as e: print("unreadable", f, e)
    for a, p, s, m in sorted(big, reverse=True)[:25]: print(f"| {p} | {s[0]}x{s[1]} | {m} |")
    print("\nReadable pictures per folder:", dict(n), "total", sum(n.values()))
    print("Zero-byte placeholders:", sum(1 for f in A.rglob("*") if f.is_file() and f.stat().st_size == 0))


def atlases():
    print("\n## Atlas descriptors\n")
    for f in sorted(A.rglob("*.txt")):
        lines = [l for l in f.read_text("utf-8", errors="replace").splitlines() if "=" in l]
        print(f"- {f.relative_to(A).as_posix()}: {len(lines)} rects, e.g. `{lines[0]}`")


if __name__ == "__main__":
    xml_survey(sorted((A / "LevelData").glob("*.xml")), "LevelData")
    for g in sorted((A / "GameData").glob("*.xml")): xml_survey([g], f"GameData/{g.name}")
    xml_survey([A / "scene/leaderboard.xml"], "scene/leaderboard.xml")
    languages(); atlases()
    if "--no-pics" not in sys.argv: pictures()
