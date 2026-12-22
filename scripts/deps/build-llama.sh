#!/bin/bash
# Builds llama.cpp as one static library: $DEPS/llama/lib/libllama-all.a.
#
# To update: change VERSION, COMMIT and SHA256 together.
source "$(dirname "$0")/common.sh"
VERSION=1.2.0
COMMIT=7b923e60af99239b876f33c192b736623ab573cf
SHA256=f9de435f3b356d0be32198a3db551c100dcf2f6a4c85afb9c0f69a986a422fc0

done_already llama && exit 0
fetch llama "https://github.com/ggml-org/llama.cpp/archive/$COMMIT.tar.gz" $SHA256

# Only the library: no tools, no server and no code that can use the network.
# NATIVE off: the build must run on every Apple silicon Mac, not just this one.
# OPENMP off: it would add a dynamic library.
# EMBED_LIBRARY: Metal shaders live inside the binary; no loose files to sign.
configure "$DEPS/src/llama" "$DEPS/build/llama" \
  -DLLAMA_BUILD_IS_DEV=OFF -DLLAMA_BUILD_COMMON=OFF -DLLAMA_BUILD_TESTS=OFF \
  -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=OFF \
  -DLLAMA_BUILD_APP=OFF -DLLAMA_OPENSSL=OFF \
  -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_BLAS=OFF -DGGML_METAL_EMBED_LIBRARY=ON
cmake --build "$DEPS/build/llama" --target llama -j "$(cores)" > "$DEPS/build/llama.build.log" 2>&1 ||
  { tail -40 "$DEPS/build/llama.build.log" >&2; exit 1; }

rm -rf "$DEPS/llama"; mkdir -p "$DEPS/llama/include"
cp "$DEPS"/src/llama/include/llama.h "$DEPS"/src/llama/ggml/include/*.h "$DEPS/llama/include/"
cp "$DEPS/src/llama/LICENSE" "$DEPS/llama/LICENSE"
archives=(); while read -r a; do archives+=("$a"); done < <(find "$DEPS/build/llama" -name '*.a' | sort)
merge "$DEPS/llama/lib/libllama-all.a" "${archives[@]}"
mark_done llama
echo "llama.cpp $VERSION: $(du -h "$DEPS/llama/lib/libllama-all.a" | cut -f1)"
