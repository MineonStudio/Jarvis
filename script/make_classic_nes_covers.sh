#!/bin/zsh
set -euo pipefail
# Renders one picture per installed ROM into the local cover library.
# The pictures are not committed; build_app.sh copies them into the dev app.
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
LIB_DIR="${JARVIS_NES_LIB_DIR:-/Users/Shared/Jarvis/NESEngine/release}"
ROM_DIR="${JARVIS_CLASSIC_NES_DIR:-$HOME/Library/Application Support/Jarvis-Dev/ClassicNES/roms}"
COVER_DIR="${JARVIS_CLASSIC_NES_COVER_DIR:-$HOME/Library/Application Support/Jarvis-Dev/ClassicNES/covers}"
TOOL="${TMPDIR:-/tmp}/classic-nes-covers"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

if [[ ! -f "$LIB_DIR/libjarvis-nes.a" ]]; then
  "$ROOT_DIR/script/build_nes_engine.sh"
fi

swiftc -O -parse-as-library \
  -I "$ROOT_DIR/Engine/NES/host/include" \
  -L "$LIB_DIR" -ljarvis-nes \
  -framework AppKit -framework CoreGraphics \
  -o "$TOOL" \
  "$ROOT_DIR/script/classic_nes_covers.swift"
"$TOOL" "$ROM_DIR" "$COVER_DIR"
