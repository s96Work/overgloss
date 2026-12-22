#!/bin/bash
# run.sh [--real]: builds the app with its helper, signs both with a throwaway
# certificate, runs it and prints what happened. Spike S5.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
W=$(mktemp -d); K=$W/spike.keychain-db; S=$here/../signing
# Also when a build fails: no key and no probe file stays behind.
trap 'security delete-keychain "$K" 2>/dev/null; rm -rf "$W"; rm -f ~/overgloss-probe.txt' EXIT
"$S/make-identity.sh" "Overgloss Spike" "$K"
"$here/build.sh" "$W" "Overgloss Spike" || exit 1
app=$W/Spike.app; helper=$app/Contents/XPCServices/io.github.overgloss.spike.helper.xpc
echo "-- signatures"
for b in "$app" "$helper"; do codesign -dvv --entitlements - "$b" 2>&1 | grep -vE '^(Executable|Format|Signature size|Sealed|Info.plist|Internal)'; done
echo "-- libraries the helper loads"; otool -L "$helper/Contents/MacOS/helper" | tail -n +2
echo "-- built for"; vtool -show-build "$helper/Contents/MacOS/helper" | grep -E 'minos|sdk'
echo "-- sizes"; du -h "$app/Contents/MacOS/app" "$helper/Contents/MacOS/helper"
# Something to connect to on this machine, for the network test.
python3 -m http.server 8099 --bind 127.0.0.1 --directory "$W/obj" >/dev/null 2>&1 & server=$!
sleep 1
echo "-- run"
echo probe > ~/overgloss-probe.txt
"$app/Contents/MacOS/app" "$@" & pid=$!
( sleep 600; kill $pid 2>/dev/null ) & watch=$!
wait $pid; status=$?
kill $server $watch 2>/dev/null
echo "app exit status $status"
if [ $status -ne 0 ]; then
  echo "-- system log"
  log show --last 5m --style compact --predicate 'eventMessage CONTAINS "overgloss" OR (sender == "Sandbox" AND eventMessage CONTAINS "helper")' 2>/dev/null | tail -40 | cut -c1-300
  ls -t ~/Library/Logs/DiagnosticReports/ 2>/dev/null | head -3
  for f in $(ls -t ~/Library/Logs/DiagnosticReports/*.ips 2>/dev/null | head -1); do head -c 3500 "$f"; done
else
  echo "-- what the sandbox refused the helper"
  log show --last 10m --style compact --predicate 'sender == "Sandbox" AND eventMessage CONTAINS "deny" AND eventMessage CONTAINS "helper"' 2>/dev/null | grep -o 'deny.*' | sort | uniq -c | sort -rn | head -15 | cut -c1-200
fi
exit $status
