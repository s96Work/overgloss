#!/bin/bash
# Gets the pinned language data the app would download, for tests: scripts/fetch-reading-data.sh <folder> [ben eng ...]
# Without names it gets everything. The list, with sizes and checksums, is Sources/OCRTesseract/ReadingCatalog.swift.
set -euo pipefail
folder="${1:?a folder for the files}"
shift
mkdir -p "$folder"
catalog="$(dirname "$0")/../Sources/OCRTesseract/ReadingCatalog.swift"
fast="$(sed -nE 's/.*\.fast: "([0-9a-f]{40})".*/\1/p' "$catalog")" best="$(sed -nE 's/.*\.best: "([0-9a-f]{40})".*/\1/p' "$catalog")"
sum() { if command -v sha256sum > /dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

sed -nE 's/.*"([a-z]{3})", \.(fast|best), [0-9_]+, "([0-9a-f]{64})".*/\1 \2 \3/p' "$catalog" | sort -u |
  while read -r name kind sha; do
    [ $# = 0 ] || [[ " $* " == *" $name "* ]] || continue
    [ "$kind" = fast ] && revision="$fast" || revision="$best"
    file="$folder/$name-$kind-${revision:0:8}.traineddata"
    [ -f "$file" ] && [ "$(sum "$file")" = "$sha" ] && continue
    curl -fsSL --retry 3 -o "$file.part" "https://raw.githubusercontent.com/tesseract-ocr/tessdata_$kind/$revision/$name.traineddata"
    [ "$(sum "$file.part")" = "$sha" ] || { echo "$name: wrong checksum" >&2; exit 1; }
    mv "$file.part" "$file"
  done
echo "$(find "$folder" -name '*.traineddata' | wc -l | tr -d ' ') files in $folder"
