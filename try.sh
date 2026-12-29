#!/bin/bash
# Runs a test copy of FreeWheel without touching the installed one. The test copy has its own
# bundle ID, so it has its own Accessibility permission and settings.
set -euo pipefail

cd "$(dirname "$0")"

APP="build/FreeWheel Test.app"
BINARY="$APP/Contents/MacOS/FreeWheel"
ID="com.freewheel.FreeWheel.test"
INSTALLED="/Applications/FreeWheel.app"

# Rebuild only when something changed, because a new build needs the permission granted again.
if [[ ! -x "$BINARY" || -n "$(find ./*.swift Info.plist build.sh -newer "$BINARY")" ]]; then
    APP="$APP" BUNDLE_ID="$ID" APP_NAME="FreeWheel Test" ./build.sh
    tccutil reset Accessibility "$ID" >/dev/null 2>&1 || true
fi
[[ "${1:-}" == "--build-only" ]] && exit 0

# Start from the installed app's settings the first time.
if ! defaults read "$ID" >/dev/null 2>&1; then
    defaults export com.freewheel.FreeWheel - | defaults import "$ID" -
    defaults write "$ID" menuBarIconHidden -bool false
fi

pgrep -xq Glide && echo "Glide is running: quit it, or each swipe will happen twice."

# Two copies would both handle every click and swipe.
restore() {
    pkill -f "$PWD/$BINARY" || true
    if [[ -d "$INSTALLED" ]]; then open "$INSTALLED"; fi
}
pkill -f "$INSTALLED/Contents/MacOS/FreeWheel" || true
trap restore EXIT

echo "Running the test copy. Quit it from its menu bar icon, or press Control-C here."
open -W -n "$APP" --args --settings
