#!/bin/sh
# Builds Cutout.app into ./build. Pass "run" to launch it afterwards, or "share" to put
# a zipped copy on the Desktop to send to someone.
set -e
cd "$(dirname "$0")"

if ! xcodebuild -version >/dev/null 2>&1; then
    echo "Full Xcode is required. If it is installed, run:"
    echo "  sudo xcode-select -s /Applications/Xcode.app"
    exit 1
fi

mkdir -p build

# The password vault's tests. Nothing gets built if any of them fails.
if ! xcrun swiftc -O -target "$(uname -m)-apple-macos14.6" -o build/vault-tests \
        Addons/Passwords/Core/*.swift Tests/VaultTests/main.swift > build/tests.log 2>&1; then
    cat build/tests.log
    echo "Building the vault tests failed. Full log: build/tests.log"
    exit 1
fi
if ! build/vault-tests >> build/tests.log 2>&1; then
    cat build/tests.log
    echo "The vault tests failed, so Cutout wasn't built. Full log: build/tests.log"
    exit 1
fi
tail -n 1 build/tests.log

# WebP: macOS can read it but not write it, so a small library built from libwebp does the writing.
# Without libwebp (brew install webp) Cutout is built without it and says so when asked for WebP.
WEBP_LIB=build/CutoutWebP.dylib
WEBP_DIR=$(brew --prefix webp 2>/dev/null || echo /opt/homebrew/opt/webp)
rm -f "$WEBP_LIB"
if [ -f "$WEBP_DIR/lib/libwebp.a" ] && [ -f "$WEBP_DIR/lib/libsharpyuv.a" ]; then
    xcrun clang -dynamiclib -O2 -target "$(uname -m)-apple-macos14.6" -I"$WEBP_DIR/include" \
        -o "$WEBP_LIB" WebP/cutout_webp.c "$WEBP_DIR/lib/libwebp.a" "$WEBP_DIR/lib/libsharpyuv.a" 2>/dev/null \
        || rm -f "$WEBP_LIB"
fi
[ -f "$WEBP_LIB" ] || echo "Note: libwebp wasn't found, so this build can't write WebP files (brew install webp)."

# The file tools' tests: conversions, media, documents and folders, on files they make themselves.
if ! xcrun swiftc -O -suppress-warnings -target "$(uname -m)-apple-macos14.6" -o build/filetools-tests \
        Cutout/Features/FileTools/Core/*.swift Tests/FileToolsTests/main.swift > build/filetools-tests.log 2>&1; then
    cat build/filetools-tests.log
    echo "Building the file tools' tests failed. Full log: build/filetools-tests.log"
    exit 1
fi
if ! CUTOUT_WEBP_LIB="$PWD/$WEBP_LIB" build/filetools-tests >> build/filetools-tests.log 2>&1; then
    cat build/filetools-tests.log
    echo "The file tools' tests failed, so Cutout wasn't built. Full log: build/filetools-tests.log"
    exit 1
fi
tail -n 1 build/filetools-tests.log

# The search's tests: prefixes, ranking, the apps on this Mac and the App Store's answers.
if ! xcrun swiftc -O -suppress-warnings -target "$(uname -m)-apple-macos14.6" -o build/spotlight-tests \
        Addons/Spotlight/Core/*.swift Tests/SpotlightTests/main.swift > build/spotlight-tests.log 2>&1 \
        || ! build/spotlight-tests >> build/spotlight-tests.log 2>&1; then
    cat build/spotlight-tests.log
    echo "The search's tests failed, so Cutout wasn't built. Full log: build/spotlight-tests.log"
    exit 1
fi
tail -n 1 build/spotlight-tests.log

# The audio add-on's DSP: filters, dynamics, loudness and the effects, on signals made in the test.
if ! xcrun swiftc -O -suppress-warnings -default-isolation MainActor -target "$(uname -m)-apple-macos14.6" -o build/audio-tests \
        Addons/AudioMixer/Core/*.swift Tests/AudioTests/main.swift > build/audio-tests.log 2>&1 \
        || ! build/audio-tests >> build/audio-tests.log 2>&1; then
    cat build/audio-tests.log
    echo "The audio tests failed, so Cutout wasn't built. Full log: build/audio-tests.log"
    exit 1
fi
tail -n 1 build/audio-tests.log

# The virtual-device driver, loaded into a pretend audio server and played a loopback.
DRV=build/driver-test/CutoutAudio.driver
rm -rf build/driver-test && mkdir -p $DRV/Contents/MacOS
cp Addons/AudioMixer/Driver/Info.plist $DRV/Contents/
if ! xcrun clang -bundle -O2 -mmacosx-version-min=14.6 -framework CoreAudio -framework CoreFoundation \
        -o $DRV/Contents/MacOS/CutoutAudio Addons/AudioMixer/Driver/CutoutAudio.c > build/driver-tests.log 2>&1 \
        || ! xcrun clang -o build/driver-test/host Tests/DriverTests/host.c -framework CoreAudio -framework CoreFoundation >> build/driver-tests.log 2>&1 \
        || ! build/driver-test/host $DRV/Contents/MacOS/CutoutAudio >> build/driver-tests.log 2>&1; then
    cat build/driver-tests.log
    echo "The audio driver's tests failed, so Cutout wasn't built. Full log: build/driver-tests.log"
    exit 1
fi
tail -n 1 build/driver-tests.log

if ! xcodebuild -project Cutout.xcodeproj -scheme Cutout -configuration Release \
        -derivedDataPath build/DerivedData build > build/build.log 2>&1; then
    echo "Build failed. Errors:"
    grep -E "error:|BUILD FAILED" build/build.log | sort -u
    echo "Full log: build/build.log"
    exit 1
fi

rm -rf build/Cutout.app
cp -R build/DerivedData/Build/Products/Release/Cutout.app build/Cutout.app

# Sees the players macOS doesn't call current (see PlayerWatch.m). Xcode doesn't build it either.
WATCH=build/Cutout.app/Contents/Resources/PlayerWatch.dylib
if ! xcrun clang -dynamiclib -fobjc-arc -O2 -target "$(uname -m)-apple-macos14.6" \
        -framework Foundation -framework AppKit -o "$WATCH" PlayerWatch/PlayerWatch.m; then
    echo "Building the player watcher failed."
    exit 1
fi
cp PlayerWatch/players.pl build/Cutout.app/Contents/Resources/players.pl

if [ -f "$WEBP_LIB" ]; then
    cp "$WEBP_LIB" build/Cutout.app/Contents/Resources/CutoutWebP.dylib
fi

# macOS ties permissions such as Accessibility to the app's signature. The default "run locally"
# signature changes with every build, so sign with a certificate that stays the same if there is one.
find_identity() {
    security find-identity $2 -p codesigning 2>/dev/null |
        awk -v name="\"$1" 'index($0, name) { print $2; exit }'
}
IDENTITY=$(find_identity "Cutout Dev")
# The Developer ID one, if it's here, makes a local build count as the same app as the released
# one, so that a permission given to either carries over to the other.
[ -n "$IDENTITY" ] || IDENTITY=$(find_identity "Developer ID Application" -v)
[ -n "$IDENTITY" ] || IDENTITY=$(find_identity "Apple Development" -v)

# Adding the helper means signing again, even without a certificate ("-" is the local signature).
codesign --force --sign "${IDENTITY:--}" "$WATCH"
[ -f build/Cutout.app/Contents/Resources/CutoutWebP.dylib ] \
    && codesign --force --sign "${IDENTITY:--}" build/Cutout.app/Contents/Resources/CutoutWebP.dylib
codesign --force --sign "${IDENTITY:--}" build/Cutout.app/Contents/Frameworks/MediaRemoteAdapter.framework
# The hardened runtime stops other programs attaching a debugger to Cutout or injecting code
# into it, which protects the password vault while it's unlocked.
codesign --force --options runtime --sign "${IDENTITY:--}" --entitlements Cutout/Cutout.entitlements build/Cutout.app

if [ -n "$IDENTITY" ]; then
    echo "Signed with a fixed certificate, so permissions carry over between builds."
else
    echo "Note: no signing certificate found, so macOS may forget permissions after each build."
    echo "See \"Keeping permissions between builds\" in README.md."
fi

# The add-ons are built apart from the app and installed from Settings > Add-ons, so the app has
# none of them inside. They're signed with the same certificate, which Cutout requires.
IDENTITY="$IDENTITY" sh addons.sh

echo "Built build/Cutout.app"

if [ "$1" = "share" ]; then
    # ditto keeps the links and permissions inside the app intact, so its signature survives.
    rm -f "$HOME/Desktop/Cutout.zip"
    ditto -c -k --keepParent build/Cutout.app "$HOME/Desktop/Cutout.zip"
    echo "Put Cutout.zip on your Desktop."
fi

if [ "$1" = "run" ]; then
    # Quit a running copy first, otherwise the old build stays on screen.
    pkill -x Cutout && sleep 1 || true
    open build/Cutout.app
fi
