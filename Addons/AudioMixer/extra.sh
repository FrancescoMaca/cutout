#!/bin/sh
# Called by addons.sh with the add-on's bundle and the signing identity, before the bundle is signed:
# builds the audio driver for virtual devices and puts it inside the bundle. It is only copied to the
# system when the user chooses to install it from the Devices page.
set -e
BUNDLE=$1
IDENTITY=$2
DIR=$(dirname "$0")
DRIVER="$BUNDLE/Contents/Resources/CutoutAudio.driver"
rm -rf "$DRIVER"
mkdir -p "$DRIVER/Contents/MacOS"
cp "$DIR/Driver/Info.plist" "$DRIVER/Contents/Info.plist"
OUT="$DRIVER/Contents/MacOS/CutoutAudio"
for ARCH in arm64 x86_64; do
    xcrun clang -bundle -O2 -arch $ARCH -mmacosx-version-min=14.6 -framework CoreAudio -framework CoreFoundation \
        -o "$OUT.$ARCH" "$DIR/Driver/CutoutAudio.c"
done
lipo -create "$OUT.arm64" "$OUT.x86_64" -output "$OUT"
rm "$OUT.arm64" "$OUT.x86_64"
codesign --force --sign "${IDENTITY:--}" "$DRIVER"
