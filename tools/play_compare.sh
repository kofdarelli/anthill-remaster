#!/bin/bash
# Replay a played level in the port (game/tests/replay_play.gd) and compare it with the oracle's replay log.
#   tools/play_compare.sh level0 [frames] [commands|touches] [compare_play options...]
set -e
cd "$(dirname "$0")/.."
GD=${GODOT:-/c/Users/PC/Downloads/9heroes/project/build/tools/godot/Godot_v4.7.2-stable_win64_console.exe}
LEVEL=${1:-level0}; FRAMES=${2:-100000}; MODE=${3:-commands}; shift 3 2>/dev/null || shift $#
"$GD" --log-file build/logs/godot_play_compare_$$_$RANDOM.log --headless --audio-driver Dummy --path game --import >/dev/null 2>&1 || true   # refresh the class cache
"$GD" --log-file build/logs/godot_play_compare_$$_$RANDOM.log --headless --audio-driver Dummy --path game -s res://tests/replay_play.gd -- "$LEVEL" "$FRAMES" "$MODE" 2>&1 \
  | grep -v "^\s*$\|ObjectDB instances were leaked\|resources still in use\|at: cleanup\|at: clear" || true
python -I tools/compare_play.py "$LEVEL" "$@" || true
