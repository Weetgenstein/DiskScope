#!/bin/bash
# Install the verified Release build at one fixed path so file access decisions stay attached to it.
set -euo pipefail
cd "$(dirname "$0")/.."
source_app=.build/Xcode/Build/Products/Release/DiskScope.app
target=Dist/DiskScope.app
Scripts/identity.sh "$source_app" >/dev/null
if /usr/bin/pgrep -f "$PWD/$target/Contents/MacOS/DiskScope" >/dev/null; then echo "Quit the installed DiskScope first." >&2; exit 1; fi
mkdir -p Dist
# rsync updates the bundle in place and removes only stale files inside this generated bundle.
/usr/bin/rsync -a --delete "$source_app/" "$target/"
# The Dock keeps an old icon until the date of the bundle itself changes.
/usr/bin/touch "$target"
Scripts/identity.sh "$target" "$source_app"
