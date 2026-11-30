#!/bin/bash
# Собирает приложение, ставит в /Applications и запускает.
# Разрешения macOS привязаны к копии в /Applications, поэтому запускать только её.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="TimeTracker"
BUNDLE_ID="app.timetracker.mac"

xcodegen generate
xcodebuild -project "$APP_NAME.xcodeproj" -scheme "$APP_NAME" -configuration Release -derivedDataPath build build

osascript -e "quit app id \"$BUNDLE_ID\"" 2>/dev/null || true
for _ in 1 2 3 4 5; do
  pgrep -x "$APP_NAME" >/dev/null || break
  sleep 1
done

rm -rf "/Applications/$APP_NAME.app"
ditto "build/Build/Products/Release/$APP_NAME.app" "/Applications/$APP_NAME.app"
open "/Applications/$APP_NAME.app"
