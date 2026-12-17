#!/bin/bash
# Builds build/Vigie.app (Apple Silicon + Intel) and dist/Vigie.zip.
# Needs only the Xcode Command Line Tools (xcode-select --install), not full Xcode.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${VERSION:-1.0.0}"
BUILD="${BUILD:-$(date +%Y%m%d%H%M)}"
APP="build/Vigie.app"
SDK="$(xcrun --show-sdk-path)"

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist

for arch in arm64 x86_64; do
  echo "Compiling for $arch…"
  xcrun swiftc -O -swift-version 5 -sdk "$SDK" -target "$arch-apple-macos13.0" \
    -module-name Vigie Sources/*.swift -o "build/Vigie-$arch"
done
lipo -create build/Vigie-arm64 build/Vigie-x86_64 -output "$APP/Contents/MacOS/Vigie"
rm build/Vigie-arm64 build/Vigie-x86_64

sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"

# Ad-hoc signature: enough for camera/automation permissions on your own Macs.
xattr -cr "$APP"
codesign --force --sign - --timestamp=none "$APP"

rm -f dist/Vigie.zip
ditto -c -k --keepParent "$APP" dist/Vigie.zip
echo "Built $APP and dist/Vigie.zip (version $VERSION)"
