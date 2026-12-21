#!/bin/bash
# Let the bot (game/tests/bot.gd) play every level (or the given ones), 6 at a time, and print its line per level plus
# any script error. Per-level output: build/logs/bot_<level>.txt.
#   tools/bot_all.sh [levels...]
cd "$(dirname "$0")/.."; ROOT=$PWD
GD=${GODOT:-/c/Users/PC/Downloads/9heroes/project/build/tools/godot/Godot_v4.7.2-stable_win64_console.exe}
LEVELS="$*"
[ -z "$LEVELS" ] && LEVELS=$(ls data/levels | grep -E '^level[0-9]+\.json$' | sed 's/\.json//' | sort -V)
mkdir -p build/logs
run() { "$GD" --log-file "$ROOT/build/logs/godot_bot_all_$$_$RANDOM.log" --headless --audio-driver Dummy --path game -s res://tests/bot.gd -- "$1" > build/logs/bot_$1.txt 2>&1; }
N=0
for l in $LEVELS; do run $l & N=$((N+1)); [ $((N % 6)) -eq 0 ] && wait; done; wait
for l in $LEVELS; do
  r=$(grep -m1 '^BOT' build/logs/bot_$l.txt)
  e=$(grep -c 'SCRIPT ERROR\|^ERROR' build/logs/bot_$l.txt | head -1)
  w=$(grep '^WARNING' build/logs/bot_$l.txt | sort -u | sed 's/WARNING: //' | tr '\n' ';')
  echo "${r:-$l: no result} | errors: $e | warnings: $w"
done
