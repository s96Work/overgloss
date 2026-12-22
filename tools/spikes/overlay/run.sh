#!/bin/bash
# Spike S3 on a hosted Mac: the overlay above an ordinary full-screen app.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); W=$(mktemp -d)
xcrun swiftc -swift-version 6 -target arm64-apple-macos26.0 "$here/main.swift" -o "$W/overlay" || exit 1
"$W/overlay" & pid=$!
sleep 2; "$W/overlay" fullscreen 22 &
( sleep 30; kill $pid 2>/dev/null ) &
wait $pid; echo "overlay exit status $?"
