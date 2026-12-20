#!/bin/bash
# Real-window test of left drags (tools/pc/leftdrag.gd): windowed 1440x960 and the screen-filling mode, on level 0 (its
# "draw the trail" step) and a later level. Needs a display; windows go on screen 1, silent.
cd "$(dirname "$0")/../.."
GD=${GODOT:-build/tools/godot/Godot_v4.7.2-stable_win64_console.exe}
export ANTHILL_HD=1 ANTHILL_WIDE=1
rc=0
for cfg in "windowed level0" "windowed level11" "full level0" "full level11"; do
  set -- $cfg
  out=$(timeout 180 "$GD" --audio-driver Dummy --screen 1 --path game -s ../tools/pc/leftdrag.gd -- boot $1 $2 1440 960 2>&1)
  echo "$1 $2: $(echo "$out" | grep -m1 '^window' | cut -d' ' -f1-4,6-7) / $(echo "$out" | grep -m1 '^leftdrag')"
  echo "$out" | grep '^FAIL'
  echo "$out" | grep -q '^leftdrag: 0 failed' || rc=1
done
exit $rc
