#!/bin/bash
# Renders the realistic demo video offscreen (see Tools/Video/main.swift for the modes).
# Usage: MODE=still|video Tools/video.sh <output-folder>
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -O -swift-version 5 -D DEVTOOLS -sdk "$(xcrun --sdk macosx --show-sdk-path)" -o build/video \
    Sources/Settings.swift Sources/WindowTracker.swift Sources/SnowScene.swift Sources/Sprite.swift \
    Sources/Bobert.swift Sources/Renderer.swift Tools/Video/main.swift
build/video "$1"
