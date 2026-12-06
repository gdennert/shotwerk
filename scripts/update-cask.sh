#!/bin/zsh
# Aktualisiert die Homebrew-Cask im Tap gdennert/homebrew-tap auf die aktuelle Release-DMG.
# Nach ./scripts/release.sh und dem GitHub-Release ausführen:
#
#   ./scripts/update-cask.sh
#
# Danach installieren Nutzer mit:  brew trust --cask gdennert/tap/shotwerk && brew install --cask gdennert/tap/shotwerk
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(sed -nE 's/^ *MARKETING_VERSION: *"?([^"]+)"?/\1/p' project.yml | head -1)
SHORT=${VERSION%.0}
DMG="releases/Shotwerk-$SHORT.dmg"
[[ -f "$DMG" ]] || { echo "Fehlt: $DMG – zuerst ./scripts/release.sh"; exit 1; }
SHA=$(shasum -a 256 "$DMG" | cut -d' ' -f1)

TAP=${TAP_DIR:-../homebrew-tap}
[[ -d "$TAP/.git" ]] || git clone git@github.com:gdennert/homebrew-tap.git "$TAP"
git -C "$TAP" pull --quiet 2>/dev/null || true
mkdir -p "$TAP/Casks"

cat > "$TAP/Casks/shotwerk.rb" <<EOF
cask "shotwerk" do
  version "$SHORT"
  sha256 "$SHA"

  url "https://github.com/gdennert/shotwerk/releases/download/v#{version}/Shotwerk-#{version}.dmg"
  name "Shotwerk"
  desc "Screenshot tool modeled on Greenshot"
  homepage "https://github.com/gdennert/shotwerk"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "Shotwerk.app"

  uninstall quit: "com.dennert.shotwerk"

  zap trash: "~/Library/Preferences/com.dennert.shotwerk.plist"
end
EOF

HOMEBREW_DEVELOPER= brew style "$TAP/Casks/shotwerk.rb"
git -C "$TAP" add Casks/shotwerk.rb
if git -C "$TAP" diff --cached --quiet; then
  echo "Cask ist schon aktuell ($SHORT)."
else
  git -C "$TAP" commit --quiet -m "shotwerk $SHORT"
  [[ -n "${NO_PUSH:-}" ]] || git -C "$TAP" push --quiet -u origin main
  [[ -n "${NO_PUSH:-}" ]] && echo "✓ Cask shotwerk $SHORT lokal committet (nicht gepusht)" || echo "✓ Cask shotwerk $SHORT veröffentlicht"
fi
