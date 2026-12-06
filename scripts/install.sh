#!/bin/zsh
# Baut Shotwerk (Release), installiert es nach /Applications und startet es.
# Die Bildschirmaufnahme-Berechtigung hängt an der Signatur – deshalb immer
# dieselbe App unter /Applications ersetzen statt Kopien zu verteilen.
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate --quiet
BUILD_NUMBER=$(date +%Y%m%d%H%M)

LOG=build/xcodebuild.log
mkdir -p build
if ! xcodebuild -project Shotwerk.xcodeproj -scheme Shotwerk -configuration Release \
  -derivedDataPath build -allowProvisioningUpdates \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" build > "$LOG" 2>&1; then
  grep -E "error:" "$LOG" | sort -u
  echo "Build fehlgeschlagen – nichts installiert (Details: $LOG)"
  exit 1
fi
grep -E "warning: .*Shotwerk" "$LOG" | sort -u || true
echo "** BUILD SUCCEEDED **"

APP=build/Build/Products/Release/Shotwerk.app

pkill -x Shotwerk 2>/dev/null || true
sleep 1
rm -rf /Applications/Shotwerk.app
cp -R "$APP" /Applications/
open /Applications/Shotwerk.app
echo "Installiert: Build $BUILD_NUMBER"
