#!/bin/bash
# Real-window tests of the mouse's left drags. Needs a display; windows go on screen 1, silent; Godot's log goes to
# build/logs (not the game's user folder).
# 1. tools/pc/leftdrag.gd: windowed 1440x960, Borderless and Exclusive fullscreen, on level 0 (its "draw the trail" step)
#    and a later level: a press on the handle (or within its reach) draws, a press far from it draws nothing, a left
#    drag never moves the view.
# 2. tools/pc/tutorial_play.gd: level 0's whole tutorial played as a player plays it (main.gd's updates running on
#    their own, uncapped frames, VSync off), 16:9 windowed (widescreen margins) and Exclusive fullscreen: every trail
#    the tutorial asks for, the "clean up" worker trail to the corpses, the handle held while the hill has no trail,
#    the handle moved around the screen, Space + drag from anywhere, trails after the tutorial.
#    TUTORIAL_SPEED (default 2): Engine.time_scale, the updates still come from the engine's physics ticks.
cd "$(dirname "$0")/../.."; ROOT=$PWD
GD=${GODOT:-build/tools/godot/Godot_v4.7.2-stable_win64_console.exe}
export ANTHILL_HD=1 ANTHILL_WIDE=1
mkdir -p build/logs
rc=0
for cfg in "windowed level0" "windowed level11" "full level0" "full level11" "exclusive level0"; do
  set -- $cfg
  out=$(timeout 180 "$GD" --log-file "$ROOT/build/logs/leftdrag.log" --audio-driver Dummy --screen 1 --path game -s ../tools/pc/leftdrag.gd -- boot $1 $2 1440 960 2>&1)
  echo "$1 $2: $(echo "$out" | grep -m1 '^window' | cut -d' ' -f1-4,6-7) / $(echo "$out" | grep -m1 '^leftdrag')"
  echo "$out" | grep '^FAIL'
  echo "$out" | grep -q '^leftdrag: 0 failed' || rc=1
done
for cfg in "windowed 1600 900" "exclusive 0 0"; do
  set -- $cfg
  out=$(timeout 900 "$GD" --log-file "$ROOT/build/logs/tutorial_play.log" --audio-driver Dummy --screen 1 --path game -s ../tools/pc/tutorial_play.gd -- boot $1 $2 $3 ${TUTORIAL_SPEED:-2} 2>&1)
  echo "tutorial $1: $(echo "$out" | grep -m1 '^window' | cut -d' ' -f1-4,6-7) / $(echo "$out" | grep -c '^ok') ok / $(echo "$out" | grep -m1 '^tutorial_play')"
  echo "$out" | grep '^FAIL\|SCRIPT ERROR'
  echo "$out" | grep -q '^tutorial_play: 0 failed' || rc=1
done
exit $rc
