#!/bin/zsh
set -euo pipefail
# Builds the NES core into a static library linked into the app.
# A separate dylib is rejected at launch: the dev signature has no Team ID.
# Engine/NES/fceumm is FCEUmm (GPL-2.0). The host in Engine/NES/host is Jarvis code.
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${JARVIS_NES_BUILD_DIR:-/Users/Shared/Jarvis/NESEngine}"
SOURCE_DIR="$BUILD_DIR/src/fceumm"
OUTPUT_DIR="$BUILD_DIR/release"
INCLUDE_DIR="$SOURCE_DIR/src/drivers/libretro/libretro-common/include"

if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

rm -rf "$SOURCE_DIR"
mkdir -p "$SOURCE_DIR" "$OUTPUT_DIR"
ditto "$ROOT_DIR/Engine/NES/fceumm" "$SOURCE_DIR"

# Match the app's deployment target. The scratch copy has no git metadata.
export CFLAGS="${CFLAGS:+$CFLAGS }-mmacosx-version-min=26.0"
export LDFLAGS="${LDFLAGS:+$LDFLAGS }-mmacosx-version-min=26.0"
make -C "$SOURCE_DIR" -f Makefile.libretro platform=osx GIT_VERSION=jarvis -j"$(sysctl -n hw.ncpu)"

objects=("${(@f)$(find "$SOURCE_DIR" -name '*.o')}")
clang -c -O2 -fPIC -mmacosx-version-min=26.0 \
  -I "$INCLUDE_DIR" \
  -I "$ROOT_DIR/Engine/NES/host/include" \
  -o "$OUTPUT_DIR/jarvis_nes.o" \
  "$ROOT_DIR/Engine/NES/host/jarvis_nes.c"
rm -f "$OUTPUT_DIR/libjarvis-nes.dylib" "$OUTPUT_DIR/libjarvis-nes.a"
libtool -static -o "$OUTPUT_DIR/libjarvis-nes.a" "$OUTPUT_DIR/jarvis_nes.o" "${objects[@]}"
