#!/bin/bash
# Runs "swift test" and makes sure that it got to the end. A test that ends the process early, for example
# by stopping the main run loop, makes "swift test" succeed although most tests never ran.
set -uo pipefail
cd "$(dirname "$0")/.."
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
swift test "$@" 2>&1 | tee "$log" || exit 1
if ! grep -qE 'Test run with [0-9]+ tests? .*passed' "$log"; then
  echo "error: the tests ended before the last one finished. The test that ran last stopped the process." >&2
  exit 1
fi
