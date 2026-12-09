#!/bin/bash
# Renders demo media offscreen over a made-up desktop (see Tools/Demo/main.swift for the modes).
# Usage: MODE=still|probe|gif|mp4 SCALE=1|2 Tools/demo.sh <output-folder>
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -O -swift-version 5 -D DEVTOOLS -sdk "$(xcrun --sdk macosx --show-sdk-path)" -o build/demo \
    Sources/Settings.swift Sources/WindowTracker.swift Sources/SnowScene.swift Sources/Sprite.swift \
    Sources/Bobert.swift Sources/Renderer.swift Tools/Demo/main.swift
build/demo "$1"
