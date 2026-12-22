#!/bin/bash
# build.sh OUT IDENTITY: builds and signs Spike.app with its helper inside.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../.." && pwd)
out=$1; identity=$2; D=${OVERGLOSS_DEPS:-$root/.build/deps}
app=$out/Spike.app; helper=$app/Contents/XPCServices/io.github.overgloss.spike.helper.xpc
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$helper/Contents/MacOS" "$out/obj"

plist() { # file, id, executable, type, extra
  cat > "$1" <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$2</string>
<key>CFBundleExecutable</key><string>$3</string>
<key>CFBundleName</key><string>$3</string>
<key>CFBundlePackageType</key><string>$4</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
$5
</dict></plist>
P
}
rights() { # file, extra
  cat > "$1" <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/>$2</dict></plist>
P
}
plist "$app/Contents/Info.plist" io.github.overgloss.spike app APPL ""
plist "$helper/Contents/Info.plist" io.github.overgloss.spike.helper helper 'XPC!' \
  '<key>XPCService</key><dict><key>ServiceType</key><string>Application</string></dict>'
rights "$out/obj/app.entitlements" '<key>com.apple.security.network.client</key><true/>'
rights "$out/obj/helper.entitlements" ''

target=(-target arm64-apple-macos26.0)
xcrun clang++ "${target[@]}" -std=c++17 -O2 -I"$here" -I"$D/llama/include" -I"$D/tesseract/include" \
  -c "$here/native.cpp" -o "$out/obj/native.o"
native=("$out/obj/native.o" "$D/llama/lib/libllama-all.a" "$D/tesseract/lib/libtesseract-all.a" -lc++
        -framework Foundation -framework Metal -framework MetalKit -framework Accelerate)
xcrun swiftc "${target[@]}" -swift-version 6 -O -module-name helper -import-objc-header "$here/native.h" \
  "$here/Protocol.swift" "$here/service/main.swift" "${native[@]}" -o "$helper/Contents/MacOS/helper"
xcrun swiftc "${target[@]}" -swift-version 6 -O -module-name app \
  "$here/Protocol.swift" "$here/app/main.swift" "$here/../shared/Drawing.swift" "$here/../shared/Lines.swift" \
  -o "$app/Contents/MacOS/app"

# Inside out: the helper first, then the app around it.
codesign --force --options runtime --timestamp=none --entitlements "$out/obj/helper.entitlements" --sign "$identity" "$helper"
codesign --force --options runtime --timestamp=none --entitlements "$out/obj/app.entitlements" --sign "$identity" "$app"
codesign --verify --deep --strict --verbose=1 "$app"
