#!/bin/sh
# Called by addons.sh with the add-on's bundle and the signing identity, before the bundle is signed:
# builds the small program that runs as root to control the fans, and puts it inside the bundle.
set -e
BUNDLE=$1
IDENTITY=$2
DIR=$(dirname "$0")
mkdir -p "$BUNDLE/Contents/Helpers"
HELPER="$BUNDLE/Contents/Helpers/cutout-fan-helper"
xcrun swiftc -O -target "$(uname -m)-apple-macos14.6" -o "$HELPER" \
    "$DIR/Helper/main.swift" "$DIR/Helper/FanHelper.swift" "$DIR/Helper/FanHardware.swift" "$DIR/Helper/FanService.swift" \
    Cutout/Features/SystemMonitor/SMC.swift "$DIR/FanProtocol.swift"
codesign --force --sign "${IDENTITY:--}" "$HELPER"
