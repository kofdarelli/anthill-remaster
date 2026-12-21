#!/bin/bash
# One-time: godot-cpp (the official C++ bindings, pinned) and SCons in the project's venv.
cd "$(dirname "$0")/../.."
[ -d native/godot-cpp ] || git clone -q https://github.com/godotengine/godot-cpp.git native/godot-cpp
git -C native/godot-cpp checkout -q 7d69bf214ce5f4bd2a75ce9047f606bdd536e679
.venv/Scripts/python.exe -m pip install -q scons
