"""The sprite scene files (.bin) read the way imf::SpriteSet::Create reads them (evidence C, the decompile;
the node order is the one imf::BinXmlReader's cursor walks: depth first, Step = next node).

  SpriteSet       Width, Height, FrameRate (the first top-level node: xmlns:xsi, xmlns:xsd, then these)
  SpriteDefinition (every other top-level node)
    <xmlattr>     Id, Name, LinkageName, OffsetX, OffsetY, FrameCount, Duration, Width, Height
    Instances     per child: <xmlattr> InstanceName, DefinitionName, Depth, X, Y, Rotation, ScaleX, ScaleY,
                  StartFrame, EndFrame, Red, Green, Blue, Alpha, Visible; then one child per key transform
                  (imf::ReadTransform): StartFrame, EndFrame, Position{X, Y}, Scale{X, Y}, Rotation,
                  Red, Green, Blue, Alpha, Visible
    Labels        per child: Key (frame), Value (name)
    Sounds        (empty in these files)
    Shapes        per child: <xmlattr>{Type: Circle, Rectangle, Point, Polygon}, Data (floats), Name, Transforms
  Positions (instance X/Y, transform Position) are divided by the content scale (2) when read.

  python -I tools/scene.py <file.bin> [symbol]     prints the symbol (or a summary)
"""
import json, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import binxml


def transform(n):
    v = [k.b for k in n.kids]
    return {"start": int(v[0]), "end": int(v[1]), "x": float(n.kids[2].kids[0].b), "y": float(n.kids[2].kids[1].b),
            "sx": float(n.kids[3].kids[0].b), "sy": float(n.kids[3].kids[1].b), "rot": float(v[4]),
            "rgba": [float(x) for x in v[5:9]], "visible": v[9] == "true"}


def load(path):
    flag, root, _ = binxml.parse(Path(path).read_bytes())
    head = [k.b for k in root.kids[0].kids]
    out = {"width": int(head[2]), "height": int(head[3]), "fps": int(head[4]), "defs": {}}
    for d in root.kids[1:]:
        a = [k.b for k in d.kids[0].kids]
        sd = {"id": int(a[0]), "name": a[1], "linkage": a[2], "ox": float(a[3]), "oy": float(a[4]), "frames": int(a[5]),
              "duration": float(a[6]), "w": float(a[7]), "h": float(a[8]), "instances": [], "labels": {}, "shapes": []}
        for inst in d.kids[1].kids:
            v = [k.b for k in inst.kids[0].kids]
            sd["instances"].append({"name": v[0], "def": v[1], "depth": float(v[2]), "x": float(v[3]), "y": float(v[4]),
                                    "rot": float(v[5]), "sx": float(v[6]), "sy": float(v[7]), "start": int(v[8]), "end": int(v[9]),
                                    "rgba": [float(x) for x in v[10:14]], "visible": v[14] == "true",
                                    "keys": [transform(t) for t in inst.kids[1:]]})
        for lab in d.kids[2].kids:
            sd["labels"][int(lab.kids[0].b)] = lab.kids[1].b
        for sh in d.kids[4].kids:
            sd["shapes"].append({"type": sh.kids[0].kids[0].b, "data": [float(k.b) for k in sh.kids[1].kids],
                                 "name": sh.kids[2].b, "keys": [transform(t) for t in sh.kids[3].kids]})
        out["defs"][sd["name"]] = sd
    return out


if __name__ == "__main__":
    s = load(sys.argv[1])
    if len(sys.argv) > 2:
        print(json.dumps(s["defs"][sys.argv[2]], indent=None).replace('}, {', '},\n {'))
    else:
        print(len(s["defs"]), "definitions", s["width"], s["height"], s["fps"])
