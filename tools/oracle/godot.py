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
# FileAccess virtual slots (byte offset in the vtable -> name), from the calls in imf::FileHandler.
FA_SLOTS = {0x0C: "close", 0x10: "is_open", 0x20: "get_len", 0x44: "get_buffer", 0x80: "open"}


class Godot:
    def __init__(self, E):
        self.E = E; self.files = {}; self.used = {}
        E.replace("_ZN6Memory12alloc_staticEjPKc", lambda e: e.malloc(e.arg(0)))
        E.replace("_ZN6Memory14realloc_staticEPvj", self._realloc)
        E.replace("_ZN6Memory11free_staticEPv", lambda e: e.mfree(e.arg(0)))
        E.replace("_ZN10FileAccess6createENS_10AccessTypeE", lambda e: self.fake("fa", 37, e.arg(0)))
        E.replace("_ZN9DirAccess6createENS_10AccessTypeE", lambda e: self.fake("da", 40, e.arg(0)))

    def _realloc(self, e):
        a, n = e.args(2); o = e.sizes.get(a, 0); b = e.malloc(n)
        if a: e.uc.mem_write(b, bytes(e.uc.mem_read(a, min(o, n)))); e.mfree(a)
        return b

    def fake(self, kind, slots, access):
        """A fake Godot object: word 0 = vtable of Python trampolines; word 1 = access type."""
        E = self.E; vt = E.malloc(4 * slots); obj = E.malloc(64)
        for i in range(slots):
            name = f"{kind}{4 * i:#x}"
            E.hooks[name] = (lambda i=i, kind=kind: (lambda e: self._virtual(kind, 4 * i, e)))()
            E.w32(vt + 4 * i, E._import(name))
        E.w32(obj, vt); E.w32(obj + 4, access); self.files[obj] = None; return obj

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

    def _virtual(self, kind, off, e):
        name = FA_SLOTS.get(off, f"{kind}+{off:#x}") if kind == "fa" else f"{kind}+{off:#x}"
        self.used[name] = self.used.get(name, 0) + 1; obj = e.arg(0)
        if kind == "fa":
            if name == "open":
                s = self.gstring(e.arg(1)); p = self.path(s); mode = e.arg(2)
                if p is None: e.errors.append(f"open outside res/user: {s}"); return 1
                if mode == 1:
                    if not p.is_file():
                        alt = p.with_suffix(".webp") if p.suffix == ".png" else None
                        p = alt if alt and alt.is_file() else p
                    if not p.is_file(): self.files[obj] = None; e.log.append(f"missing file {s}"); return 7   # ERR_FILE_NOT_FOUND
                    self.files[obj] = [p.read_bytes(), 0, s]; e.log.append(f"open {s}"); return 0
                self.files[obj] = [b"", 0, s, p]; return 0
            f = self.files.get(obj)
            if name == "is_open": return 1 if f else 0
            if name == "get_len": return len(f[0]) if f else 0
            if name == "get_buffer":
                dst, n = e.arg(1), e.arg(2); chunk = f[0][f[1]:f[1] + n]; e.uc.mem_write(dst, chunk); f[1] += len(chunk); return len(chunk)
            if name == "close":
                if f and len(f) > 3 and f[3] is not None and f[0]: f[3].write_bytes(f[0])
                self.files[obj] = None; return None
        e.errors.append(f"unhandled Godot virtual {name} from {e.where(e.uc.reg_read(emu.LR))}")
        return 0
