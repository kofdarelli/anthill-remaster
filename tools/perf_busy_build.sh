#!/bin/bash
# Visualizer.build's cost at a busy point of a level: the bot (tools/pc/perf_build_bot.gd) plays it, and the busiest
# 10 s chunk's median build must stay within BUSY_BUILD_MS (default 2). perf_check.sh times level33's first updates;
# this times the draw list with tens of creeps, resources and effects on screen (level1 at about 150 s: main's code
# took 9-11 ms there; the GDScript draw list about 6; with the native DrawCore / DrawMenu about 0.85-1.0 ms, up to 2 ms
# while another Godot runs beside it).
#   tools/perf_busy_build.sh [level1] [seconds=160]
# Takes build/.check.lock while it runs (other checks running in parallel would make the timing meaningless).
cd "$(dirname "$0")/.."
GD=${GODOT:-/c/Users/PC/Downloads/9heroes/project/build/tools/godot/Godot_v4.7.2-stable_win64_console.exe}
LEVEL=${1:-level1}; SECS=${2:-160}
LIMIT=${BUSY_BUILD_MS:-2}
if [ -z "$CHECK_LOCK_HELD" ]; then
  until mkdir build/.check.lock 2>/dev/null; do sleep 5; done
  trap 'rmdir build/.check.lock' EXIT
fi
mkdir -p build/logs
"$GD" --log-file "$PWD/build/logs/godot_busy_build_$$_$RANDOM.log" --headless --audio-driver Dummy --path game --import >/dev/null 2>&1 || true
out=$(PROBE="$LEVEL $SECS" "$GD" --log-file "$PWD/build/logs/godot_busy_build_$$_$RANDOM.log" --headless --audio-driver Dummy --path game -s ../tools/pc/perf_build_bot.gd 2>&1)
line=$(echo "$out" | grep "^BUILD ")
med=$(echo "$line" | awk '{print $5}')
if [ -z "$med" ]; then echo "BUSY BUILD FAIL: no timings"; echo "$out" | tail -5; exit 1; fi
echo "$out" | grep "^t " | tail -3
if awk "BEGIN{exit !($med <= $LIMIT)}"; then
  echo "BUSY BUILD OK: $LEVEL worst 10 s median $med ms (limit $LIMIT)"
else
  echo "BUSY BUILD FAIL: $LEVEL worst 10 s median $med ms (limit $LIMIT)"; exit 1
fi
