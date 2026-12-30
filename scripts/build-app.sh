#!/usr/bin/env bash
# Builds build/LightBox.app from the Swift package.
#   scripts/build-app.sh            release build
#   scripts/build-app.sh debug      debug build
# Signing: uses the "LightBox Dev" identity if scripts/create-dev-cert.sh made one (keeps macOS
# permissions across rebuilds), otherwise LIGHTBOX_SIGN_IDENTITY, otherwise an ad-hoc signature.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
APP="build/LightBox.app"
BUNDLE_ID="dev.local.LightBox"

# SwiftUI's macros (e.g. @State) ship with Xcode, not the Command Line Tools. Use Xcode when it is installed
# but not the selected developer directory, without needing `sudo xcode-select`.
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p)" == *CommandLineTools* && -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/LightBox" "$APP/Contents/MacOS/LightBox"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns" # made by scripts/make-icon.swift

IDENTITY="${LIGHTBOX_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]] && security find-identity -p codesigning 2>/dev/null | grep -q '"LightBox Dev"'; then
    IDENTITY="LightBox Dev"
fi
codesign --force --sign "${IDENTITY:--}" --identifier "$BUNDLE_ID" "$APP"

echo "Built $APP (signed with ${IDENTITY:-ad-hoc signature})"
