#!/bin/bash
# Decompile the game code of libgodot_android.so into build/decompiled/game.c (+ game.asm).
# Usage: GHIDRA=/path/to/ghidra tools/decompile.sh      (Ghidra 12 headless; takes a long time)
set -e
cd "$(dirname "$0")/.."
G=${GHIDRA:-/c/Users/PC/Downloads/ghidra_12.0.4_PUBLIC_20260303/ghidra_12.0.4_PUBLIC}
P=$(cygpath -w "$PWD"); mkdir -p build/ghidra build/decompiled
cmd //c "$(cygpath -w "$G/support/analyzeHeadless.bat")" "$P\\build\\ghidra" anthill \
  -import "$P\\assets_original\\apk\\lib\\armeabi\\libgodot_android.so" -overwrite \
  -scriptPath "$P\\tools\\ghidra" -preScript NoBogusNoReturn.java -postScript ExportGame.java "$P\\build\\decompiled" \
  > build/ghidra.log 2>&1
grep EXPORTED build/ghidra.log
