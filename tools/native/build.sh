#!/bin/bash
# Builds the native library: windows (default) and/or android.   tools/native/build.sh [windows] [android]
cd "$(dirname "$0")/../../native"
PY=../.venv/Scripts/python.exe
NDK_HOME=${ANDROID_HOME:-/c/Users/PC/AppData/Local/Android/Sdk}
for p in ${@:-windows}; do
  if [ "$p" = android ]; then $PY -m SCons platform=android arch=arm64 target=template_release ANDROID_HOME="$NDK_HOME" -j16 || exit 1
  else $PY -m SCons platform=windows target=template_release -j16 || exit 1; fi
done
