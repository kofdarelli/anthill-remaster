#!/bin/bash
# Replay every recorded level (no player input) in the port, in parallel, and print each level's first difference.
#   tools/sweep.sh [seconds=240] [levels...]       (default: every build/oracle/levelN.jsonl)
# Per-run output: build/port/<level>.jsonl, build/logs/sweep_<level>.txt. Takes build/.check.lock while it runs.
cd "$(dirname "$0")/.."
GD=${GODOT:-/c/Users/PC/Downloads/9heroes/project/build/tools/godot/Godot_v4.7.2-stable_win64_console.exe}
SECS=${1:-240}; shift 2>/dev/null
LEVELS="$*"
[ -z "$LEVELS" ] && LEVELS=$(ls build/oracle | grep -E '^level[0-9]+\.jsonl$' | sed 's/\.jsonl//' | grep -v '^level0$' | sort -V)
until mkdir build/.check.lock 2>/dev/null; do sleep 5; done
trap 'rmdir build/.check.lock' EXIT
mkdir -p build/logs
"$GD" --headless --audio-driver Dummy --path game --import >/dev/null 2>&1 || true
run() {
  "$GD" --headless --audio-driver Dummy --path game -s res://tests/replay.gd -- "$1" "$SECS" 6 2>&1 \
    | grep -v "^\s*$\|ObjectDB instances were leaked\|resources still in use\|at: cleanup\|at: clear" > build/logs/sweep_$1.txt
  python -I tools/diff_oracle.py build/oracle/$1.jsonl build/port/$1.jsonl >> build/logs/sweep_$1.txt 2>&1
}
N=0
for l in $LEVELS; do run $l & N=$((N+1)); [ $((N % 6)) -eq 0 ] && wait; done; wait
for l in $LEVELS; do
  r=$(grep -m1 -E "^MATCH|FIRST DIVERGENCE" build/logs/sweep_$l.txt)
  e=$(grep -m1 -E 'SCRIPT ERROR|ERROR' build/logs/sweep_$l.txt)
  echo "$l: ${r:-?} ${e:+ [$e]}"
done
