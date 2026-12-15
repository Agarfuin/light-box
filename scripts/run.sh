#!/usr/bin/env bash
# Builds the app, quits a running copy, and opens the new build.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build-app.sh "${1:-debug}"
osascript -e 'tell application id "dev.local.LightBox" to quit' >/dev/null 2>&1 || true
sleep 0.5
open build/LightBox.app
