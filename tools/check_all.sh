#!/bin/bash
# The three simulation checks that must stay MATCH after every code change, and the performance check (PERF OK).
cd "$(dirname "$0")/.."
tools/port_replay.sh level11 180 6 2>&1 | tail -1
tools/play_compare.sh level0 2>&1 | tail -1
tools/play_compare.sh level0 100000 touches --cam 2>&1 | tail -1
# and the update's cost (an update that takes longer than its 16.7 ms makes the game run slow, whatever the monitor)
if [ -d build/.check.lock ]; then CHECK_LOCK_HELD=1 tools/perf_check.sh 2>&1 | tail -1; else tools/perf_check.sh 2>&1 | tail -1; fi
# and the draw list's cost at a busy point (level1 with tens of creeps)
if [ -d build/.check.lock ]; then CHECK_LOCK_HELD=1 tools/perf_busy_build.sh 2>&1 | tail -1; else tools/perf_busy_build.sh 2>&1 | tail -1; fi
