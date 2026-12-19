"""Convert the game's sound effects (Sounds/*.wav in the APK; the .caf files next to them are empty, 0 bytes) for Godot,
with the ffmpeg already on this PC, as tools/convert_music.py does for the music.

  python -I tools/convert_sounds.py      -> data/sound/<name>.wav, and prints each file's rate, length before/after

The effects stay 16-bit PCM WAV at their own sample rate (22050 or 44100 Hz, mono): Godot plays WAV without decoding
and loops it without a gap (the ambience and the pilot ant's loop are played looped). ffmpeg rewrites each file as a
plain RIFF/WAVE (fmt + data, no extra chunks), so Godot's AudioStreamWAV.load_from_file reads every one of them.
"""
import json, shutil, subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets_original/apk/assets/Sounds"
OUT = ROOT / "data/sound"


def probe(ffprobe, p):
    r = subprocess.run([ffprobe, "-v", "error", "-show_entries", "stream=sample_rate,channels,codec_name:format=duration",
                        "-of", "json", str(p)], capture_output=True, text=True, check=True)
    d = json.loads(r.stdout)
    s = d["streams"][0]
    return float(d["format"]["duration"]), int(s["sample_rate"]), int(s["channels"]), s["codec_name"]


def main():
    ffmpeg, ffprobe = shutil.which("ffmpeg"), shutil.which("ffprobe")
    if not ffmpeg or not ffprobe: raise SystemExit("ffmpeg/ffprobe not found on PATH")
    OUT.mkdir(parents=True, exist_ok=True)
    bad = 0
    for src in sorted(SRC.glob("*.wav")):
        dst = OUT / src.name
        a, rate, ch, _ = probe(ffprobe, src)
        subprocess.run([ffmpeg, "-v", "error", "-y", "-i", str(src), "-map_metadata", "-1", "-fflags", "+bitexact",
                        "-c:a", "pcm_s16le", "-ar", str(rate), "-ac", str(ch), str(dst)], check=True)
        b, rate2, ch2, codec = probe(ffprobe, dst)
        ok = abs(a - b) < 0.002 and rate2 == rate and ch2 == ch and codec == "pcm_s16le"
        bad += not ok
        print(f"{src.name:24} {rate:5} Hz {ch} ch {a:6.3f} s -> {b:6.3f} s  {dst.stat().st_size // 1024:4} KB" + ("" if ok else "  DIFFERS"))
    empty = [p.name for p in SRC.glob("*.caf") if p.stat().st_size > 0]
    if empty: print("note: non-empty .caf files not converted:", empty)
    if bad: raise SystemExit(f"{bad} files differ")


if __name__ == "__main__":
    main()
