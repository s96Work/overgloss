#!/bin/bash
# Spike S1, the part a machine can check: does a second build signed with the
# same self-signed certificate count as the same app? Also: does a hardened,
# self-signed app load a dynamic library signed with the same certificate?
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
W=$(mktemp -d); cd "$W"
K=$W/spike.keychain-db
trap 'security delete-keychain "$K" 2>/dev/null; rm -rf "$W"' EXIT
"$here/make-identity.sh" "Overgloss Spike A" "$K"
"$here/make-identity.sh" "Overgloss Spike B" "$K"
echo "-- identities"; security find-identity -p codesigning "$K"

app() { # dir, version, identity, extra codesign flags
  mkdir -p "$1/Tiny.app/Contents/MacOS"
  cat > "$1/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.overgloss.spike.tiny</string>
<key>CFBundleExecutable</key><string>tiny</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$2</string>
</dict></plist>
P
  cp "$1/Info.plist" "$1/Tiny.app/Contents/Info.plist"
  echo "#include <stdio.h>
int main(){puts(\"tiny $2\");}" | xcrun clang -x c - -target arm64-apple-macos26.0 -o "$1/Tiny.app/Contents/MacOS/tiny"
  codesign --force --options runtime --sign "$3" "$1/Tiny.app" 2>&1
}
app v1 1.0 "Overgloss Spike A"; app v2 2.0 "Overgloss Spike A"; app other 2.0 "Overgloss Spike B"; app adhoc1 1.0 -; app adhoc2 2.0 -
for d in v1 v2 other adhoc1 adhoc2; do
  echo "-- $d: $("$d/Tiny.app/Contents/MacOS/tiny"), $(codesign -dvv "$d/Tiny.app" 2>&1 | grep -E 'TeamIdentifier|CDHash=|Authority' | tr '\n' ' ')"
  codesign -d -r - "$d/Tiny.app" 2>/dev/null
done
# macOS stores the requirement with the permission and checks new builds against it.
req=$(codesign -d -r - v1/Tiny.app 2>/dev/null | sed 's/^.*designated => //')
for d in v2 other; do
  codesign --verify -R="$req" "$d/Tiny.app" 2>/dev/null && echo "$d meets v1's requirement: yes" || echo "$d meets v1's requirement: no"
done
req=$(codesign -d -r - adhoc1/Tiny.app 2>/dev/null | sed 's/^.*designated => //')
codesign --verify -R="$req" adhoc2/Tiny.app 2>/dev/null && echo "ad-hoc v2 meets ad-hoc v1's requirement: yes" || echo "ad-hoc v2 meets ad-hoc v1's requirement: no"
echo "-- Gatekeeper's view of v1"; spctl -a -vv v1/Tiny.app 2>&1 | head -3

echo "-- dynamic library, everything signed with certificate A"
echo 'int answer(void){return 42;}' | xcrun clang -x c - -dynamiclib -target arm64-apple-macos26.0 -install_name @executable_path/libanswer.dylib -o libanswer.dylib
printf '#include <stdio.h>\nint answer(void);int main(){printf("loaded, %%d\\n",answer());}' | xcrun clang -x c - -target arm64-apple-macos26.0 -L. -lanswer -o main
cat > lv.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>com.apple.security.cs.disable-library-validation</key><true/></dict></plist>
P
# Controls matter here: with SIP off, as on GitHub's Macs, macOS may not check
# libraries at all, and then "loaded" says nothing about a normal Mac.
csrutil status
for library in "Overgloss Spike A" "Overgloss Spike B" -; do
  codesign --force --sign "$library" libanswer.dylib 2>/dev/null
  for options in "" "--options runtime" "--options runtime,library" "--options runtime --entitlements lv.plist"; do
    codesign --force $options --sign "Overgloss Spike A" main 2>/dev/null
    echo "library signed by '$library', app options '$options', $(codesign -dv main 2>&1 | grep -o 'flags=[^ ]*'): $(./main 2>&1 | tr '\n' ' ' | grep -oE 'loaded, 42|code signature in.*' | sed -E "s|'/private[^']*'||" | cut -c1-300)"
  done
done
