#!/bin/bash
# Opens a finished disk image and checks the app inside it, the way a user gets it. macOS only.
#
#   scripts/check-dmg.sh dist/Overgloss-0.9.0.dmg
set -euo pipefail
image="$(cd "$(dirname "${1:?the disk image}")" && pwd)/$(basename "$1")"
cd "$(dirname "$0")/.."
version="$(tr -d '[:space:]' < VERSION)"
failed=0
wrong() { echo "WRONG $*" >&2; failed=1; }
fine() { echo "fine: $*"; }

work="$(mktemp -d)"
mount="$work/mount"
mkdir "$mount"
cleanup() { hdiutil detach -quiet "$mount" 2>/dev/null || hdiutil detach -quiet -force "$mount" 2>/dev/null || true; rm -rf "$work"; }
trap cleanup EXIT

if (cd "$(dirname "$image")" && shasum -a 256 -c "$(basename "$image").sha256"); then fine "checksum"; else wrong "the checksum"; fi
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mount" "$image"

if [ "$(readlink "$mount/Applications")" = /Applications ]; then fine "link to Applications"; else wrong "no link to Applications"; fi
others="$(find "$mount" -mindepth 1 -maxdepth 1 ! -name Overgloss.app ! -name Applications ! -name '.*')"
[ -z "$others" ] || wrong "something else is in the image: $others"

# The copy that a user would have.
ditto "$mount/Overgloss.app" "$work/Overgloss.app"
app="$work/Overgloss.app"
helper="$app/Contents/XPCServices/app.overgloss.mac.helper.xpc"

if codesign --verify --strict --deep --verbose=2 "$app"; then fine "signature"; else wrong "the signature doesn't verify"; fi
for part in "$app" "$helper"; do
  name="$(basename "$part")"
  signed="$(codesign -d --verbose=2 "$part" 2>&1)"
  if grep -qE 'flags=0x[0-9a-f]+\([^)]*runtime' <<< "$signed"; then fine "$name has the hardened runtime"; else wrong "$name has no hardened runtime"; fi
  number="$(plutil -extract CFBundleShortVersionString raw "$part/Contents/Info.plist")"
  if [ "$number" = "$version" ]; then fine "$name is version $number"; else wrong "$name is version $number, not $version"; fi
  [ "$(plutil -extract LSMinimumSystemVersion raw "$part/Contents/Info.plist")" = 26.0 ] || wrong "$name has another minimum macOS"
done
echo "build $(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist"), $(codesign -d --verbose=2 "$app" 2>&1 | grep -E '^(Signature|Authority)' | head -1)"

# Exactly these rights, no more and no less.
rights() { codesign -d --entitlements - --xml "$1" 2>/dev/null | plutil -convert json -o - - | tr -d '{}' | tr ',' '\n' | sort | tr '\n' ' '; }
expected='"com.apple.security.app-sandbox":true "com.apple.security.files.user-selected.read-write":true "com.apple.security.network.client":true '
if [ "$(rights "$app")" = "$expected" ]; then fine "the app's rights"; else wrong "the app's rights are: $(rights "$app")"; fi
if [ "$(rights "$helper")" = '"com.apple.security.app-sandbox":true ' ]; then
  fine "the helper has the sandbox and nothing else, so no network"
else
  wrong "the helper's rights are: $(rights "$helper")"
fi
scripts/check-network.sh "$app" || wrong "the network check"

for binary in "$app/Contents/MacOS/Overgloss" "$helper/Contents/MacOS/OverglossHelper"; do
  [ "$(lipo -archs "$binary")" = arm64 ] || wrong "$(basename "$binary") is for $(lipo -archs "$binary")"
  # A path from the Mac it was built on would show the builder's user name.
  paths="$(strings -a "$binary" | grep -oE '/Users/[A-Za-z0-9._-]+[^ ]*' | sort | uniq -c | sort -rn || true)"
  if [ -z "$paths" ]; then fine "$(basename "$binary") holds no path of the Mac it was built on"; else
    wrong "$(basename "$binary") holds paths of the Mac it was built on:"
    head -10 <<< "$paths" >&2
  fi
done

if cmp -s LICENSE "$app/Contents/Resources/LICENSE"; then fine "LICENSE"; else wrong "LICENSE is missing or different"; fi
for text in llama.cpp Hy-MT3 "Apache License" Tesseract Leptonica; do
  grep -qF "$text" "$app/Contents/Resources/ThirdParty.txt" || wrong "ThirdParty.txt says nothing about $text"
done

# macOS hands the app the user's language. This is what it does for a Mac in Korean, in French and in English.
for want in "ko-KR ko" "fr-FR en" "en-GB en"; do
  got="$("$app/Contents/MacOS/Overgloss" --self-test -AppleLanguages "(${want% *})" | sed -n 's/^interface: //p')" || true
  if [ "$got" = "${want#* }" ]; then fine "on a Mac in ${want% *} the app speaks $got"; else wrong "on a Mac in ${want% *} the app speaks ${got:-nothing}"; fi
done

if "$app/Contents/MacOS/Overgloss" --self-test; then fine "the copy from the image passes its self-test"; else wrong "the self-test"; fi

[ $failed = 0 ] && echo "The disk image is good."
exit $failed
