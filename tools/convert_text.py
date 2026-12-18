"""Convert the game's text tables (assets/Language/<lang>.csv) to JSON for the port.

  python -I tools/convert_text.py      -> data/text/<lang>.json  {key: text}

The CSV is tab separated, one key per line, fields in double quotes: "key" <TAB> "text" <TAB> "...".
A written \\n becomes a line break, as LocalizationHandler does (the tutorial's typed-out message counts
its characters in bytes of that text: 68 for tutorial_level0_step0, as the oracle shows, TutorialSystem+0x9c).
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets_original/apk/assets/Language"
OUT = ROOT / "data/text"


def unquote(s):
    s = s.strip()
    return s[1:-1] if len(s) >= 2 and s[0] == s[-1] == '"' else s


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for src in sorted(SRC.glob("*.csv")):
        table = {}
        for line in src.read_text(encoding="utf-8-sig").splitlines():
            parts = line.split("\t")
            if len(parts) >= 2 and unquote(parts[0]):
                table[unquote(parts[0])] = unquote(parts[1]).replace("\\n", "\n")
        (OUT / (src.stem + ".json")).write_text(json.dumps(table, ensure_ascii=False, indent=0), encoding="utf-8")
        print(f"{src.name}: {len(table)} keys")


if __name__ == "__main__":
    main()
