#!/bin/sh
# Builds every add-on in Addons/ into build/addons: a signed <Name>.cutoutaddon bundle, a zip of it
# and an index.json listing them, which is what Cutout's Add-ons page reads.
#
#   sh addons.sh                      # build them
#   ADDON_URL_BASE=file:///some/dir   # where the zips will be served from (default: the GitHub releases)
#
# An add-on is a folder with its Swift files, an Info.plist, and optionally a shared.txt that lists
# files of the app (one per line) it is built with. Cutout/Addons/AddonAPI.swift is always included.
set -e
cd "$(dirname "$0")"

OUT=build/addons
URL_BASE=${ADDON_URL_BASE:-https://github.com/FrancescoMaca/cutout-addons/releases/download}
rm -rf "$OUT"
mkdir -p "$OUT"

find_identity() {
    security find-identity $2 -p codesigning 2>/dev/null |
        awk -v name="\"$1" 'index($0, name) { print $2; exit }'
}
if [ -z "${IDENTITY+x}" ]; then
    IDENTITY=$(find_identity "Cutout Dev")
    [ -n "$IDENTITY" ] || IDENTITY=$(find_identity "Developer ID Application" -v)
    [ -n "$IDENTITY" ] || IDENTITY=$(find_identity "Apple Development" -v)
fi

ENTRIES=""
for DIR in Addons/*/; do
    DIR=${DIR%/}
    [ -f "$DIR/Info.plist" ] || continue
    NAME=$(basename "$DIR")
    BUNDLE="$OUT/$NAME.cutoutaddon"
    mkdir -p "$BUNDLE/Contents/MacOS"
    cp "$DIR/Info.plist" "$BUNDLE/Contents/Info.plist"

    SHARED=""
    [ -f "$DIR/shared.txt" ] && SHARED=$(cat "$DIR/shared.txt")
    # shellcheck disable=SC2086
    if ! xcrun swiftc -emit-library -module-name "$NAME" -parse-as-library -default-isolation MainActor \
            -suppress-warnings -O -target "$(uname -m)-apple-macos14.6" -Xlinker -bundle \
            -o "$BUNDLE/Contents/MacOS/$NAME" \
            Cutout/Addons/AddonAPI.swift $SHARED $(find "$DIR" -name '*.swift' -not -path '*/Helper/*'); then
        echo "Building the $NAME add-on failed."
        exit 1
    fi
    # Anything the add-on carries besides its code, such as a helper program, is made first.
    [ -f "$DIR/extra.sh" ] && sh "$DIR/extra.sh" "$BUNDLE" "$IDENTITY"
    codesign --force --sign "${IDENTITY:--}" "$BUNDLE"

    PLIST="$BUNDLE/Contents/Info.plist"
    ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$PLIST")
    VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")
    SUMMARY=$(/usr/libexec/PlistBuddy -c "Print :CutoutAddonSummary" "$PLIST")
    SYMBOL=$(/usr/libexec/PlistBuddy -c "Print :CutoutAddonSymbol" "$PLIST")
    API=$(/usr/libexec/PlistBuddy -c "Print :CutoutAddonAPIVersion" "$PLIST")
    MINAPP=$(/usr/libexec/PlistBuddy -c "Print :CutoutAddonMinAppVersion" "$PLIST" 2>/dev/null || echo 0.3.1)
    BETA=$(/usr/libexec/PlistBuddy -c "Print :CutoutAddonBeta" "$PLIST" 2>/dev/null || echo false)
    GROUP=$(/usr/libexec/PlistBuddy -c "Print :CutoutAddonGroup" "$PLIST" 2>/dev/null || echo "")

    ZIP="$OUT/$NAME-$VERSION.zip"
    ditto -c -k --keepParent "$BUNDLE" "$ZIP"
    SHA=$(shasum -a 256 "$ZIP" | awk '{print $1}')
    ENTRIES="$ENTRIES$(python3 - "$ID" "$NAME" "$VERSION" "$SUMMARY" "$SYMBOL" "$API" "$MINAPP" "$BETA" "$GROUP" "$URL_BASE/$(echo "$NAME" | tr '[:upper:]' '[:lower:]')-$VERSION/$NAME-$VERSION.zip" "$SHA" <<'PY'
import json, sys
i, n, v, s, y, a, m, b, g, u, h = sys.argv[1:]
print(json.dumps({"id": i, "name": n, "version": v, "summary": s, "symbol": y, "apiVersion": int(a),
                  "minAppVersion": m, "url": u, "sha256": h, **({"beta": True} if b == "true" else {}), **({"group": g} if g else {})}) + "\x1e", end="")
PY
)"
    echo "Built $NAME $VERSION"
done

python3 - "$ENTRIES" > "$OUT/index.json" <<'PY'
import json, sys
print(json.dumps({"addons": [json.loads(e) for e in sys.argv[1].split("\x1e") if e.strip()]}, indent=2, ensure_ascii=False))
PY
echo "Wrote $OUT/index.json"
