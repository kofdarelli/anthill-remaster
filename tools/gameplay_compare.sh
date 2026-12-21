#!/bin/bash
# Replay a scripts/gameplay.py recording's touches in the port and compare its rows and counts with the oracle's.
#   tools/gameplay_compare.sh LEVEL NAME [frames] [compare_rows options...]
# The recording's settings go in as for the oracle: ANTHILL_UPGRADES (the owned upgrades), ANTHILL_IMMORTAL_HIVE=1,
# ANTHILL_HIVE_FLOOR=N. Output rows: ANTHILL_PORT_DIR (default build/port)/NAME.play.jsonl.
set -e
cd "$(dirname "$0")/.."
GD=${GODOT:-/c/Users/PC/Downloads/9heroes/project/build/tools/godot/Godot_v4.7.2-stable_win64_console.exe}
LEVEL=$1; NAME=$2; FRAMES=${3:-100000}; shift 3 2>/dev/null || shift $#
ANTHILL_PAST_REPLAY=1 "$GD" --log-file build/logs/godot_gameplay_compare_$$_$RANDOM.log --headless --audio-driver Dummy --path game -s res://tests/replay_play.gd -- "$LEVEL" "$FRAMES" touches "$NAME" 2>&1 \
  | grep -v "^\s*$\|ObjectDB instances were leaked\|resources still in use\|at: cleanup\|at: clear\|no oracle replay log\|_read_commands\|at: _init" || true
python -I tools/compare_rows.py "$NAME" "$@"
