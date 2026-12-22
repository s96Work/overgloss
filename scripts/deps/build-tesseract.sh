#!/bin/bash
# Builds Leptonica and Tesseract as one static library:
# $DEPS/tesseract/lib/libtesseract-all.a.
#
# To update: change a version, its commit and its SHA256 together.
source "$(dirname "$0")/common.sh"
LEPTONICA=1.87.0
LEPTONICA_COMMIT=13275a278eb55b5746e33f95fbf5a2c8f604b3ab
LEPTONICA_SHA256=e72242133adf678e8584081a506ca3a665c8f6f6de8c3fe7b47d1d5fcf9a4ce4
TESSERACT=5.5.6
TESSERACT_COMMIT=fd17c671c51d6f752f5497345b8cd789297042a6
TESSERACT_SHA256=4db5e15f270712bb7a86926c478a2bcf2aea4cd90f7ff20f333237742f8b3547

done_already tesseract && exit 0
fetch leptonica "https://github.com/DanBloomberg/leptonica/archive/$LEPTONICA_COMMIT.tar.gz" $LEPTONICA_SHA256
fetch tesseract "https://github.com/tesseract-ocr/tesseract/archive/$TESSERACT_COMMIT.tar.gz" $TESSERACT_SHA256

# No image file codecs: the app only ever hands over raw pixels.
configure "$DEPS/src/leptonica" "$DEPS/build/leptonica" \
  -DCMAKE_INSTALL_PREFIX="$DEPS/build/leptonica-out" -DSW_BUILD=OFF -DBUILD_PROG=OFF \
  -DENABLE_ZLIB=OFF -DENABLE_PNG=OFF -DENABLE_GIF=OFF -DENABLE_JPEG=OFF \
  -DENABLE_TIFF=OFF -DENABLE_WEBP=OFF -DENABLE_OPENJPEG=OFF
cmake --build "$DEPS/build/leptonica" --target install -j "$(cores)" > "$DEPS/build/leptonica.build.log" 2>&1 ||
  { tail -40 "$DEPS/build/leptonica.build.log" >&2; exit 1; }

# The new recogniser only, and nothing that opens archives or web addresses.
configure "$DEPS/src/tesseract" "$DEPS/build/tesseract" \
  -DCMAKE_INSTALL_PREFIX="$DEPS/build/tesseract-out" -DCMAKE_PREFIX_PATH="$DEPS/build/leptonica-out" \
  -DBUILD_TRAINING_TOOLS=OFF -DGRAPHICS_DISABLED=ON -DDISABLED_LEGACY_ENGINE=ON -DENABLE_NATIVE=OFF \
  -DDISABLE_TIFF=ON -DDISABLE_ARCHIVE=ON -DDISABLE_CURL=ON -DOPENMP_BUILD=OFF -DINSTALL_CONFIGS=OFF \
  -DENABLE_CCACHE=OFF
cmake --build "$DEPS/build/tesseract" --target libtesseract -j "$(cores)" > "$DEPS/build/tesseract.build.log" 2>&1 ||
  { tail -40 "$DEPS/build/tesseract.build.log" >&2; exit 1; }

rm -rf "$DEPS/tesseract"; mkdir -p "$DEPS/tesseract/include/tesseract"
cp "$DEPS"/src/tesseract/include/tesseract/*.h "$DEPS"/build/tesseract/include/tesseract/*.h "$DEPS/tesseract/include/tesseract/"
cp -R "$DEPS/build/leptonica-out/include/leptonica" "$DEPS/tesseract/include/"
cp "$DEPS/src/tesseract/LICENSE" "$DEPS/tesseract/LICENSE-tesseract"
cp "$DEPS/src/leptonica/leptonica-license.txt" "$DEPS/tesseract/LICENSE-leptonica"
merge "$DEPS/tesseract/lib/libtesseract-all.a" \
  "$(find "$DEPS/build/leptonica-out" -name '*.a')" "$(find "$DEPS/build/tesseract" -name 'libtesseract*.a')"
mark_done tesseract
echo "Tesseract $TESSERACT with Leptonica $LEPTONICA: $(du -h "$DEPS/tesseract/lib/libtesseract-all.a" | cut -f1)"
