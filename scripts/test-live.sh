#!/bin/bash
# Tests live mode in the built app, with the real local AI, over changing subtitles of another program, and
# measures what it costs: scripts/test-live.sh. Run scripts/test-local-ai.sh first, which gives the app its model.
# macOS only. It needs the Screen Recording permission and takes a picture of the screen, so it is meant for
# GitHub's Macs. "swift build --build-tests" builds the program that shows the subtitles.
set -uo pipefail
cd "$(dirname "$0")/.."
player="$(swift build --show-bin-path)/SubtitlePlayer"
pictures=dist/pictures
output="$(mktemp)"
folder="$(mktemp -d)"
trap 'rm -rf "$output" "$folder"' EXIT
mkdir -p "$pictures"
failed=0
lines=(
  "Where did you put the old map?" "It should be in the kitchen drawer." "Nobody has opened that drawer for years."
  "Then we have to ask your grandmother.|She never forgets anything." "She is sleeping, so please be quiet."
  "The ship leaves at 7 tomorrow morning." "The ship leaves at 8 tomorrow morning." "I will wait for you at the harbor."
  "Do you hear the bells?" "They only ring when somebody is lost.|We should go and look." "Take the lantern with you."
  "The path is steep and full of stones."
)
seconds=$((${#lines[@]} * 4))

mkfifo "$folder/commands"
"$player" 160 140 680 260 < "$folder/commands" > "$folder/player" &
exec 3> "$folder/commands"
sleep 2

# What the system's own processes use meanwhile. ScreenCaptureKit works in replayd, drawing in WindowServer.
usage() {
  ps -A -o time=,comm= | awk '/replayd$|WindowServer$|overgloss.mac.helper|OverglossHelper$/ {
    n = split($1, part, /[:]/); seconds = 0; for (i = 1; i <= n; i++) seconds = seconds * 60 + part[i]
    name = $NF; sub(/.*\//, "", name); sum[name] += seconds }
    END { for (name in sum) printf "%s %.2f\n", name, sum[name] }' | sort
}
compare() { join <(echo "$1") <(echo "$2") | awk -v s="$3" -v what="$4" '{ printf "SYSTEM %s: %s %.1f%% of one core\n", what, $1, ($3 - $2) / s * 100 }'; }

before="$(usage)"; sleep 10; compare "$before" "$(usage)" 10 "without live mode"

# The lower part of the player's window.
dist/Overgloss.app/Contents/MacOS/Overgloss --self-test-live 170 280 660 110 "$seconds" > "$output" 2>&1 &
test=$!
until_says() { for _ in $(seq 1 "$2"); do grep -q "^$1" "$output" && return 0; kill -0 $test 2>/dev/null || return 1; sleep 0.2; done; return 1; }
if until_says FOLLOWING 300; then
  before="$(usage)"
  echo "MOVE 1" >&3
  for index in "${!lines[@]}"; do
    # The picture stands still for the second half.
    [ "$index" = $((${#lines[@]} / 2)) ] && echo "MOVE 0" >&3
    echo "SHOW ${lines[$index]}" >&3
    sleep 3.4
    case "$index" in 3 | 9) screencapture -x "$folder/screen.png" && sips -c 420 800 --cropOffset 100 100 "$folder/screen.png" --out "$pictures/screen-live-$index.png" > /dev/null ;; esac
  done
  compare "$before" "$(usage)" "$seconds" "subtitles"
  if until_says "AT REST" 300; then
    before="$(usage)"; sleep 25; compare "$before" "$(usage)" 25 "nothing changes"
  fi
  if until_says "PAUSED" 100; then
    before="$(usage)"; sleep 12; compare "$before" "$(usage)" 12 "paused, only our two windows"
  fi
  if until_says "SLOW" 150; then
    before="$(usage)"; sleep 12; compare "$before" "$(usage)" 12 "one frame a second"
  fi
  if until_says "BARE" 150; then
    before="$(usage)"; sleep 12; compare "$before" "$(usage)" 12 "a capture without our windows"
  fi
fi
wait $test || failed=1
before="$(usage)"; sleep 12; compare "$before" "$(usage)" 12 "live mode ended, the last subtitle stays"
exec 3>&-
cat "$output"
exit $failed
