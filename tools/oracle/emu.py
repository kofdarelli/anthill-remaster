"""Runs functions of the original libgodot_android.so on this PC, inside a Unicorn ARM CPU, without a phone.

Evidence level B ("the original code ran with the same inputs"). Adapted from the oracle of the
9 Heroes remaster (tools/oracle/emu.py there), simplified for one library:

- the library is mapped at address 0, so every address equals the one in its symbol table
  (`build/so/symbols.txt`, made by `nm -C`);
- relocations are applied (RELATIVE, ABS32, GLOB_DAT, JUMP_SLOT);
- every symbol it imports from libc, libm, libstdc++, GLES, liblog, libz or libdl points to a small
  trampoline that returns into Python, where `c_<name>` handlers supply the C library. Unhandled imports
  return 0 and are listed in `Emu.unknown`;
- the APK is only read; nothing from it runs on the host CPU.

Floats use the soft-float ABI (armeabi): a float argument or result travels as raw bits in r0..r3.
"""
import math, re, struct
from pathlib import Path
from unicorn import Uc, UcError, UC_ARCH_ARM, UC_MODE_ARM, UC_HOOK_CODE, UC_HOOK_MEM_INVALID, UC_PROT_ALL
from unicorn.arm_const import *

ROOT = Path(__file__).resolve().parent.parent.parent
LIB = ROOT / "assets_original/apk/lib/armeabi/libgodot_android.so"
IMAGE, TRAMP, DATA, EXIT = 0x0, 0x2000000, 0x2100000, 0x2200000
HEAP, HEAP_END, STACK, STACK_TOP = 0x10000000, 0x20000000, 0x30000000, 0x30400000
REGS = [UC_ARM_REG_R0, UC_ARM_REG_R1, UC_ARM_REG_R2, UC_ARM_REG_R3]
SP, LR, PC = UC_ARM_REG_SP, UC_ARM_REG_LR, UC_ARM_REG_PC


def f2i(x): return struct.unpack("<I", struct.pack("<f", x))[0]
def i2f(x): return struct.unpack("<f", struct.pack("<I", x & 0xFFFFFFFF))[0]
def s32(x): return x - 0x100000000 if x & 0x80000000 else x


class Emu:
    def __init__(self, lib=LIB):
        self.d = Path(lib).read_bytes(); self.uc = Uc(UC_ARCH_ARM, UC_MODE_ARM); u = self.uc
        self.log, self.errors, self.unknown, self.hooks, self.sizes, self.free_lists = [], [], {}, {}, {}, {}
        self.brk = HEAP + 0x1000; self.depth = 0; self.pyerr = None; self.max_steps = 0     # 0 = no limit
        self.imports, self.import_names = {}, []
        ph, = struct.unpack_from("<I", self.d, 28); es, n = struct.unpack_from("<HH", self.d, 42); top = 0
        segs = [struct.unpack_from("<8I", self.d, ph + i * es) for i in range(n)]
        for t, o, v, _, fs, ms, _, _ in segs:
            if t == 1: top = max(top, v + ms)
        u.mem_map(IMAGE, (top + 0xFFFF) & ~0xFFFF, UC_PROT_ALL)
        for t, o, v, _, fs, ms, _, _ in segs:
            if t == 1: u.mem_write(v, self.d[o:o + fs])
            if t == 2: dyn = (o, fs)
        for a, sz in ((TRAMP, 0x10000), (DATA, 0x10000), (EXIT, 0x1000), (HEAP, HEAP_END - HEAP), (STACK, STACK_TOP - STACK)):
            u.mem_map(a, sz, UC_PROT_ALL)
        self.T = {}
        for i in range(0, dyn[1], 8):
            t, v = struct.unpack_from("<II", self.d, dyn[0] + i); self.T.setdefault(t, v)
        self._dynsyms(); self._data_imports(); self._relocate()
        u.hook_add(UC_HOOK_CODE, self._on_import, begin=TRAMP, end=TRAMP + 0xFFFF)
        u.hook_add(UC_HOOK_MEM_INVALID, self._on_bad)
        self.sym, self.fsize, self.addr_name = {}, {}, {}
        self._symtab()

    # ---------------------------------------------------------------- loading
    def _dynsyms(self):
        d, T = self.d, self.T; n, = struct.unpack_from("<I", d, T[4] + 4); self.dsyms = []
        for i in range(n):
            a, v, sz, inf, o, sh = struct.unpack_from("<IIIBBH", d, T[6] + 16 * i); s = T[5] + a
            self.dsyms.append((d[s:d.index(b"\0", s)].decode(), v, sh))

    def _symtab(self):
        """Full .symtab (local symbols included): mangled name -> address and size."""
        d = self.d; sh, = struct.unpack_from("<I", d, 32); es, n, _ = struct.unpack_from("<HHH", d, 46)
        S = [struct.unpack_from("<10I", d, sh + i * es) for i in range(n)]
        for s in S:
            if s[1] != 2: continue
            st = S[s[6]]
            for i in range(s[5] // 16):
                a, v, sz, inf, o, shn = struct.unpack_from("<IIIBBH", d, s[4] + 16 * i)
                if not shn or (inf & 15) not in (1, 2): continue
                nm = d[st[4] + a:d.index(b"\0", st[4] + a)].decode()
                self.sym.setdefault(nm, v); self.fsize.setdefault(nm, sz); self.addr_name.setdefault(v & ~1, nm)

    def _import(self, nm):
        if nm not in self.imports:
            a = TRAMP + 4 * len(self.import_names); self.imports[nm] = a; self.import_names.append(nm)
            self.uc.mem_write(a, struct.pack("<I", 0xE12FFF1E))          # bx lr, after the Python hook ran
        return self.imports[nm]

    def _resolve(self, i):
        nm, v, sh = self.dsyms[i]
        if sh: return v
        return self.data_sym.get(nm) or self._import(nm)

    def _relocate(self):
        T, d = self.T, self.d
        for o, n in ((T.get(17), T.get(18, 0)), (T.get(23), T.get(2, 0))):
            for i in range(0, n, 8):
                a, inf = struct.unpack_from("<II", d, o + i); t, s = inf & 255, inf >> 8
                if t == 23: self.w32(a, self.r32(a) + IMAGE)
                elif t == 2: self.w32(a, self.r32(a) + self._resolve(s))
                elif t in (21, 22): self.w32(a, self._resolve(s))
                else: raise RuntimeError(f"relocation type {t}")

    def _data_imports(self):
        p = DATA; self.uc.mem_write(p, struct.pack("<I", 0x1234ABCD)); ds = {"__stack_chk_guard": p}
        ds["__sF"] = p + 0x800; ds["_ctype_"] = p + 0x1FF0;   # bionic: const char* _ctype_ -> table
        self.errno = p + 0x1000
        ct = [0] * 257                                                     # bionic _ctype_ table: _U 1,_L 2,_N 4,_S 8,_P 16,_C 32,_X 64,_B 128
        for c in range(256):
            ch = chr(c); f = 0
            if c < 128:
                if ch.isupper(): f |= 1
                if ch.islower(): f |= 2
                if ch.isdigit(): f |= 4
                if ch in " \t\n\v\f\r": f |= 8
                if 33 <= c < 127 and not ch.isalnum(): f |= 16
                if c < 32 or c == 127: f |= 32
                if ch in "0123456789abcdefABCDEF": f |= 64
                if c == 32: f |= 128
            ct[c + 1] = f
        self.uc.mem_write(p + 0x2000, bytes(ct)); self.w32(p + 0x1FF0, p + 0x2000); self.data_sym = ds

    # ---------------------------------------------------------------- memory
    def r32(self, a): return struct.unpack("<I", self.uc.mem_read(a, 4))[0]
    def w32(self, a, v): self.uc.mem_write(a, struct.pack("<I", v & 0xFFFFFFFF))
    def rf(self, a): return i2f(self.r32(a))
    def wf(self, a, v): self.w32(a, f2i(v))
    def cstr(self, a, cap=1 << 20):
        out = b""
        while len(out) < cap:
            c = bytes(self.uc.mem_read(a + len(out), 64)); i = c.find(0)
            if i >= 0: return out + c[:i]
            out += c
        return out
    def put(self, b):
        if isinstance(b, str): b = b.encode("utf8") + b"\0"
        a = self.malloc(len(b)); self.uc.mem_write(a, bytes(b)); return a
    def malloc(self, n):
        n = (max(n, 1) + 15) & ~15; l = self.free_lists.get(n)
        a = l.pop() if l else self.brk
        if not l or a == self.brk: self.brk = max(self.brk, a + n + 16)
        if self.brk > HEAP_END: raise MemoryError("guest heap full")
        self.sizes[a] = n; return a
    def mfree(self, a):
        n = self.sizes.pop(a, None)
        if n: self.free_lists.setdefault(n, []).append(a)

    # ---------------------------------------------------------------- calls
    def call(self, f, *args):
        """Call a guest function by mangled name or address. Python floats are passed as raw float bits."""
        if isinstance(f, str): f = self.sym[f]
        u = self.uc; a = [f2i(x) if isinstance(x, float) else x & 0xFFFFFFFF for x in args]
        if self.depth: raise RuntimeError("nested call not supported here")
        sp = (STACK_TOP - 0x1000) & ~7; ex = a[4:]; sp -= (len(ex) * 4 + 7) & ~7
        for i, x in enumerate(ex): self.w32(sp + 4 * i, x)
        for r, x in zip(REGS, a): u.reg_write(r, x)
        u.reg_write(SP, sp); u.reg_write(LR, EXIT); self.depth += 1; self.pyerr = None
        if f & 1: u.reg_write(UC_ARM_REG_CPSR, u.reg_read(UC_ARM_REG_CPSR) | 0x20)
        try: u.emu_start(f, EXIT, count=self.max_steps)
        except UcError as e: self.pyerr = self.pyerr or RuntimeError(f"{e} at {self.where(u.reg_read(PC))}, lr {self.where(u.reg_read(LR))}")
        finally: self.depth -= 1
        if self.pyerr: raise self.pyerr
        if u.reg_read(PC) != EXIT:                    # Unicorn stops quietly at the step limit: never accept a half-run call
            raise RuntimeError(f"stopped before returning, at {self.where(u.reg_read(PC))} (step limit {self.max_steps})")
        return u.reg_read(UC_ARM_REG_R0), u.reg_read(UC_ARM_REG_R1)

    def replace(self, name, fn):
        """Replace a guest function by a Python handler fn(emu) -> return value: its entry jumps to a trampoline."""
        a = self.sym[name]; t = self._import("py:" + name); self.hooks["py:" + name] = fn
        if a & 1: raise RuntimeError(f"{name} is Thumb code; not supported yet")
        self.uc.mem_write(a, struct.pack("<II", 0xE51FF004, t))           # ldr pc, [pc, #-4]; .word trampoline

    def where(self, a):
        c = [x for x in self.addr_name if x <= (a & ~1)]; m = max(c, default=0)
        return f"{self.addr_name.get(m, '?')}+{(a & ~1) - m:#x} ({a:#x})"

    def arg(self, i): return self.uc.reg_read(REGS[i]) if i < 4 else self.r32(self.uc.reg_read(SP) + 4 * (i - 4))
    def args(self, n): return [self.arg(i) for i in range(n)]

    def _on_import(self, uc, addr, size, _):
        nm = self.import_names[(addr - TRAMP) // 4]
        try:
            h = self.hooks.get(nm) or getattr(self, "c_" + nm, None)
            if h is None:
                self.unknown[nm] = self.unknown.get(nm, 0) + 1; r = 0
                if self.unknown[nm] == 1: self.errors.append(f"unhandled import {nm} from {self.where(uc.reg_read(LR))}")
            else: r = h(self) if nm in self.hooks else h()
            if isinstance(r, tuple): uc.reg_write(UC_ARM_REG_R0, r[0] & 0xFFFFFFFF); uc.reg_write(UC_ARM_REG_R1, r[1] & 0xFFFFFFFF)
            elif isinstance(r, float): uc.reg_write(UC_ARM_REG_R0, f2i(r))
            elif r is not None: uc.reg_write(UC_ARM_REG_R0, int(r) & 0xFFFFFFFF)
        except Exception as e:
            self.pyerr = e if isinstance(e, RuntimeError) else RuntimeError(f"{nm}: {type(e).__name__} {e} from {self.where(uc.reg_read(LR))}"); uc.emu_stop()

    def _on_bad(self, uc, acc, addr, size, val, _):
        self.pyerr = RuntimeError(f"bad memory {addr:#x} at {self.where(uc.reg_read(PC))}, lr {self.where(uc.reg_read(LR))}"); return False

    # ---------------------------------------------------------------- C library (only what the probes need so far)
    def c_malloc(self): return self.malloc(self.arg(0))
    c__Znwj = c__Znaj = c__ZnwjRKSt9nothrow_t = c__ZnajRKSt9nothrow_t = c_malloc
    def c_calloc(self):
        n = self.arg(0) * self.arg(1); a = self.malloc(n); self.uc.mem_write(a, b"\0" * n); return a
    def c_realloc(self):
        a, n = self.args(2); o = self.sizes.get(a, 0)
        if a and n <= o: return a
        b = self.malloc(n)
        if a: self.uc.mem_write(b, bytes(self.uc.mem_read(a, min(o, n)))); self.mfree(a)
        return b
    def c_free(self): self.mfree(self.arg(0))
    c__ZdlPv = c__ZdaPv = c_free
    def c_memcpy(self):
        d, s, n = self.args(3)
        if n: self.uc.mem_write(d, bytes(self.uc.mem_read(s, n)))
        return d
    c_memmove = c_memcpy
    def c_memset(self):
        d, v, n = self.args(3)
        if n: self.uc.mem_write(d, bytes([v & 255]) * n)
        return d
    def c_memcmp(self):
        a, b, n = self.args(3); x, y = (bytes(self.uc.mem_read(a, n)), bytes(self.uc.mem_read(b, n))) if n else (b"", b"")
        return (x > y) - (x < y)
    def c_memchr(self):
        a, c, n = self.args(3); i = bytes(self.uc.mem_read(a, n)).find(bytes([c & 255])) if n else -1
        return a + i if i >= 0 else 0
    def c_strlen(self): return len(self.cstr(self.arg(0)))
    def c_strcmp(self):
        x, y = self.cstr(self.arg(0)), self.cstr(self.arg(1)); return (x > y) - (x < y)
    def c_strtod(self):
        a, e = self.args(2); t = self.cstr(a); m = re.match(rb"\s*[+-]?(\d+\.?\d*([eE][+-]?\d+)?|\.\d+([eE][+-]?\d+)?)", t)
        if e: self.w32(e, a + (len(m[0]) if m else 0))
        return struct.unpack("<II", struct.pack("<d", float(m[0]) if m else 0.0))
    def c_abort(self): raise RuntimeError(f"abort() from {self.where(self.uc.reg_read(LR))}")
    def c___assert2(self): raise RuntimeError(f"assert {self.cstr(self.arg(3))!r} in {self.cstr(self.arg(0))!r}")
    def c___stack_chk_fail(self): raise RuntimeError(f"stack smashed from {self.where(self.uc.reg_read(LR))}")
    def c___cxa_pure_virtual(self): raise RuntimeError(f"pure virtual from {self.where(self.uc.reg_read(LR))}")
    def c___cxa_atexit(self): return 0
    def c___cxa_guard_acquire(self):
        g = self.arg(0); return 0 if self.r32(g) & 1 else 1
    def c___cxa_guard_release(self): self.w32(self.arg(0), 1)
    def c___errno(self): return self.errno
    def c_pthread_mutex_init(self): return 0
    c_pthread_mutex_lock = c_pthread_mutex_unlock = c_pthread_mutex_destroy = c_pthread_mutex_init
    def run_inline(self, fn, args=(), ret=0):
        """From inside an import handler, run guest function fn(*args) now, then return `ret` to the caller
        of the import. Works by pushing [ret, caller's return address] and returning through a stub
        (pop {r0, pc}). Used for pthread_once and for threads, which the oracle runs to completion at once."""
        u = self.uc
        if not hasattr(self, "inline_stub"):
            self.inline_stub = self._import("inline-return"); self.hooks["inline-return"] = lambda e: None
            u.mem_write(self.inline_stub, struct.pack("<I", 0xE8BD8001))                 # pop {r0, pc}
        sp = u.reg_read(SP) - 8; self.w32(sp, ret); self.w32(sp + 4, u.reg_read(LR)); u.reg_write(SP, sp)
        for r, x in zip(REGS, args): u.reg_write(r, x & 0xFFFFFFFF)
        u.reg_write(LR, self.inline_stub); u.reg_write(PC, fn)
    def c_pthread_once(self):
        ctl, fn = self.args(2)
        if self.r32(ctl): return 0
        self.w32(ctl, 1); self.run_inline(fn, (), 0); return None
    def c_pthread_key_create(self):
        self.nkey = getattr(self, "nkey", 0) + 1; self.w32(self.arg(0), self.nkey); return 0
    def c_pthread_setspecific(self):
        self.tls = getattr(self, "tls", {}); self.tls[self.arg(0)] = self.arg(1); return 0
    def c_pthread_getspecific(self): return getattr(self, "tls", {}).get(self.arg(0), 0)
    def c_pthread_self(self): return 1
    def c___gnu_Unwind_Find_exidx(self):
        """C++ exceptions: where the unwind table is (.ARM.exidx, 8 bytes per entry)."""
        for i in range(struct.unpack_from("<H", self.d, 44)[0]):
            t, o, v, _, fs, *_ = struct.unpack_from("<8I", self.d, struct.unpack_from("<I", self.d, 28)[0] + 32 * i)
            if t == 0x70000001: self.w32(self.arg(1), fs // 8); return v
        return 0
    def c_fwrite(self):
        p, sz, n = self.args(3); self.log.append(bytes(self.uc.mem_read(p, sz * n)).decode("utf8", "replace")); return n
    def c_fputs(self): self.log.append(self.cstr(self.arg(0)).decode("utf8", "replace")); return 1
    def c_fputc(self): return self.arg(0)
    def format(self, fmt, next_word, next_double):
        """C printf formatting: %[flags][width][.prec][hh|h|l|ll|L|z]conv. Python's % gives the same text
        as bionic for these conversions."""
        out = []; i = 0
        for m in re.finditer(rb"%([-+ #0]*)(\*|\d+)?(?:\.(\*|\d+))?(hh|h|ll|l|L|z|j|t)?([diouxXeEfFgGcsp%])", fmt):
            out.append(fmt[i:m.start()]); i = m.end()
            flags, width, prec, size, conv = m.groups()
            if conv == b"%": out.append(b"%"); continue
            if width == b"*": width = str(struct.unpack("<i", struct.pack("<I", next_word()))[0]).encode()
            if prec == b"*": prec = str(next_word()).encode()
            spec = b"%" + flags + (width or b"") + (b"." + prec if prec is not None else b"")
            if conv in b"eEfFgG": out.append(((spec + conv).decode() % next_double()).encode())
            elif conv == b"s": out.append(((spec + b"s").decode() % self.cstr(next_word()).decode("latin1")).encode("latin1"))
            elif conv == b"c": out.append(((spec + b"c").decode() % chr(next_word() & 255)).encode("latin1"))
            elif conv == b"p": out.append(b"0x%x" % next_word())
            else:
                v = next_word(); bits = 32
                if size == b"ll": v |= next_word() << 32; bits = 64
                if conv in b"di" and v >> (bits - 1): v -= 1 << bits
                out.append(((spec + (b"d" if conv in b"diu" else conv)).decode() % v).encode())
        out.append(fmt[i:]); return b"".join(out)

    def _va(self, p):
        """Readers for an ARM va_list (a pointer into the argument area; doubles are 8-byte aligned)."""
        st = [p]
        def word():
            v = self.r32(st[0]); st[0] += 4; return v
        def double():
            st[0] = (st[0] + 7) & ~7; v = struct.unpack("<d", bytes(self.uc.mem_read(st[0], 8)))[0]; st[0] += 8; return v
        return word, double

    def _args_from(self, first):
        """Readers for a variadic call's own arguments, starting at argument `first` (AAPCS: r0-r3 then stack;
        a double goes in an even register pair or 8-aligned on the stack)."""
        st = [first]
        def word():
            v = self.arg(st[0]); st[0] += 1; return v
        def double():
            if st[0] < 4: st[0] += st[0] & 1
            else: st[0] += (st[0] - 4) & 1
            lo, hi = self.arg(st[0]), self.arg(st[0] + 1); st[0] += 2
            return struct.unpack("<d", struct.pack("<II", lo, hi))[0]
        return word, double

    def _put_formatted(self, buf, text, cap=None):
        if cap is not None:
            if cap == 0: return len(text)
            w = text[:cap - 1]
        else: w = text
        self.uc.mem_write(buf, w + b"\0"); return len(text)

    def c_vsprintf(self): return self._put_formatted(self.arg(0), self.format(self.cstr(self.arg(1)), *self._va(self.arg(2))))
    def c_vsnprintf(self): return self._put_formatted(self.arg(0), self.format(self.cstr(self.arg(2)), *self._va(self.arg(3))), self.arg(1))
    def c_sprintf(self): return self._put_formatted(self.arg(0), self.format(self.cstr(self.arg(1)), *self._args_from(2)))
    def c_snprintf(self): return self._put_formatted(self.arg(0), self.format(self.cstr(self.arg(2)), *self._args_from(3)), self.arg(1))
    def c_printf(self): self.log.append("printf: " + self.format(self.cstr(self.arg(0)), *self._args_from(1)).decode("utf8", "replace")); return 0
    def c_atol(self):
        import re
        m = re.match(rb"\s*([+-]?\d+)", self.cstr(self.arg(0))); return int(m.group(1)) if m else 0
    c_atoi = c_atol
    def c_setlocale(self):
        if not hasattr(self, "c_locale"): self.c_locale = self.put("C")
        return self.c_locale
    def c___android_log_vprint(self): self.log.append(self.cstr(self.arg(2)).decode("utf8", "replace")); return 0
    def c___android_log_print(self): self.log.append(self.cstr(self.arg(2)).decode("utf8", "replace")); return 0

    def _m1(fn): return lambda self: float(fn(i2f(self.arg(0))))
    def _d1(fn):
        def h(self):
            x, = struct.unpack("<d", struct.pack("<II", self.arg(0), self.arg(1))); return struct.unpack("<II", struct.pack("<d", fn(x)))
        return h
    c_sqrt, c_sin, c_cos, c_exp, c_floor, c_ceil = (_d1(lambda x: math.sqrt(x) if x >= 0 else math.nan), _d1(math.sin), _d1(math.cos),
                                                     _d1(math.exp), _d1(math.floor), _d1(math.ceil))
    c_log = _d1(lambda x: math.log(x) if x > 0 else -math.inf)
    def c_atan2(self):
        a, b = struct.unpack("<dd", struct.pack("<4I", *self.args(4))); return struct.unpack("<II", struct.pack("<d", math.atan2(a, b)))
    def c_pow(self):
        a, b = struct.unpack("<dd", struct.pack("<4I", *self.args(4))); return struct.unpack("<II", struct.pack("<d", a ** b))
    def c_fmod(self):
        a, b = struct.unpack("<dd", struct.pack("<4I", *self.args(4))); return struct.unpack("<II", struct.pack("<d", math.fmod(a, b)))
