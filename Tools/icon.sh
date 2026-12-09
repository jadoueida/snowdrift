#!/bin/bash
# Draws the app icon in code and writes Resources/AppIcon.icns. Usage: Tools/icon.sh [preview.png]
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -O -swift-version 5 -sdk "$(xcrun --sdk macosx --show-sdk-path)" -o build/icon \
    Sources/Sprite.swift Tools/Icon/main.swift
build/icon build/AppIcon.iconset ${1:+"$1"}
iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
echo "wrote Resources/AppIcon.icns"
