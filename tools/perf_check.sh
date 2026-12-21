#!/bin/bash
# The cost of an update of a BUSY level: the bot (tools/pc/perf_bot.gd) plays the level by the rules, headless, and
# prints the simulation's (Simulator.update) and the draw list's (Visualizer.build) mean cost per 10 s of game time.
# The worst 10 s of each must stay under its limit: SIM_MS (default 0.5: the native simulation, SimCore, takes 0.1-0.15 ms
# there, the GDScript one took 2.3 ms) and BUILD_MS (default 12; the Visualizer was 8-9 ms on level1's busiest part when
# this check moved to the bot: lower it once the draw list is faster). The idle start of a level says nothing.
#   tools/perf_check.sh [level1] [seconds=180]
# Takes build/.check.lock while it runs (other checks running in parallel would make the timing meaningless).
cd "$(dirname "$0")/.."
GD=${GODOT:-/c/Users/PC/Downloads/9heroes/project/build/tools/godot/Godot_v4.7.2-stable_win64_console.exe}
LEVEL=${1:-level1}; N=${2:-180}
SIM=${SIM_MS:-0.5}; BUILD=${BUILD_MS:-12}
mkdir -p build/logs
if [ -z "$CHECK_LOCK_HELD" ]; then
  until mkdir build/.check.lock 2>/dev/null; do sleep 5; done
  trap 'rmdir build/.check.lock' EXIT
fi
LOG="$(pwd)/build/logs/godot_perf_check_$$_$RANDOM.log"
"$GD" --log-file "$LOG" --headless --audio-driver Dummy --path game --import >/dev/null 2>&1 || true
out=$(PROBE="$LEVEL $N" "$GD" --log-file "$LOG" --headless --audio-driver Dummy --path game -s ../tools/pc/perf_bot.gd 2>&1)
rows=$(echo "$out" | grep -E "^t +[0-9]+ s +sim")
if [ -z "$rows" ] || echo "$out" | grep -q "SCRIPT ERROR"; then echo "PERF FAIL: no timings"; echo "$out" | grep -E "SCRIPT ERROR|ERROR" | head -5; exit 1; fi
worst() { echo "$rows" | awk -v f="$1" '{for (i = 1; i < NF; i++) if ($i == f) print $(i + 1), $2}' | sort -g | tail -1; }
read -r sim sim_t <<< "$(worst sim)"
read -r build build_t <<< "$(worst build)"
if awk "BEGIN{exit !($sim <= $SIM && $build <= $BUILD)}"; then r="PERF OK"; else r="PERF FAIL"; fi
echo "$r: $LEVEL under the bot, worst 10 s: sim $sim ms (at $sim_t s, limit $SIM), build $build ms (at $build_t s, limit $BUILD)"
[ "$r" = "PERF OK" ]
