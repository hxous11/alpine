#!/bin/zsh
# Builds a universal Alpine.app and a drag-to-install DMG in dist/.
# Usage: scripts/build.sh [version]
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || echo 0.1.0)}"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
DIST="dist"
APP="$DIST/Alpine.app"

echo "→ Building Alpine $VERSION ($BUILD), universal release"
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Alpine"

rm -rf "$DIST" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Alpine"
strip -x "$APP/Contents/MacOS/Alpine"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"

echo "→ Rendering icon"
ICON_TMP="$(mktemp -d)"; ICONSET="$ICON_TMP/AppIcon.iconset"; mkdir -p "$ICONSET"
swift scripts/make-icon.swift "$ICONSET/icon_512x512@2x.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2)); sips -z $d $d "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "${ICON_TMP:?}"

echo "→ Ad-hoc signing (not notarized)"
xattr -cr "$APP"
codesign --force --deep --sign - "$APP"

echo "→ Packaging DMG"
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Alpine $VERSION" -srcfolder "$STAGE" -ov -format UDZO -fs HFS+ "$DIST/Alpine-$VERSION.dmg" >/dev/null
rm -rf "$STAGE"

echo "✓ $APP"
echo "✓ $DIST/Alpine-$VERSION.dmg ($(du -h "$DIST/Alpine-$VERSION.dmg" | cut -f1))"
