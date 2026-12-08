#!/bin/sh
# Builds Cutout and wraps it in Cutout.dmg on your Desktop: a window with the app on the left
# and an Applications shortcut on the right, so installing is one drag.
#
#   sh dmg.sh
#
# To make a copy that opens on anyone's Mac without the "unidentified developer" block you need a
# paid Apple Developer account. Set these before running:
#   DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)"   signs the app and the disk image
#   NOTARY_PROFILE=cutout-notary                                  notarizes and staples it
# Create the profile once with:
#   xcrun notarytool store-credentials cutout-notary --apple-id you@example.com --team-id TEAMID
# (it asks for an app-specific password and keeps it in your Keychain, not in this folder).
set -e
cd "$(dirname "$0")"

NAME=Cutout
OUT="$HOME/Desktop/$NAME.dmg"
BACKGROUND=Config/icon/dmg-background.png

sh ./build.sh

APP=build/Cutout.app
[ -d "$APP" ] || { echo "build/Cutout.app is missing."; exit 1; }

if [ -n "$DEVELOPER_ID" ]; then
    # Same order as build.sh: the inner pieces first, then the app with its entitlements.
    echo "Signing with $DEVELOPER_ID"
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$APP/Contents/Helpers/cutout-fan-helper"
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$APP/Contents/Resources/PlayerWatch.dylib"
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" --entitlements Cutout/Cutout.entitlements "$APP"
    codesign --verify --strict --deep "$APP"
fi

STAGE=$(mktemp -d)
RW="$STAGE/rw.dmg"
trap 'hdiutil detach "/Volumes/$NAME" -force >/dev/null 2>&1 || true; rm -rf "$STAGE"' EXIT

rm -f "$OUT"
# Leave a volume with the same name from an earlier run out of the way.
hdiutil detach "/Volumes/$NAME" -force >/dev/null 2>&1 || true

hdiutil create -size 200m -fs HFS+ -volname "$NAME" -ov "$RW" >/dev/null
hdiutil attach "$RW" -noverify -noautoopen -mountpoint "/Volumes/$NAME" >/dev/null

ditto "$APP" "/Volumes/$NAME/$NAME.app"
ln -s /Applications "/Volumes/$NAME/Applications"
mkdir "/Volumes/$NAME/.background"
cp "$BACKGROUND" "/Volumes/$NAME/.background/background.png"
# The icon of the disk itself.
cp Cutout/AppIcon.icns "/Volumes/$NAME/.VolumeIcon.icns"
SetFile -a C "/Volumes/$NAME" 2>/dev/null || true

# Finder lays the window out. The first time, macOS asks whether Terminal may control Finder.
osascript <<EOF || echo "Couldn't lay the window out (allow Terminal to control Finder). The disk image still works."
tell application "Finder"
    tell disk "$NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 120, 860, 520}
        set opts to the icon view options of container window
        set arrangement of opts to not arranged
        set icon size of opts to 128
        set text size of opts to 13
        set background picture of opts to file ".background:background.png"
        set position of item "$NAME.app" of container window to {170, 200}
        set position of item "Applications" of container window to {490, 200}
        close
        open
        update without registering applications
        delay 2
        close
    end tell
end tell
EOF

sync
hdiutil detach "/Volumes/$NAME" >/dev/null
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$OUT" >/dev/null

if [ -n "$DEVELOPER_ID" ]; then
    codesign --force --timestamp --sign "$DEVELOPER_ID" "$OUT"
fi

if [ -n "$DEVELOPER_ID" ] && [ -n "$NOTARY_PROFILE" ]; then
    echo "Sending to Apple for notarization. This takes a few minutes."
    xcrun notarytool submit "$OUT" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$OUT"
    echo "Notarized."
elif [ -z "$DEVELOPER_ID" ]; then
    echo "Not signed for distribution: on other Macs, the first open needs System Settings > Privacy & Security > Open Anyway."
fi

echo "Put $NAME.dmg on your Desktop."
