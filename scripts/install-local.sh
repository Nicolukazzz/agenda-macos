#!/bin/zsh
# Build Agenda in Release and install it as /Applications/Agenda.app.
# Ad-hoc signed and without hardened runtime: this is a personal, local-only app.
# Built only for this Mac's processor and stripped of symbols, so the installed app stays small.
set -euo pipefail
cd "$(dirname "$0")/.."

(cd AgendaCore && swift test 2>&1 | tail -1)

PRODUCT="build/Build/Products/Release/Agenda.app"
xcodebuild -project Planificador.xcodeproj -scheme Planificador -configuration Release \
  -derivedDataPath build CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" \
  ENABLE_HARDENED_RUNTIME=NO ONLY_ACTIVE_ARCH=YES DEPLOYMENT_POSTPROCESSING=YES build | grep -E "error:|BUILD (SUCCEEDED|FAILED)"

[[ -d "$PRODUCT" ]] || { echo "Build product not found: $PRODUCT"; exit 1; }

osascript -e 'tell application id "com.nicolas.agenda" to quit' 2>/dev/null || true
# Wait for it to really exit; otherwise `open` below just re-activates the old process.
for _ in {1..20}; do pgrep -qf "/Applications/Agenda.app/Contents/MacOS/Agenda" || break; sleep 0.5; done
# A sheet or dialog can veto the quit ("User canceled"); then stop it, or the old build keeps running.
pkill -f "/Applications/Agenda.app/Contents/MacOS/Agenda" 2>/dev/null && sleep 1 || true
rm -rf "/Applications/Agenda.app"
ditto "$PRODUCT" "/Applications/Agenda.app"
rm -rf "$(dirname "$PRODUCT")"   # no leftover copies of the app or its widget
open "/Applications/Agenda.app"
echo "Installed /Applications/Agenda.app"
