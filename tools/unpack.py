"""Unpacks original/anthill.apk into assets_original/apk/ (read-only afterwards).

The APK is untrusted data: entries are only written as plain files, any entry that would land outside the
target folder is refused, and nothing from it is ever executed.
Usage: python -I tools/unpack.py
"""
import hashlib, os, stat, sys, zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APK = ROOT / "original" / "anthill.apk"
OUT = ROOT / "assets_original" / "apk"
SHA = "73591d467678b81da9e423554ae7f9e5f1508c0955421169db8f6969db334611"


def main():
    h = hashlib.sha256(APK.read_bytes()).hexdigest()
    if h != SHA: sys.exit(f"checksum differs: {h}")
    OUT.mkdir(parents=True, exist_ok=True); base = OUT.resolve(); n = 0
    with zipfile.ZipFile(APK) as z:
        for i in z.infolist():
            if i.is_dir(): continue
            dst = (OUT / i.filename).resolve()
            if base not in dst.parents: sys.exit(f"refused entry outside the target: {i.filename}")
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_bytes(z.read(i)); n += 1
    for f in OUT.rglob("*"):
        if f.is_file(): os.chmod(f, stat.S_IREAD)
    print(f"{n} files -> {OUT}")


if __name__ == "__main__":
    main()
