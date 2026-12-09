#!/bin/bash
# Live test: builds a development copy of the app (build.sh --dev), runs it with fast snow next to three
# test windows for about 25 seconds, and captures only those windows (no other app) a few times.
# Needs Screen Recording for the terminal. Quit the installed Snowdrift first.
# Usage: Tools/livetest.sh <output-folder>
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:?usage: Tools/livetest.sh <output-folder>}"
mkdir -p "$OUT" build
SDK="$(xcrun --sdk macosx --show-sdk-path)"
swiftc -O -swift-version 5 -sdk "$SDK" -o build/testwindows Tools/TestWindows/main.swift
swiftc -O -swift-version 5 -sdk "$SDK" -o build/capture Tools/Capture/main.swift

if pgrep -x Snowdrift >/dev/null; then
    echo "Snowdrift is running. Quit it from the snowflake menu first; this test runs its own development copy." >&2
    exit 1
fi
./build.sh --dev >/dev/null

build/dev/Snowdrift.app/Contents/MacOS/Snowdrift --debug --seconds 26 -depositBoost 12 -intensity 2 \
    -hideFromCapture NO >"$OUT/snowdrift.log" 2>&1 &
SNOW=$!
sleep 1
build/testwindows >"$OUT/testwindows.log" 2>&1 &
WINDOWS=$!

shot() { sleep "$1"; build/capture "$OUT/$2.png" "$SNOW" "$WINDOWS" >/dev/null; echo "captured $2"; }
shot 9 a-settled
shot 1.25 b-just-moved
shot 3 c-after-move
shot 4 d-after-close

wait "$WINDOWS" || true
wait "$SNOW" || true
echo "done; log in $OUT/snowdrift.log"
