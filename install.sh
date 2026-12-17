#!/bin/bash
# Installs (or updates) Vigie from the latest GitHub release and opens it.
#   curl -fsSL https://raw.githubusercontent.com/Hichems0/vigie/main/install.sh | bash
set -euo pipefail

URL="https://github.com/Hichems0/vigie/releases/latest/download/Vigie.zip"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading Vigie…"
curl -fsSL "$URL" -o "$TMP/Vigie.zip"
ditto -x -k "$TMP/Vigie.zip" "$TMP"

# Close an older copy before replacing it (watching resumes on its own after reopening).
if pgrep -x Vigie >/dev/null; then
  pkill -x Vigie || true
  sleep 2
fi

DEST="/Applications"
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
rm -rf "$DEST/Vigie.app"
ditto "$TMP/Vigie.app" "$DEST/Vigie.app"
xattr -dr com.apple.quarantine "$DEST/Vigie.app" 2>/dev/null || true

open "$DEST/Vigie.app"
echo
echo "Vigie is installed in $DEST and open."
echo "Follow the setup window (3 steps). You can close Terminal."
