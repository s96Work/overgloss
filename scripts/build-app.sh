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

helper="$app/Contents/XPCServices/app.overgloss.mac.helper.xpc"
libraries="${OVERGLOSS_DEPS:-.build/deps}"

# The first time takes a few minutes. It needs CMake.
scripts/deps/build-llama.sh
scripts/deps/build-tesseract.sh

# Package.swift looks for the library, and SwiftPM must not remember that it wasn't there.
flags=(-c release --arch arm64 --manifest-cache none)
swift build "${flags[@]}" --product Overgloss
swift build "${flags[@]}" --product OverglossHelper
products="$(swift build "${flags[@]}" --show-bin-path)"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$helper/Contents/MacOS"
cp "$products/Overgloss" "$app/Contents/MacOS/Overgloss"
cp "$products/OverglossHelper" "$helper/Contents/MacOS/OverglossHelper"
cp Resources/Helper-Info.plist "$helper/Contents/Info.plist"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns LICENSE "$app/Contents/Resources/"
# They tell macOS which languages the app speaks. Its texts are in the code.
cp -R Resources/en.lproj Resources/ko.lproj "$app/Contents/Resources/"
printf 'APPL????' > "$app/Contents/PkgInfo"
{
  printf 'llama.cpp and ggml, https://github.com/ggml-org/llama.cpp\n\n'
  cat "$libraries/llama/LICENSE"
  printf '\n\nHy-MT3, the AI models. They are downloaded separately, from https://huggingface.co/tencent\n\n'
  cat Resources/Licences/Apache-2.0.txt
  printf '\n\nTesseract, https://github.com/tesseract-ocr/tesseract, and its language data, which is downloaded separately.\n'
  printf 'Under the Apache licence above.\n'
  printf '\n\nLeptonica, https://github.com/DanBloomberg/leptonica\n\n'
  cat "$libraries/tesseract/LICENSE-leptonica"
} > "$app/Contents/Resources/ThirdParty.txt"
for info in "$app/Contents/Info.plist" "$helper/Contents/Info.plist"; do
  plutil -replace CFBundleShortVersionString -string "$version" "$info"
  plutil -replace CFBundleVersion -string "$build" "$info"
done

# Local symbols hold paths from this Mac.
strip -x "$app/Contents/MacOS/Overgloss" "$helper/Contents/MacOS/OverglossHelper"

# From the inside out: the app's signature covers the helper's.
codesign --force --options runtime --timestamp=none \
  --entitlements Resources/Helper.entitlements --sign "$identity" "$helper"
codesign --force --options runtime --timestamp=none \
  --entitlements Resources/Overgloss.entitlements --sign "$identity" "$app"
codesign --verify --strict --deep --verbose=2 "$app"

scripts/check-network.sh "$app"
echo "Built $app, version $version ($build), signed with: ${identity/#-/ad hoc}"
