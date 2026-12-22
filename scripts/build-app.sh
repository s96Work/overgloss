#!/bin/bash
# Builds dist/Overgloss.app. macOS only.
#
#   scripts/build-app.sh                                   signed ad hoc
#   OVERGLOSS_IDENTITY="Overgloss Signing" scripts/build-app.sh   signed with a certificate
#
# With an ad-hoc signature macOS forgets the Screen Recording permission after every build.
# scripts/make-signing-cert.sh makes a certificate that avoids this.
set -euo pipefail
cd "$(dirname "$0")/.."

[ "$(uname)" = Darwin ] || { echo "This needs macOS." >&2; exit 1; }

identity="${OVERGLOSS_IDENTITY:--}"
version="$(tr -d '[:space:]' < VERSION)"
build="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
app="dist/Overgloss.app"

swift build -c release --arch arm64 --product Overgloss
binary="$(swift build -c release --arch arm64 --show-bin-path)/Overgloss"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/Overgloss"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns LICENSE "$app/Contents/Resources/"
printf 'APPL????' > "$app/Contents/PkgInfo"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$build" "$app/Contents/Info.plist"

# Local symbols hold paths from this Mac.
strip -x "$app/Contents/MacOS/Overgloss"

codesign --force --options runtime --timestamp=none \
  --entitlements Resources/Overgloss.entitlements --sign "$identity" "$app"
codesign --verify --strict --verbose=2 "$app"

scripts/check-network.sh "$app"
echo "Built $app, version $version ($build), signed with: ${identity/#-/ad hoc}"
