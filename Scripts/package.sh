#!/bin/bash
# Creates Dist/DiskScope.dmg from the installed Release build and checks the copy inside.
set -euo pipefail
cd "$(dirname "$0")/.."
app=Dist/DiskScope.app
[[ -d "$app" ]] || { echo "Run ./compile.sh release && Scripts/install.sh first." >&2; exit 1; }
codesign --verify --strict "$app"
stage=$(mktemp -d "${TMPDIR:-/tmp}/DiskScope-package-XXXXXX")
mounted=""
cleanup(){ if [[ -n "$mounted" ]]; then hdiutil detach -quiet "$mounted" || true; fi; rm -rf "$stage"; }
trap cleanup EXIT
mkdir "$stage/content" "$stage/volume"
ditto "$app" "$stage/content/DiskScope.app"
ln -s /Applications "$stage/content/Applications"
cp Documentation/使用说明.md Documentation/UserGuide.md "$stage/content/"
python3 -I Scripts/tutorial.py "$stage/content"
hdiutil create -quiet -ov -format UDZO -volname DiskScope -srcfolder "$stage/content" Dist/DiskScope.dmg
hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$stage/volume" Dist/DiskScope.dmg
mounted="$stage/volume"
codesign --verify --strict "$stage/volume/DiskScope.app"
Scripts/identity.sh "$stage/volume/DiskScope.app" "$app"
du -sh "$app" Dist/DiskScope.dmg
