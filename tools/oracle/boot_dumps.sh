#!/bin/bash
# The oracle's boot draw lists in small batches (the last batch also runs to frame 700, past the last tap, so
# boot_log.jsonl holds every tap) (tools/oracle/draw_frames.py boot): each System::Draw in the oracle
# leaks Godot pool memory through the stand-in VisualServer, and after a few dozen menu frames every QuadBatch draws
# only its first entry (seen from boot frame 500 with --every). A batch of 4 frames per run stays well below that.
#   tools/oracle/boot_dumps.sh 300,330,500,560 [per run]
cd "$(dirname "$0")/../.."
FRAMES=$(echo "$1" | tr ',' '\n' | sort -n | tr '\n' ' '); N=${2:-4}
set -- $FRAMES
while [ $# -gt 0 ]; do
  B=""; for i in $(seq $N); do [ $# -gt 0 ] && { B="$B${B:+,}$1"; shift; }; done
.venv/Scripts/python.exe -B tools/oracle/draw_frames.py boot 700 2>&1 | grep "^frame" | sed 's/ ->.*//'
  .venv/Scripts/python.exe -B tools/oracle/draw_frames.py boot "$B" 2>&1 | grep "^frame" | sed 's/ ->.*//'
done
.venv/Scripts/python.exe -B tools/oracle/draw_frames.py boot 700 2>&1 | grep "^frame" | sed 's/ ->.*//'
