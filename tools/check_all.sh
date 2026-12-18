#!/bin/bash
# The three simulation checks that must stay MATCH after every code change.
cd "$(dirname "$0")/.."
tools/port_replay.sh level11 180 6 2>&1 | tail -1
tools/play_compare.sh level0 2>&1 | tail -1
tools/play_compare.sh level0 100000 touches --cam 2>&1 | tail -1
