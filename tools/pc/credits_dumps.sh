#!/bin/bash
# The original's credits screen (CreditsMenu) dumped by the oracle: the main menu's Credits tapped at boot frame 400,
# the credits' Back at 760 (after the first pane change at about 702). A few frames per run (the oracle's QuadBatches
# lose entries in long draw runs, see tools/oracle/boot_dumps.sh); each run takes the shared check lock.
#   tools/pc/credits_dumps.sh [frames]
cd "$(dirname "$0")/../.."
FRAMES=${1:-403,420,440,480,500,600,700,701,702,703,720,762,770,780,800,840}
TAPS=400:button_credits,760:button_mainmenu
set -- $(echo "$FRAMES" | tr ',' ' ')
while [ $# -gt 0 ]; do
  B=""; for i in 1 2 3; do [ $# -gt 0 ] && { B="$B${B:+,}$1"; shift; }; done
  until mkdir build/.check.lock 2>/dev/null; do sleep 30; done
  .venv/Scripts/python.exe -B tools/oracle/draw_frames.py boot "$B" --name boot_credits --taps $TAPS 2>&1 | grep "^frame" | sed 's/ ->.*//'
  rmdir build/.check.lock
done
