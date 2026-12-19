"""What the original plays, and when: every sound cue and music call of the original code, run in the oracle.

    .venv/Scripts/python.exe -B tools/audio/oracle_sounds.py boot [--taps 400:button_play,520:button_minimap0,640:button_level0] [--frames 1100] [--name boot]
    .venv/Scripts/python.exe -B tools/audio/oracle_sounds.py level0 [--frames N]        (replays build/oracle/level0.play.jsonl's touches)
    .venv/Scripts/python.exe -B tools/audio/oracle_sounds.py level11 --frames 10800     (no input)

The oracle (tools/oracle) is used as it is; this tool only adds hooks. The oracle stands PlayCue / StopCue in with
handlers that play nothing (godot.py); here those handlers are swapped for ones that also note the call, and still play
nothing and draw nothing from the randomizer, so the game runs exactly as in the oracle's other recordings. (The real
PlayCue draws from the shared randomizer to pick a sample: see docs/PORT.md, "Sound".)

Writes build/oracle/sounds/<name>.jsonl, one line per call:
  {"f": frame, "call": "cue", "cue": name, "mode": 0 once / 1 loop, "by": calling function}
  {"f": frame, "call": "stop_cue", "voice": n, "by": ...}
  {"f": frame, "call": "load_music" | "play_music" | "stop_music" | "music_paused" | "sound_volume" | "music_volume", ...}
and build/oracle/sounds/cues.json: the AudioHandler's cue table as GameAudio::ConfigureAudioHandler built it
(per cue: choice mode, and per sample: file, volume, pitch, weight) and its other fields.
Frames: boot mode counts System::Update calls from AnthillMainLoop::init; level mode counts from the first in-game
frame, as play.py does.
"""
import bisect, json, struct, sys, time
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "oracle"))
import boot, emu, godot, record
from unicorn import UC_HOOK_CODE
from unicorn.arm_const import UC_ARM_REG_LR

level = sys.argv[1]
def opt(k, d=None): return sys.argv[sys.argv.index(k) + 1] if k in sys.argv else d
NAME = opt("--name", level)
FRAMES = int(opt("--frames", "0")) or None
BOOT = level == "boot"
TAPS = {int(a): b for a, b in (x.split(":") for x in opt("--taps", "400:button_play,520:button_minimap0,640:button_level0" if BOOT else "").split(",") if x)}
OUT = emu.ROOT / "build/oracle/sounds"; OUT.mkdir(parents=True, exist_ok=True)

rows = []; frame = [0]; handler = [0]
PLAY = "_ZN3imf12AudioHandler7PlayCueERKSsNS0_12PlaybackModeE"
STOP = "_ZN3imf12AudioHandler7StopCueEj"

_orig_init = godot.Godot.__init__
def _init(self, E):
    _orig_init(self, E)
    def play(e):
        handler[0] = e.arg(0)
        rows.append({"f": frame[0], "call": "cue", "cue": record.std_str(e, e.arg(1)), "mode": e.arg(2), "by": name_of(e.uc.reg_read(UC_ARM_REG_LR))})
        return 0
    def stop(e):
        rows.append({"f": frame[0], "call": "stop_cue", "voice": e.arg(1), "by": name_of(e.uc.reg_read(UC_ARM_REG_LR))}); return None
    E.hooks["py:" + PLAY] = play; E.hooks["py:" + STOP] = stop
godot.Godot.__init__ = _init

if BOOT:   # a fresh user:// with the rate prompt (a removed service) off, as draw_frames.py's boot mode
    import shutil
    godot.USER = emu.ROOT / f"build/oracle_user_sound_{NAME}"
    shutil.rmtree(godot.USER, ignore_errors=True); godot.USER.mkdir(parents=True)
    def setting(key, val):
        k = key.encode(); return struct.pack("<II", 4, len(k)) + k + bytes(-len(k) % 4) + struct.pack("<If", 3, val)
    body = struct.pack("<II", 0x14, 1) + setting("RatingCounter", -1.0)
    (godot.USER / ".anthill.settings").write_bytes(struct.pack("<I", len(body)) + body)

E_ref = [None]
def setup(E):
    E_ref[0] = E
    global _fn, _fa
    _fn = sorted((a, n) for n, a in E.sym.items() if E.fsize.get(n, 0) > 0); _fa = [a for a, _ in _fn]
    R = lambda i: E.uc.reg_read(emu.REGS[i])
    def F(i): return struct.unpack("<f", struct.pack("<I", R(i)))[0]   # softfp (armeabi): float arguments in core registers
    hooks = {
        "_ZN3imf12AudioHandler9LoadMusicERKSs": lambda: {"call": "load_music", "file": record.std_str(E, R(1))},
        "_ZN3imf12AudioHandler17PlayMusicInternalEfb": lambda: {"call": "play_music", "fade": round(F(1), 4), "loop": R(2) & 0xFF},
        "_ZN3imf12AudioHandler9StopMusicEf": lambda: {"call": "stop_music", "fade": round(F(1), 4)},
        "_ZN3imf12AudioHandler14SetMusicPausedEb": lambda: {"call": "music_paused", "on": R(1) & 0xFF},
        "_ZN3imf12AudioHandler20SetMasterSoundVolumeEf": lambda: {"call": "sound_volume", "v": round(F(1), 4)},
        "_ZN3imf12AudioHandler20SetMasterMusicVolumeEf": lambda: {"call": "music_volume", "v": round(F(1), 4)},
        "_ZN3imf12AudioHandler12RestartMusicEv": lambda: {"call": "restart_music"},
        "_ZN3imf12AudioHandler10ResetMusicEv": lambda: {"call": "reset_music"},
    }
    # Button::Button(name, cue, action): the trail menu's and the delete button's cue (Button::OnActivate plays it)
    for n in ("_ZN3imf6ButtonC1ERKSsS2_N5boost8functionIFvvEEE", "_ZN3imf6ButtonC2ERKSsS2_N5boost8functionIFvvEEE"):
        if n in E.sym:
            hooks[n] = lambda: {"call": "button", "name": record.std_str(E, R(1)), "cue": record.std_str(E, R(2))}
    for n, fn in hooks.items():
        if n not in E.sym: print("no symbol", n); continue
        def h(uc, ad, s, _, fn=fn):
            r = fn(); r["f"] = frame[0]; r["by"] = name_of(uc.reg_read(UC_ARM_REG_LR)); rows.append(r)
            if r["call"] in ("sound_volume", "music_volume", "load_music"): handler[0] = handler[0] or uc.reg_read(emu.REGS[0])
        E.uc.hook_add(UC_HOOK_CODE, h, begin=E.sym[n], end=E.sym[n])

def name_of(a):
    i = bisect.bisect_right(_fa, a) - 1
    return _fn[i][1] if i >= 0 else hex(a)

def demangle_short(n):
    import re
    m = re.match(r"_ZN?K?3imf(\d+)(\w+)", n)
    if not m: return n
    k = int(m.group(1)); cls = m.group(2)[:k]; rest = m.group(2)[k:]
    m2 = re.match(r"(\d+)", rest)
    if m2: j = int(m2.group(1)); return f"{cls}::{rest[len(m2.group(1)):len(m2.group(1)) + j]}"
    return cls

def cue_table(E, h):
    """Walk the AudioHandler's cue map (+0xd0 buckets, +0xd4 bucket count, +0xdc size; nodes {next, name, def, ...}:
    PlayCue's lookup). A definition: +4 choice mode (0 random, 1 weighted deck), +0xc..+0x10 samples of 0x14 bytes
    (+0 file, +4 volume, +8 pitch (times the handler's +0x74 mix rate), +0xc weight)."""
    out = {}
    nb = E.r32(h + 0xd4); b = E.r32(h + 0xd0)
    for i in range(nb):
        node = E.r32(b + 4 * i)
        while node:
            name = record.std_str(E, node + 4); d = E.r32(node + 8)
            sb, se = E.r32(d + 0xc), E.r32(d + 0x10)
            samples = []
            for s in range(sb, se, 0x14):
                samples.append({"file": record.std_str(E, s), "volume": round(E.rf(s + 4), 4), "pitch": round(E.rf(s + 8), 4), "weight": round(E.rf(s + 0xc), 4)})
            out[name] = {"mode": E.r32(d + 4), "def+8": E.r32(d + 8), "samples": samples}
            node = E.r32(node)
    return {"cues": dict(sorted(out.items())), "mix_rate(+0x74)": E.r32(h + 0x74), "voices": 4,
            "floats+0x7c..+0x8c": [round(E.rf(h + o), 4) for o in range(0x7c, 0x90, 4)]}

t0 = time.time()
g = boot.Game(setup=setup); E = g.E
touches = {}
if not BOOT:
    pf = emu.ROOT / f"build/oracle/{level}.play.jsonl"
    if pf.exists():
        for r in map(json.loads, open(pf)):
            if "touch" in r: touches.setdefault(r["frame"], []).append((r["touch"], [tuple(p) for p in r["points"]]))
        FRAMES = FRAMES or max(touches) + 400
    frame[0] = -10 ** 6
    while not g.menus or g.frame < 300: g.step()
    g.start_level(level); g.sim = None
    while g.state != 4 or not g.sim: g.step()
    frame[0] = 0
else:
    frame[0] = 0
FRAMES = FRAMES or 1100
# --trail-tap F:name: at frame F (instead of that frame's recorded touches) tap the trail menu's button `name`
# (cancel, worker, ...), to hear which cue each trail menu button has (the recording presses only some of them)
TRAIL_TAP = {int(a): b for a, b in (x.split(":") for x in opt("--trail-tap", "").split(",") if x)}
f = 1 if BOOT else 0
while f <= FRAMES:
    if f - (1 if BOOT else 0) in TAPS:
        items = g.menu_items(); name = TAPS[f - (1 if BOOT else 0)]
        if name not in items: raise RuntimeError(f"frame {f}: no {name} in {sorted(items)}")
        x, y, _ = items[name]; touches.setdefault(f, []).append(("Began", [(x, y)])); touches.setdefault(f + 2, []).append(("Ended", [(x, y)]))
        rows.append({"f": f, "call": "tap", "item": name})
    if f in TRAIL_TAP:
        bt = g.trail_buttons(); rows.append({"f": f, "call": "trail_tap", "item": TRAIL_TAP[f], "buttons": sorted(bt)})
        x, y = g.to_screen(*bt[TRAIL_TAP[f]]); touches[f] = [("Began", [(x, y)])]; touches[f + 2] = [("Ended", [(x, y)])]
    for kind, pts in touches.get(f, []): g.touch(kind, *pts)
    frame[0] = f
    g.step()
    f += 1
for r in rows:
    if "by" in r: r["by"] = demangle_short(r["by"])
(OUT / f"{NAME}.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows), encoding="utf-8")
if handler[0]:
    (OUT / "cues.json").write_text(json.dumps(cue_table(E, handler[0]), indent=1) + "\n", encoding="utf-8")
from collections import Counter
print(json.dumps({"name": NAME, "frames": FRAMES, "calls": len(rows), "cues": Counter(r.get("cue") for r in rows if r["call"] == "cue"),
                  "other": Counter(r["call"] for r in rows if r["call"] != "cue"), "seconds": round(time.time() - t0)}, indent=1))
