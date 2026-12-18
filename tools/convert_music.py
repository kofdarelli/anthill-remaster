"""Convert the game's music (Musepack SV7, Music/*.mpc) to Ogg Vorbis for Godot, with the ffmpeg already on
this PC (the owner's choice, DECISIONS.md item 5). The .mp3 files next to them in the APK are empty (0 bytes).

  python -I tools/convert_music.py      -> data/music/<name>.ogg, and prints durations before/after
"""
import json, shutil, subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets_original/apk/assets/Music"
OUT = ROOT / "data/music"


def duration(ffprobe, p):
    r = subprocess.run([ffprobe, "-v", "error", "-show_entries", "format=duration", "-of", "json", str(p)], capture_output=True, text=True, check=True)
    return float(json.loads(r.stdout)["format"]["duration"])


def main():
    ffmpeg, ffprobe = shutil.which("ffmpeg"), shutil.which("ffprobe")
    if not ffmpeg or not ffprobe: raise SystemExit("ffmpeg/ffprobe not found on PATH")
    OUT.mkdir(parents=True, exist_ok=True)
    for src in sorted(SRC.glob("*.mpc")):
        dst = OUT / (src.stem + ".ogg")
        subprocess.run([ffmpeg, "-v", "error", "-y", "-i", str(src), "-c:a", "libvorbis", "-q:a", "6", str(dst)], check=True)
        a, b = duration(ffprobe, src), duration(ffprobe, dst)
        print(f"{src.name:28} {a:6.1f} s -> {dst.name:26} {b:6.1f} s  {dst.stat().st_size // 1024:5} KB" + ("" if abs(a - b) < 0.1 else "  LENGTH DIFFERS"))


if __name__ == "__main__":
    main()
