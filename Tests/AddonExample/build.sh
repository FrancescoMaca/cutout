#!/bin/sh
# Builds the example add-on and installs it into Cutout's add-ons folder (quit and reopen Cutout to load it).
set -e
cd "$(dirname "$0")/../.."
B="$HOME/Library/Application Support/Cutout/Addons/Example.cutoutaddon"
rm -rf "$B"; mkdir -p "$B/Contents/MacOS"
cp Tests/AddonExample/Info.plist "$B/Contents/Info.plist"
xcrun swiftc -emit-library -module-name Example -parse-as-library -default-isolation MainActor -suppress-warnings \
    -target "$(uname -m)-apple-macos14.6" -Xlinker -bundle -o "$B/Contents/MacOS/Example" \
    Cutout/Addons/AddonAPI.swift Tests/AddonExample/ExampleAddon.swift
IDENTITY=$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')
codesign --force --sign "${IDENTITY:--}" "$B"
echo "Installed $B"
