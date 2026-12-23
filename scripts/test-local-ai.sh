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
failed=0

# Without a copy the app downloads the model by itself, which is a test of its own.
if [ -f "$cache/$model" ]; then
  mkdir -p "$inside" && cp -c "$cache/$model" "$inside/" 2>/dev/null || cp "$cache/$model" "$inside/" || echo "Can't give the app its model."
fi

# macOS must refuse the network to any program with the helper's rights, and allow it with the app's.
scripts/test-sandbox.sh "$app" || failed=1

# A dialog of another program, in English.
osascript -e 'display dialog "Do you want to keep the changes you made to this document?" with title "Report" buttons {"Discard", "Cancel", "Keep"} default button "Keep" giving up after 600' > /dev/null 2>&1 &
dialog=$!
sleep 3
# Languages Vision can't read. The app says when it wants which one. Our own sentences.
ask() {
  case "$1" in
    bn) echo 'display dialog "আপনি কি এই নথির পরিবর্তনগুলি রাখতে চান?" with title "প্রতিবেদন" buttons {"বাতিল", "রাখুন"} default button "রাখুন" giving up after 300' ;;
    he) echo 'display dialog "האם לשמור את השינויים במסמך הזה?" with title "דוח" buttons {"ביטול", "שמירה"} default button "שמירה" giving up after 300' ;;
  esac
}
shown=

"$app/Contents/MacOS/Overgloss" --self-test-ai --screen > "$output" 2>&1 &
test=$!
checked=no
photograph() { screencapture -x "$pictures/screen-ai-$1.png"; }
while kill -0 $test 2>/dev/null; do
  if [ $checked = no ] && helper="$(awk '/^HELPER/ { print $2 }' "$output")" && [ -n "$helper" ]; then
    checked=yes
    # Asks the system whether the running helper is in a sandbox. What that sandbox allows is tested below.
    python3 -I - "$helper" <<'PY' || failed=1
import ctypes, sys
library = ctypes.CDLL("/usr/lib/libSystem.dylib")
sandboxed = library.sandbox_check(ctypes.c_int(int(sys.argv[1])), None, ctypes.c_int(0)) == 1
print("SANDBOX the running helper is", "in a sandbox" if sandboxed else "NOT in a sandbox")
sys.exit(0 if sandboxed else 1)
PY
    if sockets="$(lsof -nP -a -p "$helper" -i)"; then echo "The helper has a socket: $sockets" >&2; failed=1; fi
  fi
  for language in bn he; do
    if grep -q "^WINDOW $language" "$output" && [[ "$shown" != *$language* ]]; then
      shown+=" $language"
      kill $dialog 2>/dev/null
      osascript -e "$(ask $language)" > /dev/null 2>&1 &
      dialog=$!
    fi
  done
  for target in bn ko bn-en he-en; do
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
