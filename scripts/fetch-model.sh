#!/bin/bash
# Fetches the small AI model for tests: scripts/fetch-model.sh <folder>
# The app has its own downloader. Address and checksum are those of the app's catalogue.
set -euo pipefail
folder="$1"
catalogue="$(dirname "$0")/../Sources/EngineLlama/ModelCatalog.swift"
line="$(grep -m1 'address: address(' "$catalogue")"
IFS='"' read -r _ repository _ revision _ file _ <<< "$line"
checksum="$(grep -m1 -oE 'sha256: "[0-9a-f]{64}"' "$catalogue" | cut -d'"' -f2)"
mkdir -p "$folder"
target="$folder/$file"
check() { echo "$checksum  $1" | (shasum -a 256 -c - 2>/dev/null || sha256sum -c -) > /dev/null 2>&1; }
if [ -f "$target" ] && check "$target"; then echo "$file is here."; exit 0; fi
curl --fail --location --silent --show-error --retry 3 \
  --output "$target.part" "https://huggingface.co/tencent/$repository/resolve/$revision/$file"
check "$target.part" || { echo "The checksum of $file is wrong." >&2; exit 1; }
mv "$target.part" "$target"
echo "Fetched $file."
