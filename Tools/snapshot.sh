#!/bin/bash
# Renders offscreen previews of the snow over made-up windows. Usage: Tools/snapshot.sh <output-folder>
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:?usage: Tools/snapshot.sh <output-folder>}"
mkdir -p build
swiftc -O -swift-version 5 -D DEVTOOLS -sdk "$(xcrun --sdk macosx --show-sdk-path)" -o build/snapshot \
    Sources/Settings.swift Sources/WindowTracker.swift Sources/SnowScene.swift Sources/Sprite.swift Sources/Bobert.swift Sources/Renderer.swift \
    Tools/Snapshot/main.swift
build/snapshot "$OUT"
