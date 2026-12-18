"""Reader for the engine's .bin scene files (Levels/levels.bin, Sprites/ingame.bin, Menus/*.bin).

Format, read from imf::BinXmlReader::BinXmlReader and ::AddItem in libgodot_android.so:
  byte    flag      1 = compact: each node stores one string; 0 = each node stores two strings
  node    := string [string if flag == 0] u16 child_count node*child_count
  string  := bytes up to a 0 byte (max 1024)
The file is a serialised boost::property_tree; in compact files the key names are dropped, so a node's
meaning comes from its position. The order of fields is fixed by the code that walks it
(BinXmlReader::Step/Get calls in SpriteManager, SpriteSet, Level ...), not by the file.

Usage: python -I tools/binxml.py <file.bin> [max_depth]   prints the tree
"""
import struct, sys


class Node:
    __slots__ = ("a", "b", "kids")
    def __init__(self, a, b): self.a, self.b, self.kids = a, b, []


def parse(data):
    flag = data[0]; pos = 1

    def cstr():
        nonlocal pos
        e = data.index(b"\0", pos); s = data[pos:e].decode("utf8", "replace"); pos = e + 1; return s

    def node():
        nonlocal pos
        a = "" if flag else cstr(); b = cstr()
        n, = struct.unpack_from("<H", data, pos); pos += 2
        nd = Node(a, b)
        stack.append((nd, n))
        return nd

    # iterative, the files nest deep
    stack = []; root = node(); todo = [(root, stack.pop()[1])]
    while todo:
        parent, left = todo[-1]
        if left == 0: todo.pop(); continue
        todo[-1] = (parent, left - 1)
        child = node(); _, n = stack.pop(); parent.kids.append(child); todo.append((child, n))
    return flag, root, pos


def count(n):
    c, d, stack = 0, 0, [(n, 1)]
    while stack:
        x, dep = stack.pop(); c += 1; d = max(d, dep); stack.extend((k, dep + 1) for k in x.kids)
    return c, d


def dump(n, depth=0, maxd=6, out=print):
    out("  " * depth + (f"{n.a!r}=" if n.a else "") + repr(n.b) + (f" [{len(n.kids)}]" if n.kids else ""))
    if depth < maxd:
        for k in n.kids: dump(k, depth + 1, maxd, out)


if __name__ == "__main__":
    data = open(sys.argv[1], "rb").read(); flag, root, end = parse(data); c, d = count(root)
    print(f"flag {flag}, {c} nodes, depth {d}, consumed {end} of {len(data)} bytes")
    dump(root, 0, int(sys.argv[2]) if len(sys.argv) > 2 else 4)
