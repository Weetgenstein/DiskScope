#!/bin/bash
# Creates the public download, Dist/DiskScope-<version>.dmg, from the installed Release build.
# A development signature contains the developer's Apple Account, and debug symbols contain the path of the source
# folder. The copy is stripped and signed ad hoc, and is refused if either is still present.
set -euo pipefail
cd "$(dirname "$0")/.."
app=Dist/DiskScope.app
[[ -d "$app" ]] || { echo "Run ./compile.sh release && Scripts/install.sh first." >&2; exit 1; }
codesign --verify --strict "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
image="Dist/DiskScope-$version.dmg"
stage=$(mktemp -d "${TMPDIR:-/tmp}/DiskScope-release-XXXXXX")
mounted=""
cleanup(){ if [[ -n "$mounted" ]]; then hdiutil detach -quiet "$mounted" || true; fi; rm -rf "$stage"; }
trap cleanup EXIT
mkdir "$stage/content" "$stage/volume"
ditto --norsrc --noextattr "$app" "$stage/content/DiskScope.app"
strip -S "$stage/content/DiskScope.app/Contents/MacOS/DiskScope" 2>/dev/null
codesign --force --options runtime --sign - "$stage/content/DiskScope.app"
ln -s /Applications "$stage/content/Applications"
cp LICENSE Documentation/使用说明.md Documentation/UserGuide.md "$stage/content/"
python3 -I Scripts/tutorial.py "$stage/content"
hdiutil create -quiet -ov -format UDZO -volname DiskScope -srcfolder "$stage/content" "$image"
hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$stage/volume" "$image"
mounted="$stage/volume"
copy="$stage/volume/DiskScope.app"
codesign --verify --strict "$copy"
details=$(codesign -dvv "$copy" 2>&1)
if grep -q '^Authority=' <<<"$details" || ! grep -q '^Signature=adhoc' <<<"$details" || ! grep -q '^TeamIdentifier=not set' <<<"$details"; then
  rm -f "$image"; echo "The copy still carries a signing identity. Nothing was kept." >&2; exit 1
fi
if LC_ALL=C grep -raqF -e "$HOME" -e "$(id -un)" "$copy" "$stage/volume/LICENSE" "$stage/volume/UserGuide.md" "$stage/volume/使用说明.md" "$stage/volume/"*.html; then
  rm -f "$image"; echo "The copy still contains the name of this account. Nothing was kept." >&2; exit 1
fi
shasum -a 256 "$image"
