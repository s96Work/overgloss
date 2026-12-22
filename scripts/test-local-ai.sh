#!/bin/bash
# Tests the local AI in the built app, with the real model: scripts/test-local-ai.sh <folder with the model>
# macOS only. It opens a dialog, needs the Screen Recording permission, and takes pictures of the screen,
# so it is meant for GitHub's Macs. The folder keeps the model for the next time.
set -uo pipefail
cd "$(dirname "$0")/.."
cache="${1:?a folder for the model}"
app=dist/Overgloss.app
model=Hy-MT3-1.8B-Q8_0.gguf
inside="$HOME/Library/Containers/app.overgloss.mac/Data/Library/Application Support/Overgloss/Models"
pictures=dist/pictures
output="$(mktemp)"
mkdir -p "$pictures" "$cache"

# Without a copy the app downloads the model by itself, which is a test of its own.
if [ -f "$cache/$model" ]; then
  mkdir -p "$inside" && cp -c "$cache/$model" "$inside/" 2>/dev/null || cp "$cache/$model" "$inside/" || echo "Can't give the app its model."
fi

# A dialog of another program, in English.
osascript -e 'display dialog "Do you want to keep the changes you made to this document?" with title "Report" buttons {"Discard", "Cancel", "Keep"} default button "Keep" giving up after 600' > /dev/null 2>&1 &
dialog=$!
sleep 3

"$app/Contents/MacOS/Overgloss" --self-test-ai --screen > "$output" 2>&1 &
test=$!
checked=no failed=0
photograph() { screencapture -x "$pictures/screen-ai-$1.png"; }
while kill -0 $test 2>/dev/null; do
  if [ $checked = no ] && helper="$(awk '/^HELPER/ { print $2 }' "$output")" && [ -n "$helper" ]; then
    checked=yes
    # Asks the system what the running helper may do. 1 means refused. The app itself is the comparison.
    python3 - "$helper" "$test" <<'PY' || failed=1
import ctypes, sys
library = ctypes.CDLL("/usr/lib/libSystem.dylib")
helper, app = int(sys.argv[1]), int(sys.argv[2])
def refused(pid, operation): return library.sandbox_check(ctypes.c_int(pid), operation, ctypes.c_int(0))
results = {name: (refused(helper, name), refused(app, name)) for name in (b"network-outbound", b"network-inbound", b"network-bind")}
print("SANDBOX refused (helper, app):", {k.decode(): v for k, v in results.items()})
sys.exit(0 if results[b"network-outbound"] == (1, 0) and results[b"network-inbound"][0] == 1 else 1)
PY
    lsof -nP -a -p "$helper" -i | sed 's/^/HELPER SOCKET /'
  fi
  for target in bn ko; do
    if grep -q "^OVERLAY $target" "$output" && [ ! -f "$pictures/screen-ai-$target.png" ]; then sleep 1; photograph $target; fi
  done
  sleep 0.3
done
wait $test || failed=1
kill $dialog 2>/dev/null
cat "$output"
[ $checked = yes ] || { echo "The helper never started." >&2; failed=1; }
[ -f "$cache/$model" ] || cp -c "$inside/$model" "$cache/" 2>/dev/null || echo "The model can't be kept for the next time."
exit $failed
