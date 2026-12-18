#!/bin/bash
# Widescreen must not change the simulation: level 0 from the recorded touches, each touch put where a player of a
# wide window would put the finger (a pinned HUD button where it is drawn) and taken back through the window's own
# mapping (Wide.window_touch), at 21:9, 16:9, 16:10 and 4:3. Each line must say MATCH and "0 touches differ".
cd "$(dirname "$0")/.."
for w in 2560x1080 1920x1080 1920x1200 1440x1080; do
  out=$(ANTHILL_WIDE=1 ANTHILL_WIDE_WINDOW=$w tools/play_compare.sh level0 100000 touches --cam 2>&1)
  echo "$w: $(echo "$out" | grep -o '[0-9]* touches differ') / $(echo "$out" | tail -1)"
done
