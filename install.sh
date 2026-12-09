#!/bin/bash
# Builds Snowdrift, installs it in /Applications (replacing an older Snowdrift there), and opens it.
set -euo pipefail
cd "$(dirname "$0")"

DEST="/Applications/Snowdrift.app"
ID="local.snowdrift.app"

if [ -e "$DEST" ]; then
    existing="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEST/Contents/Info.plist" 2>/dev/null || true)"
    if [ "$existing" != "$ID" ]; then
        echo "$DEST exists but is not this Snowdrift (bundle id: ${existing:-unknown}). Leaving it alone." >&2
        exit 1
    fi
fi

./build.sh

if pgrep -x Snowdrift >/dev/null; then
    echo "Quitting the running Snowdrift"
    pkill -x Snowdrift || true
    for _ in $(seq 1 50); do
        pgrep -x Snowdrift >/dev/null || break
        sleep 0.1
    done
fi

rm -rf "$DEST"
ditto build/Snowdrift.app "$DEST"
rm -rf build/Snowdrift.app
codesign --verify --strict "$DEST"
open "$DEST"
echo "Installed $DEST and opened it."
