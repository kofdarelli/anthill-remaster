"""Makes the Windows game in build/release: one program (Anthill.exe, the game's code and scenes packed in, the icon on
it) and, next to it, the data it reads at run time (GameRoot: the program's own folder): the converted values and
texts (data/), the original pictures, fonts and scene files (assets_original/apk/assets) and the HD pictures
(assets_hd/). Like 9 Heroes' tools/build_release.py: files are copied when new or changed, and files no longer part of
the game are removed, so the folder is always what this script would make from scratch.
    python tools/build_release.py [--clean]      (--clean: build/release removed first)
Needs the Godot 4.7.2 Windows export template (9 Heroes' build/tools/templates) and the icon (tools/pc/make_icon.py,
made here when missing)."""
import os, shutil, subprocess, sys
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent
GODOT = Path(os.environ.get("GODOT", r"C:\Users\PC\Downloads\9heroes\project\build\tools\godot\Godot_v4.7.2-stable_win64_console.exe"))
OUT = ROOT / "build" / "release"
EXE = OUT / "Anthill.exe"


subprocess.run(["bash", str(ROOT / "tools/native/build.sh"), "windows"], check=True)  # the native library first


def copy(a, b, keep=lambda p: True):
    """Copies what is new or changed, and removes files that are no longer part of the game."""
    want = {p.relative_to(a) for p in a.rglob("*") if p.is_file() and keep(p)}
    for r in want:
        s, d = a / r, b / r
        if not d.exists() or d.stat().st_size != s.stat().st_size or d.stat().st_mtime < s.stat().st_mtime:
            d.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(s, d)
    if b.exists():
        for p in b.rglob("*"):
            if p.is_file() and p.relative_to(b) not in want:
                p.unlink()
    return len(want)


if "--clean" in sys.argv and OUT.exists():
    shutil.rmtree(OUT)
OUT.mkdir(parents=True, exist_ok=True)
if not (ROOT / "game/pc/icon.ico").exists():
    subprocess.run([sys.executable, str(ROOT / "tools/pc/make_icon.py")], check=True)
# the class cache and the icon's import first (a fresh checkout has neither)
subprocess.run([GODOT, "--headless", "--path", ROOT / "game", "--import"], capture_output=True)
r = subprocess.run([GODOT, "--headless", "--path", ROOT / "game", "--export-release", "Windows", EXE],
                   capture_output=True, text=True, encoding="utf8", errors="replace")
bad = [l for l in (r.stdout + r.stderr).splitlines() if "ERROR" in l and "at exit" not in l and "still in use" not in l]
if bad or not EXE.exists():
    sys.exit("export failed:\n" + "\n".join(bad[:10]))
print(copy(ROOT / "data", OUT / "data", lambda p: p.suffix in (".json", ".ogg", ".wav")),
      "value, text, music and sound files")   # data/music (convert_music.py), data/sound (convert_sounds.py)
print(copy(ROOT / "assets_original/apk/assets", OUT / "assets_original/apk/assets",
           lambda p: p.relative_to(ROOT / "assets_original/apk/assets").parts[0] in
           ("Backdrops", "Fonts", "Levels", "Menus", "Sprites", "Textures")),
      "original pictures, fonts and scenes")
print(copy(ROOT / "assets_hd", OUT / "assets_hd", lambda p: p.suffix in (".png", ".webp")), "HD pictures")
size = sum(p.stat().st_size for p in OUT.rglob("*") if p.is_file())
print(f"build/release: {size / 1e6:.0f} MB, {EXE}")
