"""The Godot layer under the game, supplied from Python so the original imf code can run in the oracle.

- Godot's static allocator (Memory::alloc_static/realloc_static/free_static) uses the oracle heap.
- FileAccess::create / DirAccess::create return fake objects whose virtual functions are Python
  handlers. Files are read from assets_original/apk/assets ("res://") and from a scratch folder
  ("user://", never the real phone or emulator).
Godot 1.x String = Vector<wchar_t>: a pointer to [refcount, size, 32-bit characters...].
"""
import struct
from pathlib import Path
import emu

ASSETS = emu.ROOT / "assets_original/apk/assets"
USER = emu.ROOT / "build/oracle_user"
# Slots of the FileAccessUnix / DirAccessUnix vtables that touch the operating system (read from the
# library's own vtables, see tools/oracle/boot.py). All other slots keep the original code.
FA = {0x0: "_open", 0x4: "modified_time", 0xC: "close", 0x10: "is_open", 0x14: "seek", 0x18: "seek_end", 0x1C: "get_pos",
      0x20: "get_len", 0x24: "eof_reached", 0x28: "get_8", 0x44: "get_buffer", 0x50: "get_error", 0x54: "store_8",
      0x7C: "file_exists", 0x84: "dtor", 0x88: "dtor_delete"}
DA = {0x0: "list_dir_begin", 0x8: "get_next", 0xC: "current_is_dir", 0x10: "list_dir_end", 0x14: "get_drive_count",
      0x18: "get_drive", 0x1C: "change_dir", 0x20: "get_current_dir", 0x24: "get_dir_separator", 0x28: "make_dir",
      0x30: "file_exists", 0x34: "get_space_left", 0x3C: "rename", 0x40: "remove", 0x44: "dtor", 0x48: "dtor_delete",
      0x4C: "modified_time"}


def image_size(b):
    """Width and height from the first bytes of a WebP, PNG or JPEG-less file (all pictures in this game are WebP or PNG)."""
    if b[:4] == b"RIFF" and b[8:12] == b"WEBP":
        kind = b[12:16]
        if kind == b"VP8 ": return struct.unpack_from("<H", b, 26)[0] & 0x3FFF, struct.unpack_from("<H", b, 28)[0] & 0x3FFF
        if kind == b"VP8L":
            v = struct.unpack_from("<I", b, 21)[0]; return (v & 0x3FFF) + 1, ((v >> 14) & 0x3FFF) + 1
        if kind == b"VP8X":
            return int.from_bytes(b[24:27], "little") + 1, int.from_bytes(b[27:30], "little") + 1
    if b[:8] == b"\x89PNG\r\n\x1a\n": return struct.unpack_from(">II", b, 16)
    raise ValueError(f"unknown picture header {b[:16]!r}")


class Godot:
    def __init__(self, E):
        self.E = E; self.files = {}; self.used = {}; self.vtables = {}; self.godot_errors = {}; self.threads = 0
        E.replace("_ZN6Memory12alloc_staticEjPKc", lambda e: e.malloc(e.arg(0)))
        E.replace("_ZN6Memory14realloc_staticEPvj", self._realloc)
        E.replace("_ZN6Memory11free_staticEPv", lambda e: e.mfree(e.arg(0)))
        E.replace("_ZN10FileAccess6createENS_10AccessTypeE", lambda e: self.fake("fa", 37, e.arg(0)))
        E.replace("_ZN9DirAccess6createENS_10AccessTypeE", lambda e: self.fake("da", 40, e.arg(0)))
        self.screen = (960, 640)                       # the phone's video mode the game is told (aspect 1.5, like the iPhone 4)
        self.os = self.generic("OS", 400, {0x78: self._video_mode, 0x34: self._print, 0x30: self._print_error, 0xC8: lambda e: (1356155130, 0), 0x10C: self._locale})
        self.vs = self.generic("VisualServer", 400, {})
        self.audio = self.generic("AudioServer", 200, {})                  # silent: no sound leaves the oracle
        E.replace("_ZN11AudioServer13get_singletonEv", lambda e: self.audio)
        E.replace("_ZNK9PathRemap9get_remapERK6String", self._same_string)     # no path remaps in this game
        E.replace("_ZNK9PathRemap9has_remapERK6String", lambda e: 0)
        E.replace("_ZN5Mutex6createEb", lambda e: self.generic("Mutex", 8, {}))   # lock/unlock: nothing to do with one thread
        E.replace("_ZN6Thread6createEPFvPvES0_RKNS_8SettingsE", self._thread)
        E.replace("_ZN6Thread14wait_to_finishEPS_", lambda e: None)
        E.replace("_ZN11ImageLoader10load_imageE6StringP5ImageP10FileAccess", self._load_image)
        # Native message boxes (the platform's DialogCallback, absent here): an alert has only an OK button and no
        # callback, so it is noted (self.alerts: title, text, button) and the game goes on as after OK; the upgrades
        # menu's first-visit help (UpgradeMenu::OnIntroEnded) crashed the oracle in DialogCallback::dialog_show.
        self.alerts = []
        def alert(e):
            def text(p):   # a gnustl std::string: its characters, the length 12 bytes before them
                c = e.r32(p); return bytes(e.uc.mem_read(c, e.r32(c - 12))).decode("utf8", "replace")
            self.alerts.append([text(e.arg(i)) for i in range(3)])
        E.replace("_ZN3imf17MessageBoxHandler9ShowAlertERKSsS2_S2_", alert)
        # Silent oracle: sound cues are not played (the AudioServer is fake and holds no samples).
        E.replace("_ZN3imf12AudioHandler7PlayCueERKSsNS0_12PlaybackModeE", lambda e: 0)
        E.replace("_ZN3imf12AudioHandler7StopCueEj", lambda e: None)
        self.images = {}
        E.replace("_ZN2OS13get_singletonEv", lambda e: self.os)
        E.replace("_ZN12VisualServer13get_singletonEv", lambda e: self.vs)

    def generic(self, kind, slots, special):
        """A fake Godot singleton: every virtual is a Python handler; unknown ones return 0 and are counted."""
        E = self.E; vt = self.vtables.get("g:" + kind); obj = E.malloc(256); E.uc.mem_write(obj, bytes(256))
        if vt is None:
            vt = self.vtables["g:" + kind] = E.malloc(4 * slots)
            for i in range(slots):
                name = f"{kind}+{4 * i:#x}"; fn = special.get(4 * i)
                E.hooks[name] = fn or (lambda name=name: (lambda e: self._count(name)))()
                E.w32(vt + 4 * i, E._import(name))
        E.w32(obj, vt); return obj

    def make_gstring(self, text):
        """A new Godot String with `text`; returns the data pointer (to store in a String object)."""
        E = self.E; n = len(text) + 1; c = E.malloc(8 + 4 * n)
        E.uc.mem_write(c, struct.pack(f"<II{n}I", 1, n, *[ord(ch) for ch in text], 0)); return c

    def _thread(self, e):
        """Thread::create(func, userdata, settings): the oracle has one CPU and no scheduler, so the
        thread body runs to the end right here, before create() returns. Deterministic by construction."""
        self.threads += 1; t = self.generic("Thread", 16, {})   # its virtuals (get_ID, destructor) do nothing
        e.run_inline(e.arg(0), (e.arg(1),), t); return None

    def _load_image(self, e):
        """ImageLoader::load_image(path, Image*, FileAccess*): the simulation needs only the picture's size
        (imf::Texture keeps width/height and the power-of-two size), so read the size from the file header
        and leave the pixels empty. Decoding WebP inside the emulated CPU took minutes per menu."""
        s = self.gstring(e.arg(0)); p = self.path(s); img = e.arg(1)
        if p is None or not p.is_file(): e.log.append(f"missing image {s}"); return 7
        w, h = image_size(p.read_bytes()[:64]); self.images[s] = (w, h); e.log.append(f"image {s} {w}x{h}")
        e.w32(img + 8, w); e.w32(img + 0xC, h); return 0

    def _same_string(self, e):
        """Return (by hidden pointer r0) a copy of the String at r2: share the data, add a reference."""
        c = e.r32(e.arg(2)); e.w32(e.arg(0), c)
        if c: e.w32(c, e.r32(c) + 1)
        return e.arg(0)

    def _locale(self, e):
        self._count("OS.get_locale"); e.w32(e.arg(0), self.make_gstring("en")); return e.arg(0)

    def _count(self, name):
        self.used[name] = self.used.get(name, 0) + 1; return 0

    def _video_mode(self, e):
        """OS::get_video_mode() returns a VideoMode by hidden pointer (r0): width, height, fullscreen, resizable."""
        self._count("OS.get_video_mode"); r = e.arg(0)
        for i, v in enumerate((self.screen[0], self.screen[1], 1, 0)): e.w32(r + 4 * i, v)
        return r

    def _print(self, e):
        self._count("OS.print"); fmt = e.cstr(e.arg(1)).decode("utf8", "replace")
        if fmt.startswith("%s"): fmt = e.cstr(e.arg(2)).decode("utf8", "replace") + fmt[2:]
        e.log.append("print: " + fmt.rstrip()); return None

    def _print_error(self, e):
        """OS::print_error(function, file, line, code, rationale, type): Godot's ERR_FAIL_* messages."""
        self._count("OS.print_error"); fn, file, line = e.cstr(e.arg(1)), e.cstr(e.arg(2)), e.arg(3)
        msg = e.cstr(e.arg(4)) if e.arg(4) else b""; key = f"{file.decode()}:{line} {fn.decode()} {msg.decode('utf8', 'replace')}"
        self.godot_errors[key] = self.godot_errors.get(key, 0) + 1; return None

    def _realloc(self, e):
        a, n = e.args(2); o = e.sizes.get(a, 0); b = e.malloc(n)
        if a: e.uc.mem_write(b, bytes(e.uc.mem_read(a, min(o, n)))); e.mfree(a)
        return b

    def fake(self, kind, slots, access):
        """A Godot FileAccess/DirAccess object: the real Unix vtable, with the slots that touch the
        operating system replaced by Python handlers (the generic FileAccess code, get_32, get_line... stays original)."""
        E = self.E
        if kind not in self.vtables:
            src = E.sym["_ZTV14FileAccessUnix" if kind == "fa" else "_ZTV13DirAccessUnix"] + 8
            vt = E.malloc(4 * slots + 8) + 8; E.uc.mem_write(vt - 8, bytes(E.uc.mem_read(src - 8, 4 * slots + 8)))
            table = FA if kind == "fa" else DA
            for off, name in table.items():
                E.hooks[f"{kind}.{name}"] = (lambda kind=kind, name=name: (lambda e: self._virtual(kind, name, e)))()
                E.w32(vt + off, E._import(f"{kind}.{name}"))
            self.vtables[kind] = vt
        obj = E.malloc(64); E.uc.mem_write(obj, bytes(64)); E.w32(obj, self.vtables[kind]); self.files[obj] = None
        return obj

    def gstring(self, p):
        """Read a Godot String (address of the String object)."""
        c = self.E.r32(p)
        if not c: return ""
        n = self.E.r32(c + 4); raw = bytes(self.E.uc.mem_read(c + 8, 4 * n))   # [refcount, size, chars...]
        return "".join(chr(x) for x in struct.unpack(f"<{n}I", raw)).rstrip("\0")

    def path(self, s):
        if s.startswith("res://"): return ASSETS / s[6:]
        if s.startswith("user://"): USER.mkdir(parents=True, exist_ok=True); return USER / s[7:]
        return None

    def _virtual(self, kind, name, e):
        self.used[f"{kind}.{name}"] = self.used.get(f"{kind}.{name}", 0) + 1; obj = e.arg(0); f = self.files.get(obj)
        if kind == "fa":
            if name == "_open":
                s = self.gstring(e.arg(1)); p = self.path(s); mode = e.arg(2)   # Godot 1.x: READ=1, WRITE=2, READ_WRITE=3
                if p is None: e.errors.append(f"open outside res/user: {s!r}"); return 7
                if mode == 1:
                    if not p.is_file(): self.files[obj] = None; e.log.append(f"missing file {s}"); return 7   # ERR_FILE_NOT_FOUND
                    self.files[obj] = {"data": p.read_bytes(), "pos": 0, "name": s, "write": None}; e.log.append(f"open {s}"); return 0
                self.files[obj] = {"data": bytearray(), "pos": 0, "name": s, "write": p}; e.log.append(f"write {s}"); return 0
            if name == "close":
                if f and f["write"] is not None: f["write"].parent.mkdir(parents=True, exist_ok=True); f["write"].write_bytes(bytes(f["data"]))
                self.files[obj] = None; return None
            if name == "is_open": return 1 if f else 0
            if name == "seek": f["pos"] = e.arg(1); return None
            if name == "seek_end": f["pos"] = len(f["data"]) + (e.arg(2) | e.arg(3) << 32) - ((1 << 64) if e.arg(3) >> 31 else 0); return None
            if name == "get_pos": return f["pos"] if f else 0
            if name == "get_len": return len(f["data"]) if f else 0
            if name == "eof_reached": return 1 if not f or f["pos"] >= len(f["data"]) else 0
            if name == "get_8":
                if not f or f["pos"] >= len(f["data"]): return 0
                f["pos"] += 1; return f["data"][f["pos"] - 1]
            if name == "get_buffer":
                dst, n = e.arg(1), e.arg(2); chunk = bytes(f["data"][f["pos"]:f["pos"] + n]); e.uc.mem_write(dst, chunk); f["pos"] += len(chunk); return len(chunk)
            if name == "get_error": return 0 if f and f["pos"] < len(f["data"]) else 18   # ERR_FILE_EOF
            if name == "store_8": f["data"].append(e.arg(1) & 255); return None
            if name == "file_exists": p = self.path(self.gstring(e.arg(1))); return 1 if p and p.is_file() else 0
            if name == "modified_time": return (0, 0)
            if name in ("dtor", "dtor_delete"):
                if f: self._virtual("fa", "close", e)
                self.files.pop(obj, None)
                if name == "dtor_delete": e.mfree(obj)
                return obj
        else:
            if name == "file_exists":
                p = self.path(self.gstring(e.arg(1))); return 1 if p and p.exists() else 0
            if name in ("get_next", "get_current_dir", "get_drive", "get_dir_separator"):
                e.w32(e.arg(0), 0); return e.arg(0)                  # String returned by hidden pointer: empty
            if name == "list_dir_begin": return 1                    # "could not open the folder"
            if name == "make_dir":
                p = self.path(self.gstring(e.arg(1)))
                if p: p.mkdir(parents=True, exist_ok=True)
                return 0
            if name in ("dtor", "dtor_delete"):
                if name == "dtor_delete": e.mfree(obj)
                return obj
            if name == "modified_time": return (0, 0)
            return 0
        e.errors.append(f"unhandled Godot virtual {kind}.{name} from {e.where(e.uc.reg_read(emu.LR))}")
        return 0
