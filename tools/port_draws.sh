#!/bin/bash
# The port's draw lists for chosen frames of level 0 (game/tests/draw_frames.gd) and the full comparison with the
# oracle's (tools/compare_draws.py --full).
#   tools/port_draws.sh level0 300,1500,5000,10400 [-v]
cd "$(dirname "$0")/.."
GD=${GODOT:-/c/Users/PC/Downloads/9heroes/project/build/tools/godot/Godot_v4.7.2-stable_win64_console.exe}
LEVEL=${1:-level0}; FRAMES=${2:-300,1500,5000,10400}; shift 2 2>/dev/null || shift $#
"$GD" --log-file build/logs/godot_port_draws_$$_$RANDOM.log --headless --audio-driver Dummy --path game -s res://tests/draw_frames.gd -- "$LEVEL" "$FRAMES" < /dev/null 2>&1 \
  | grep -v "^\s*$\|ObjectDB instances were leaked\|resources still in use\|at: cleanup\|at: clear\|^Godot Engine\|^frame " || true
python -I tools/compare_draws.py "$LEVEL" "$FRAMES" --full "$@"
