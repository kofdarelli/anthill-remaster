#!/bin/bash
# The cost of one update of a busy level (the game's own _physics_process: simulation + draw list), headless, with
# the PC layer on as in play (tools/pc/perf_split.gd). Fails when an update takes longer than LIMIT_MS (default 8:
# half of the 16.7 ms an update may take at 60 a second, with room for a slower machine and for the painting), or
# when Visualizer.build alone takes longer than BUILD_MS (default 6; it was 13 before its menus' lookups, label
# layouts and sprite walks were cached).
#   tools/perf_check.sh [level33] [updates=200]
# Takes build/.check.lock while it runs (other checks running in parallel would make the timing meaningless).
cd "$(dirname "$0")/.."
GD=${GODOT:-/c/Users/PC/Downloads/9heroes/project/build/tools/godot/Godot_v4.7.2-stable_win64_console.exe}
LEVEL=${1:-level33}; N=${2:-200}
LIMIT=${LIMIT_MS:-8}; BUILD=${BUILD_MS:-6}
if [ -z "$CHECK_LOCK_HELD" ]; then
  until mkdir build/.check.lock 2>/dev/null; do sleep 5; done
  trap 'rmdir build/.check.lock' EXIT
fi
"$GD" --log-file build/logs/godot_perf_check_$$_$RANDOM.log --headless --audio-driver Dummy --path game --import >/dev/null 2>&1 || true
out=$(PROBE="$LEVEL $N" "$GD" --log-file build/logs/godot_perf_check_$$_$RANDOM.log --headless --audio-driver Dummy --path game -s ../tools/pc/perf_split.gd 2>&1)
echo "$out" | grep "per update"
whole=$(echo "$out" | grep "whole _physics_process" | awk '{print $3}')
build=$(echo "$out" | grep "vis.build" | awk '{print $2}')
if [ -z "$whole" ] || [ -z "$build" ]; then echo "PERF FAIL: no timings"; echo "$out" | tail -5; exit 1; fi
if awk "BEGIN{exit !($whole <= $LIMIT && $build <= $BUILD)}"; then
  echo "PERF OK: $LEVEL update $whole ms (limit $LIMIT), build $build ms (limit $BUILD)"
else
  echo "PERF FAIL: $LEVEL update $whole ms (limit $LIMIT), build $build ms (limit $BUILD)"; exit 1
fi
