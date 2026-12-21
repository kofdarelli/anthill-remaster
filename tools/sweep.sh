#!/bin/bash
# Replay every recorded level (no player input) in the port, in parallel, and print each level's first difference.
#   tools/sweep.sh [seconds=240] [levels...]       (default: every build/oracle/levelN.jsonl)
# Per-run output: build/port/<level>.jsonl, build/logs/sweep_<level>.txt. Takes build/.check.lock while it runs.
cd "$(dirname "$0")/.."; ROOT=$PWD
GD=${GODOT:-/c/Users/PC/Downloads/9heroes/project/build/tools/godot/Godot_v4.7.2-stable_win64_console.exe}
SECS=${1:-240}; shift 2>/dev/null
LEVELS="$*"
[ -z "$LEVELS" ] && LEVELS=$(ls build/oracle | grep -E '^level[0-9]+\.jsonl$' | sed 's/\.jsonl//' | grep -v '^level0$' | sort -V)
# The lock: taken here unless the caller already holds it (CHECK_LOCK_HELD=1), so a wrapper script can't deadlock.
if [ -z "$CHECK_LOCK_HELD" ]; then
  until mkdir build/.check.lock 2>/dev/null; do sleep 5; done
  trap 'rmdir build/.check.lock' EXIT
fi
JOBS=${JOBS:-$(nproc)}
mkdir -p build/logs
"$GD" --log-file "$ROOT/build/logs/godot_sweep_$$_$RANDOM.log" --headless --audio-driver Dummy --path game --import >/dev/null 2>&1 || true
run() {
  "$GD" --log-file "$ROOT/build/logs/godot_sweep_$$_$RANDOM.log" --headless --audio-driver Dummy --path game -s res://tests/replay.gd -- "$1" "$SECS" 6 2>&1 \
    | grep -v "^\s*$\|ObjectDB instances were leaked\|resources still in use\|at: cleanup\|at: clear" > build/logs/sweep_$1.txt
  python -I tools/diff_oracle.py build/oracle/$1.jsonl build/port/$1.jsonl >> build/logs/sweep_$1.txt 2>&1
}
# A pool: a new level starts as soon as any finishes (not in fixed groups of 6 waiting for the slowest).
for l in $LEVELS; do
  while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do wait -n; done
  run $l &
done; wait
for l in $LEVELS; do
  r=$(grep -m1 -E "^MATCH|FIRST DIVERGENCE" build/logs/sweep_$l.txt)
  e=$(grep -m1 -E 'SCRIPT ERROR|ERROR' build/logs/sweep_$l.txt)
  echo "$l: ${r:-?} ${e:+ [$e]}"
done
