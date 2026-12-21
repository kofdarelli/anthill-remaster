#!/bin/bash
# Replay a level in the GDScript port and compare it with the oracle's recording.
#   tools/port_replay.sh level11 [seconds] [every] [diff options...]
# Godot runs headless and silent; the binary is the one next to the 9heroes project (run, never copied).
set -e
cd "$(dirname "$0")/.."
GD=${GODOT:-/c/Users/PC/Downloads/9heroes/project/build/tools/godot/Godot_v4.7.2-stable_win64_console.exe}
LEVEL=${1:-level11}; SECONDS_=${2:-180}; EVERY=${3:-6}; shift 3 2>/dev/null || shift $#
"$GD" --log-file build/logs/godot_port_replay_$$_$RANDOM.log --headless --audio-driver Dummy --path game --import >/dev/null 2>&1 || true   # refresh the class cache
"$GD" --log-file build/logs/godot_port_replay_$$_$RANDOM.log --headless --audio-driver Dummy --path game -s res://tests/replay.gd -- "$LEVEL" "$SECONDS_" "$EVERY" 2>&1 \
  | grep -v "^\s*$\|ObjectDB instances were leaked\|resources still in use\|at: cleanup\|at: clear" || true
ORACLE=build/oracle/$LEVEL.jsonl
python -I tools/diff_oracle.py "$ORACLE" "build/port/$LEVEL.jsonl" "$@" || true
