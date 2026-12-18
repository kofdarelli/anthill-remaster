"""A fast stand-in for imf::BinXmlReader::BinXmlReader(unsigned char*, int), for the oracle only.

The original builds the scene tree one node at a time through a std::stringstream; inside the emulated
CPU that takes about 90 s for Sprites/ingame.bin. This builds the same tree directly in guest memory:

  reader object: +0 parent 0, +4 name "", +8 value "", +0xC/+0x10/+0x14 vector<Item*> (one child: the
                 file's root), +0x18 0, +0x1C current item = the reader, +0x20 1 KB line buffer,
                 +0x420 the file's flag byte
  Item (0x1C bytes): +0 parent, +4 name, +8 value, +0xC/+0x10/+0x14 vector<Item*> children, +0x18 0
  In compact files (flag 1) the name is empty and the one string is the value.
  std::string (gnustl, copy-on-write): pointer to the characters; 12 bytes before them
  [length, capacity, refcount 0]; the empty string points into _S_empty_rep_storage.

Everything is laid out in one heap block; delete on a pointer inside it is ignored by the oracle's heap.

  .venv/Scripts/python.exe -B tools/oracle/fastbin.py      compares with the original on all 5 .bin files
"""
import struct, sys, time
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import emu


def raw_parse(data):
    """(flag, nodes) with nodes = list of (name_bytes, value_bytes, parent_index, child_count) in file order."""
    flag = data[0]; pos = 1; nodes = []; todo = [(-1, 1)]
    def cstr():
        nonlocal pos
        e = data.index(b"\0", pos); s = data[pos:e]; pos = e + 1; return s
    while todo:
        parent, left = todo[-1]
        if left == 0: todo.pop(); continue
        todo[-1] = (parent, left - 1)
        name = b"" if flag else cstr(); value = cstr()
        n, = struct.unpack_from("<H", data, pos); pos += 2
        nodes.append((name, value, parent, n)); todo.append((len(nodes) - 1, n))
    return flag, nodes


def install(E):
    empty = E.sym["_ZNSs4_Rep20_S_empty_rep_storageE"] + 12

    def build(e):
        this, src, size = e.args(3)
        data = bytes(e.uc.mem_read(src, size)); flag, nodes = raw_parse(data)
        kids = [[] for _ in nodes]; top = []
        for i, (_, _, p, _) in enumerate(nodes): (kids[p] if p >= 0 else top).append(i)
        # layout: items, then child arrays, then strings
        n = len(nodes); items_at = 0; arrays_at = 0x1C * n; strings_at = arrays_at + 4 * (n - 1 + len(top))
        str_size = sum(((12 + len(s) + 1 + 3) & ~3) for nm, v, _, _ in nodes for s in (nm, v) if s)
        base = e.malloc(strings_at + str_size); buf = bytearray(strings_at + str_size)
        item = lambda i: base + items_at + 0x1C * i
        sp = strings_at
        def string(s):
            nonlocal sp
            if not s: return empty
            struct.pack_into("<III", buf, sp, len(s), len(s), 0); buf[sp + 12:sp + 12 + len(s)] = s
            a = base + sp + 12; sp += (12 + len(s) + 1 + 3) & ~3; return a
        ap = arrays_at
        def array(lst):
            nonlocal ap
            if not lst: return 0, 0
            b = base + ap
            for j, k in enumerate(lst): struct.pack_into("<I", buf, ap + 4 * j, item(k))
            ap += 4 * len(lst); return b, b + 4 * len(lst)
        for i, (nm, v, p, _) in enumerate(nodes):
            b0, b1 = array(kids[i])
            struct.pack_into("<IIIIIII", buf, 0x1C * i, this if p < 0 else item(p), string(nm), string(v), b0, b1, b1, 0)
        b0, b1 = array(top)
        e.uc.mem_write(base, bytes(buf))
        e.uc.mem_write(this, struct.pack("<IIIIIII", 0, empty, empty, b0, b1, b1, 0) + struct.pack("<I", this))
        e.uc.mem_write(this + 0x420, bytes([flag]))
        return this

    E.replace("_ZN3imf12BinXmlReaderC1EPhi", build)
    E.replace("_ZN3imf12BinXmlReaderC2EPhi", build)


def walk(E, reader):
    """All (name, value, child count) of the tree under the reader, depth first."""
    out = []; stack = [reader]
    def s(p):
        c = E.r32(p); n = E.r32(c - 12); return bytes(E.uc.mem_read(c, n)) if n else b""
    while stack:
        it = stack.pop(); b, e_ = E.r32(it + 0xC), E.r32(it + 0x10); k = (e_ - b) // 4
        out.append((s(it + 4), s(it + 8), k))
        stack.extend(E.r32(b + 4 * i) for i in reversed(range(k)))
    return out


def parents_ok(E, reader):
    stack = [reader]; bad = 0
    while stack:
        it = stack.pop(); b, e_ = E.r32(it + 0xC), E.r32(it + 0x10)
        for i in range((e_ - b) // 4):
            c = E.r32(b + 4 * i); bad += E.r32(c) != it; stack.append(c)
    return bad


def compare(path):
    from unicorn.arm_const import UC_ARM_REG_C1_C0_2, UC_ARM_REG_FPEXC
    data = path.read_bytes(); res = []
    for fast in (False, True):
        E = emu.Emu(); E.uc.reg_write(UC_ARM_REG_C1_C0_2, E.uc.reg_read(UC_ARM_REG_C1_C0_2) | (0xF << 20)); E.uc.reg_write(UC_ARM_REG_FPEXC, 0x40000000)
        if fast: install(E)
        rd = E.malloc(0x440); src = E.malloc(len(data)); E.uc.mem_write(src, data); t = time.time()
        E.call("_ZN3imf12BinXmlReaderC1EPhi", rd, src, len(data))
        res.append((walk(E, rd), parents_ok(E, rd), E.r32(rd + 0x1C) == rd, E.uc.mem_read(rd + 0x420, 1)[0], time.time() - t))
    (a, pa, ca, fa, ta), (b, pb, cb, fb, tb) = res
    same = a == b and pa == pb == 0 and ca and cb and fa == fb
    print(f"{path.name:14} {len(a):7} nodes  original {ta:6.1f} s  fast {tb:5.2f} s  -> {'identical' if same else 'DIFFERENT'}")
    return same


if __name__ == "__main__":
    A = emu.ROOT / "assets_original/apk/assets"
    files = [A / "Menus/logos.bin", A / "Menus/loader.bin", A / "Menus/menus.bin", A / "Levels/levels.bin", A / "Sprites/ingame.bin"]
    files = [f for f in files if f.is_file()] or sorted(A.rglob("*.bin"))
    ok = all([compare(f) for f in files])
    print("RESULT:", "the fast reader builds the same tree as the original on every file" if ok else "MISMATCH")
