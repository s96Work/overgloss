# Shared by the build scripts in this folder. Source it, don't run it.
#
# Each library ends up as one static archive plus headers in $DEPS (default
# .build/deps). A stamp holds the recipe's checksum, so a second run does
# nothing until a script changes. CI can cache $DEPS under the same checksum.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
DEPS=${OVERGLOSS_DEPS:-$root/.build/deps}
MACOS_TARGET=26.0
mkdir -p "$DEPS/src" "$DEPS/build"

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

# done_already NAME: true if NAME was built by exactly these scripts.
recipe() { cat "$root/scripts/deps/common.sh" "$0" > "$DEPS/build/recipe"; sha256 "$DEPS/build/recipe"; }
done_already() { [ "$(cat "$DEPS/$1/stamp" 2>/dev/null)" = "$(recipe)" ] && echo "$1: already built"; }
mark_done() { recipe > "$DEPS/$1/stamp"; }

# fetch NAME URL SHA256: downloads, checks and unpacks to $DEPS/src/NAME.
fetch() {
  local name=$1 url=$2 sum=$3 file="$DEPS/src/$1.tar.gz"
  if [ ! -f "$file" ] || [ "$(sha256 "$file")" != "$sum" ]; then
    curl -fsSL --retry 3 -o "$file.part" "$url"
    local got; got=$(sha256 "$file.part")
    [ "$got" = "$sum" ] || { echo "$name: checksum is $got, expected $sum" >&2; exit 1; }
    mv "$file.part" "$file"
  fi
  rm -rf "$DEPS/src/$name"; mkdir -p "$DEPS/src/$name"
  tar xzf "$file" -C "$DEPS/src/$name" --strip-components 1
}

# configure SOURCE BUILD [cmake options]: static, release, for our macOS version.
configure() {
  local src=$1 build=$2; shift 2
  # Assertions hold the path of their source file. Without this the finished app would show in which folder, and so
  # under which user name, it was built.
  local map="\"-ffile-prefix-map=$src=$(basename "$src")\""
  local options=(-DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DCMAKE_POSITION_INDEPENDENT_CODE=ON
                 -DCMAKE_POLICY_DEFAULT_CMP0042=NEW
                 "-DCMAKE_C_FLAGS=$map" "-DCMAKE_CXX_FLAGS=$map" "-DCMAKE_OBJC_FLAGS=$map" "-DCMAKE_OBJCXX_FLAGS=$map")
  if [ "$(uname)" = Darwin ]; then
    options+=(-DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOS_TARGET)
  fi
  if command -v ninja >/dev/null; then options+=(-G Ninja); fi
  rm -rf "$build"
  cmake -S "$src" -B "$build" "${options[@]}" "$@" > "$build.log" 2>&1 || { tail -40 "$build.log" >&2; exit 1; }
}

cores() { getconf _NPROCESSORS_ONLN; }

# merge OUTPUT INPUT...: joins static archives into one.
merge() {
  local out=$1; shift
  mkdir -p "$(dirname "$out")"; rm -f "$out"
  if [ "$(uname)" = Darwin ]; then
    libtool -static -no_warning_for_no_symbols -o "$out" "$@"
  else
    # ar's scripts can't hold a path with a space, so give it plain names.
    local names a i=0; names=$(mktemp -d)
    for a in "$@"; do i=$((i + 1)); ln -s "$a" "$names/$i.a"; done
    (cd "$names" && { echo "CREATE all.a"; printf 'ADDLIB %s.a\n' $(seq $i); echo SAVE; echo END; } | ar -M)
    mv "$names/all.a" "$out"; rm -rf "$names"
  fi
}
