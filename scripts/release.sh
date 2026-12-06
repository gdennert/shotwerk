#!/bin/zsh
# Baut eine verteilbare Shotwerk-Version als DMG:
#   Release-Build → mit Developer ID signiert → DMG (App, Programme-Link, Handbuch) → notarisiert und „gestapelt“.
#
#   ./scripts/release.sh            # Version aus project.yml, z. B. 1.0.0 → Shotwerk-1.0.dmg
#
# Notarisierung braucht einmalig ein Zugangsprofil im Schlüsselbund (App-spezifisches Passwort
# von appleid.apple.com). Standard ist das Profil von Kadrumo:
#   xcrun notarytool store-credentials kadrumo-notary --apple-id <Apple-ID> --team-id C2389YN677
set -euo pipefail
cd "$(dirname "$0")/.."

NOTARY_PROFILE=${NOTARY_PROFILE:-kadrumo-notary}
TEAM=C2389YN677
VERSION=$(sed -nE 's/^ *MARKETING_VERSION: *"?([^"]+)"?/\1/p' project.yml | head -1)
SHORT=${VERSION%.0}                       # 1.0.0 → 1.0, 1.2.1 bleibt
BUILD_NUMBER=$(date +%Y%m%d%H%M)
NAME="Shotwerk-$SHORT"

OUT=build/release
rm -rf "$OUT"
mkdir -p "$OUT"
LOG="$OUT/xcodebuild.log"

xcodegen generate --quiet

echo "▸ Handbuch bauen …"
python3 docs/manual/build.py

echo "▸ Archiv bauen ($VERSION, Build $BUILD_NUMBER) …"
if ! xcodebuild -project Shotwerk.xcodeproj -scheme Shotwerk -configuration Release \
  -archivePath "$OUT/Shotwerk.xcarchive" -allowProvisioningUpdates \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" archive > "$LOG" 2>&1; then
  grep -E "error:" "$LOG" | sort -u
  echo "Archiv fehlgeschlagen (Details: $LOG)"; exit 1
fi

echo "▸ Mit Developer ID exportieren …"
cat > "$OUT/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
</dict></plist>
EOF
if ! xcodebuild -exportArchive -archivePath "$OUT/Shotwerk.xcarchive" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" -exportPath "$OUT/export" \
  -allowProvisioningUpdates >> "$LOG" 2>&1; then
  grep -E "error" "$LOG" | sort -u | tail -20
  echo "Export fehlgeschlagen (Details: $LOG)"; exit 1
fi
APP="$OUT/export/Shotwerk.app"
codesign --verify --deep --strict "$APP"

echo "▸ DMG erstellen …"
STAGE="$OUT/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp docs/Shotwerk-Manual.pdf "$STAGE/Shotwerk-Manual.pdf"
DMG="$OUT/$NAME.dmg"
hdiutil create -volname "Shotwerk $SHORT" -srcfolder "$STAGE" -fs HFS+ \
  -format UDZO -imagekey zlib-level=9 -ov "$DMG" > /dev/null
codesign --sign "Developer ID Application" --timestamp "$DMG"

if xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" > /dev/null 2>&1; then
  echo "▸ Notarisieren (dauert meist 1–5 Minuten) …"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature -v "$DMG"
else
  echo "⚠︎ Kein Notarisierungs-Profil „$NOTARY_PROFILE“ – DMG ist signiert, aber NICHT notarisiert."
  echo "  Auf anderen Macs blockiert Gatekeeper die App dann. Profil anlegen (siehe oben) und erneut bauen."
  exit 1
fi

mkdir -p releases
cp "$DMG" "releases/$NAME.dmg"
echo "✓ releases/$NAME.dmg"
