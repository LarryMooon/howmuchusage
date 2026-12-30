#!/usr/bin/env bash
# The cat house as pictures and numbers, for ports to other platforms.
#   Scripts/port-kit.sh            → dist/port-kit/Howmuchusage-port-kit-<version>-{dark,light}.zip
# Run it again for every release that changes how things look or move.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

python3 -c "import PIL" 2>/dev/null || { echo "Pillow is needed: python3 -m pip install pillow" >&2; exit 1; }
swift build -c release --product howmuchusage-probe
probe="$(swift build -c release --product howmuchusage-probe --show-bin-path)/howmuchusage-probe"
out="dist/port-kit"
work="$(mktemp -d)"
mkdir -p "$out"

"$probe" port-kit "$work/kit"
python3 docs/port-kit/shrink.py "$work/kit"
python3 docs/port-kit/compose.py "$work/kit"

version="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$work/kit/kit.json")"
for theme in dark light; do
  name="Howmuchusage-port-kit-$version-$theme"
  mkdir -p "$work/$name"
  mv "$work/kit/$theme-line" "$work/kit/$theme-silhouette" "$work/$name/"
  cp docs/port-kit/compose.py docs/PORTING.md LICENSE "$work/$name/"
  # Each zip stands on its own: only the looks it holds.
  python3 - "$work/kit/kit.json" "$work/$name/kit.json" "$theme" <<'PYTHON'
import json, sys
kit = json.load(open(sys.argv[1], encoding="utf-8"))
kit["looks"] = [name for name in kit["looks"] if name.startswith(sys.argv[3])]
for key in ("pieces", "backgrounds"):
    kit[key] = {name: value for name, value in kit[key].items() if name in kit["looks"]}
json.dump(kit, open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False, indent=1)
PYTHON
  ditto -c -k --norsrc --keepParent "$work/$name" "$out/$name.zip"
  du -h "$out/$name.zip"
done
