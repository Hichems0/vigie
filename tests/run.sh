#!/bin/bash
# Compiles the engine with the synthetic self-test and runs it.
set -euo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
xcrun swiftc -O -swift-version 5 -module-name VigieTests \
  Sources/Settings.swift Sources/Camera.swift Sources/MotionDetector.swift Sources/ClipRecorder.swift \
  Sources/Media.swift Sources/Power.swift Sources/Messenger.swift Sources/CommandListener.swift Sources/LiveServer.swift \
  tests/main.swift -o "$TMP/selftest"
"$TMP/selftest" "$TMP"
