#!/bin/bash
# Builds build/Vigie.app (Apple Silicon + Intel) and dist/Vigie.zip.
# Needs only the Xcode Command Line Tools (xcode-select --install), not full Xcode.
# Works in a temporary folder: iCloud-synced folders (Documents, Desktop) add file
# attributes during the build that break code signing.
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(pwd)"

VERSION="${VERSION:-1.0.0}"
BUILD="${BUILD:-$(date +%Y%m%d%H%M)}"
SDK="$(xcrun --show-sdk-path)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/Vigie.app"

cp -R Sources Resources "$WORK/"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for arch in arm64 x86_64; do
  echo "Compiling for $arch…"
  xcrun swiftc -O -swift-version 5 -sdk "$SDK" -target "$arch-apple-macos13.0" \
    -module-name Vigie "$WORK"/Sources/*.swift -o "$WORK/Vigie-$arch"
done
lipo -create "$WORK/Vigie-arm64" "$WORK/Vigie-x86_64" -output "$APP/Contents/MacOS/Vigie"

sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" "$WORK/Resources/Info.plist" > "$APP/Contents/Info.plist"
cp "$WORK/Resources/AppIcon.icns" "$APP/Contents/Resources/"

# Ad-hoc signature: enough for camera/automation permissions on your own Macs.
xattr -cr "$APP"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"

ditto -c -k --keepParent "$APP" "$WORK/Vigie.zip"
mkdir -p "$ROOT/dist" "$ROOT/build"
cp "$WORK/Vigie.zip" "$ROOT/dist/Vigie.zip"
rm -rf "$ROOT/build/Vigie.app"
ditto "$APP" "$ROOT/build/Vigie.app"
echo "Built build/Vigie.app and dist/Vigie.zip (version $VERSION)"
