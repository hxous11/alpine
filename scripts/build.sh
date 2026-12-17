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

echo "→ Packaging DMG with custom window"
WORK="$(mktemp -d)"
STAGE="$WORK/stage"; mkdir -p "$STAGE/.background"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
swift scripts/make-dmg-background.swift "$WORK" "$VERSION"
tiffutil -cathidpicheck "$WORK/background.png" "$WORK/background@2x.png" -out "$STAGE/.background/background.tiff" >/dev/null 2>&1

VOL="Alpine $VERSION"
RW="$WORK/rw.dmg"
hdiutil create -volname "$VOL" -srcfolder "$STAGE" -ov -format UDRW -fs HFS+ "$RW" >/dev/null
DEV="$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | grep -E '^/dev/' | head -1 | awk '{print $1}')"
MNT="/Volumes/$VOL"
sleep 1
cp "$APP/Contents/Resources/AppIcon.icns" "$MNT/.VolumeIcon.icns"
SetFile -a C "$MNT" 2>/dev/null || true   # show the Alpine icon on the mounted disk

# Lay out the Finder window: background, icon size and positions.
osascript <<OSA
tell application "Finder"
  tell disk "$VOL"
    open
    set w to container window
    set current view of w to icon view
    set toolbar visible of w to false
    set statusbar visible of w to false
    set the bounds of w to {200, 120, 860, 548}
    set o to icon view options of w
    set arrangement of o to not arranged
    set icon size of o to 100
    set text size of o to 13
    set background picture of o to file ".background:background.tiff"
    set position of item "Alpine.app" of w to {170, 168}
    set position of item "Applications" of w to {490, 168}
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA
chmod -Rf go-w "$MNT" || true
sync
hdiutil detach "$DEV" -quiet || hdiutil detach "$DEV" -force -quiet
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -ov -o "$DIST/Alpine-$VERSION.dmg" >/dev/null
rm -rf "${WORK:?}"

echo "✓ $APP"
echo "✓ $DIST/Alpine-$VERSION.dmg ($(du -h "$DIST/Alpine-$VERSION.dmg" | cut -f1))"
