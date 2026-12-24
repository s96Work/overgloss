#!/bin/bash
# Packs dist/Overgloss.app into dist/Overgloss-<version>.dmg, with a link to the Applications folder, and writes the
# SHA-256 checksum beside it. Run scripts/build-app.sh first. macOS only, and nothing but macOS's own tools.
#
#   scripts/make-dmg.sh
#   OVERGLOSS_IDENTITY="Overgloss Signing" scripts/make-dmg.sh   signs the disk image too
set -euo pipefail
cd "$(dirname "$0")/.."

[ "$(uname)" = Darwin ] || { echo "This needs macOS." >&2; exit 1; }

identity="${OVERGLOSS_IDENTITY:--}"
version="$(tr -d '[:space:]' < VERSION)"
app="dist/Overgloss.app"
name="Overgloss-$version.dmg"

[ -d "$app" ] || { echo "There is no $app. Run scripts/build-app.sh first." >&2; exit 1; }
built="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
[ "$built" = "$version" ] || { echo "$app is version $built, but VERSION says $version. Build it again." >&2; exit 1; }
codesign --verify --strict --deep "$app"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/content"
# ditto keeps the signature and the rights of the files as they are.
ditto "$app" "$work/content/Overgloss.app"
ln -s /Applications "$work/content/Applications"

# hdiutil sometimes says "Resource busy" while macOS still looks at the new files.
for try in 1 2 3 4 5; do
  rm -f "$work/$name"
  if hdiutil create -quiet -volname "Overgloss $version" -srcfolder "$work/content" -fs APFS -format ULMO "$work/$name"; then
    break
  fi
  [ "$try" -lt 5 ] || { echo "hdiutil could not make the disk image." >&2; exit 1; }
  sleep $((try * 3))
done
[ "$identity" = "-" ] || codesign --force --timestamp=none --sign "$identity" "$work/$name"
hdiutil verify -quiet "$work/$name"

rm -f "dist/$name" "dist/$name.sha256"
mv "$work/$name" "dist/$name"
(cd dist && shasum -a 256 "$name" > "$name.sha256")
echo "Made dist/$name, $(du -h "dist/$name" | cut -f1 | tr -d ' ')"
cat "dist/$name.sha256"
