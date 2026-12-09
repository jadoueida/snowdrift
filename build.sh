#!/bin/bash
# Builds Snowdrift.app: a universal binary (Apple silicon and Intel), sandboxed, hardened runtime,
# ad-hoc signed. Uses only the Swift compiler and Apple's own tools. Nothing is downloaded.
#
#   ./build.sh         the app, in build/Snowdrift.app (./install.sh builds and installs it)
#   ./build.sh --dev   "Snowdrift Dev", with test flags and debug output, in build/dev/Snowdrift.app
set -euo pipefail
cd "$(dirname "$0")"

SDK="$(xcrun --sdk macosx --show-sdk-path)"
FLAGS=()
OUT="build"
if [ "${1:-}" = "--dev" ]; then
    FLAGS=(-D DEVTOOLS)
    OUT="build/dev"
fi
APP="$OUT/Snowdrift.app"

rm -rf "$APP" build/Snowdrift-*
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for ARCH in arm64 x86_64; do
    swiftc -O -wmo -swift-version 5 -sdk "$SDK" -target "$ARCH-apple-macos14.0" ${FLAGS[@]+"${FLAGS[@]}"} \
        -o "build/Snowdrift-$ARCH" Sources/*.swift
done
lipo -create -output "$APP/Contents/MacOS/Snowdrift" build/Snowdrift-arm64 build/Snowdrift-x86_64
rm -f build/Snowdrift-arm64 build/Snowdrift-x86_64
if [ "$OUT" = "build" ]; then
    strip -x "$APP/Contents/MacOS/Snowdrift"
fi

cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ "$OUT" = "build/dev" ]; then
    # Its own name and bundle id: separate settings from the installed app, and never mistaken for it.
    /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier local.snowdrift.dev' \
        -c 'Set :CFBundleName Snowdrift Dev' -c 'Set :CFBundleDisplayName Snowdrift Dev' \
        "$APP/Contents/Info.plist"
fi
plutil -lint "$APP/Contents/Info.plist" >/dev/null
if [ -f Resources/AppIcon.icns ]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

codesign --force --sign - --options runtime --timestamp=none \
    --entitlements Resources/Snowdrift.entitlements "$APP"
codesign --verify --strict "$APP"

echo "Built $APP"
