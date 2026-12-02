#!/bin/zsh
set -euo pipefail
# Installs a local NES zip into the development app's game library.
# The ROM files stay in Application Support and are not part of the git tree.
if [[ $# -ne 1 ]]; then
  print -ru2 -- "Usage: script/install_classic_nes.sh <nes-pack.zip>"
  exit 2
fi
ZIP_PATH="$1"
python3 - "$ZIP_PATH" <<'PY'
import json
import sys
import zipfile
from pathlib import Path

zip_path = Path(sys.argv[1])
dest = Path.home() / "Library/Application Support/Jarvis-Dev/ClassicNES/roms"
dest.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(zip_path) as archive:
    index = json.loads(archive.read("index-zh-cn.json"))
    for entry in index:
        data = archive.read(entry["nes_file"])
        if len(data) != entry["nes_bytes"] or data[:4] != b"NES\x1a":
            raise SystemExit(f"unexpected ROM: {entry['id']} {entry['name']}")
        (dest / f"{entry['id']}.nes").write_bytes(data)
print(f"{len(index)} games -> {dest}")
PY
