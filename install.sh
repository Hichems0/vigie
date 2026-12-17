#!/bin/bash
# Sets up the home Mac in one go:
#   1. installs (or updates) Vigie
#   2. installs Tailscale, so your phone and MacBook can reach this Mac from anywhere
#   3. if you agree, turns on Screen Sharing and Remote Login (SSH)
#
#   curl -fsSL https://raw.githubusercontent.com/Hichems0/vigie/main/install.sh | bash
set -euo pipefail

BOLD="$(tput bold 2>/dev/null || true)"
RESET="$(tput sgr0 2>/dev/null || true)"
step() { echo; echo "${BOLD}$1${RESET}"; }
# Yes by default. Reads the keyboard even when the script itself comes from curl.
ask() {
  local answer=""
  if [ -r /dev/tty ]; then read -r -p "$1 [Y/n] " answer < /dev/tty || true; fi
  [[ -z "$answer" || "$answer" =~ ^[YyOo] ]]
}

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# ---------------------------------------------------------------- Vigie
step "1/3  Vigie"
echo "Downloading…"
curl -fsSL "https://github.com/Hichems0/vigie/releases/latest/download/Vigie.zip" -o "$TMP/Vigie.zip"
ditto -x -k "$TMP/Vigie.zip" "$TMP"
if pgrep -x Vigie >/dev/null; then
  pkill -x Vigie || true   # watching resumes on its own after reopening
  sleep 2
fi
DEST="/Applications"
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
rm -rf "$DEST/Vigie.app"
ditto "$TMP/Vigie.app" "$DEST/Vigie.app"
xattr -dr com.apple.quarantine "$DEST/Vigie.app" 2>/dev/null || true
echo "Installed in $DEST."

# ---------------------------------------------------------------- Tailscale
step "2/3  Tailscale (private link between your devices, free)"
if [ -d /Applications/Tailscale.app ] || command -v tailscale >/dev/null 2>&1 || pgrep -x tailscaled >/dev/null; then
  echo "Already installed, nothing to do."
else
  echo "Downloading from tailscale.com…"
  curl -fsSL "https://pkgs.tailscale.com/stable/Tailscale-latest-macos.pkg" -o "$TMP/Tailscale.pkg"
  if pkgutil --check-signature "$TMP/Tailscale.pkg" | grep -q "Developer ID Installer: Tailscale Inc."; then
    echo "Installing. macOS asks for this Mac's password (nothing shows while you type, that is normal)."
    sudo installer -pkg "$TMP/Tailscale.pkg" -target / >/dev/null && echo "Installed." \
      || echo "Tailscale could not be installed. Get it later from https://tailscale.com/download/mac"
  else
    echo "The download is not signed by Tailscale, so it was not installed. Get it from https://tailscale.com/download/mac"
  fi
fi

# ---------------------------------------------------------------- Remote control
step "3/3  Control this Mac from your MacBook"
echo "Turns on Screen Sharing (see and use the screen) and Remote Login (SSH)."
echo "Both ask for this Mac's user name and password, and you reach them through Tailscale."
if ask "Turn them on?"; then
  sudo launchctl enable system/com.apple.screensharing
  sudo launchctl bootstrap system /System/Library/LaunchDaemons/com.apple.screensharing.plist 2>/dev/null || true
  sudo launchctl enable system/com.openssh.sshd
  sudo launchctl bootstrap system /System/Library/LaunchDaemons/ssh.plist 2>/dev/null || true
  echo "Screen Sharing and Remote Login are on."
else
  echo "Skipped."
fi

[ -d /Applications/Tailscale.app ] && open -a /Applications/Tailscale.app
open "$DEST/Vigie.app"

echo
echo "${BOLD}Almost done:${RESET}"
echo "  1. Tailscale: click its icon in the menu bar (top right of the screen) and log in"
echo "     (if it was already set up, just check it says Connected)."
echo "     If macOS asks to allow a VPN configuration or a system extension, allow it."
echo "  2. iPhone: install Tailscale from the App Store and log in with the same account."
echo "  3. Follow the Vigie window. You can close Terminal."
