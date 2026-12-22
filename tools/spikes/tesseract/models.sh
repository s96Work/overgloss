#!/bin/bash
# models.sh FOLDER: fetches the Tesseract models the spikes use, and checks them.
set -euo pipefail
mkdir -p "$1"; cd "$1"
base=https://raw.githubusercontent.com/tesseract-ocr
fast=$base/tessdata_fast/87416418657359cb625c412a48b6e1d6d41c29bd
best=$base/tessdata_best/e12c65a915945e4c28e237a9b52bc4a8f39a0cec
while read -r from file sum name; do
  name=${name:-$file}
  curl -fsSL --retry 3 -o "$name.traineddata" "$from/$file.traineddata"
  echo "$sum  $name.traineddata" | shasum -a 256 -c - >/dev/null || { echo "$name: wrong checksum"; exit 1; }
done <<LIST
$best ben 1cd0129288d1f74f6661c35e638e487bd146a66bb732ecd9e011e48dcb0df623
$fast eng 7d4322bd2a7749724879683fc3912cb542f19906c83bcc1a52132556427170b2
$fast heb 11f9e43ab227f786352a50f75c94c2e9906f1baba86d93276da19da7ce0904db
$fast hin 4c73ffc59d497c186b19d1e90f5d721d678ea6b2e277b719bee4e2af12271825
$fast mar 0ba3f2d116972e72fe9e176bc84c38e81dfb6670f4ed1f7f6c8e16a27da7cb61
$fast tam d02fbec24be4b07e32e80d0ccfc3b6b67a3c5d61c9d0a7c8532677990912c6ec
$fast urd 62e8250ce2a994106e313a82e26a516a39e2cf159d0ce3c5b5008387fd0d555f
$best hin bd2e65a2184af08a167b0be2439e91fa5edbc4394399ca2f692b843ae26e78d6 hinbest
$best urd 65af3f6e50a3c3df15d7b405aab5d467e53433207745c8f5be5b8ff1a58a67c8 urdbest
LIST
