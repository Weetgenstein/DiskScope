#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-.build/Xcode/Build/Products/Release/DiskScope.app}"
codesign --verify --deep --strict "$app"
meta=$(codesign -d --verbose=4 "$app" 2>&1)
team=$(python3 Scripts/signing.py --check)
grep -qx 'Identifier=local.diskscope.DiskScope' <<< "$meta"
grep -qx "TeamIdentifier=$team" <<< "$meta"
grep -q '^Authority=Apple Development:' <<< "$meta"
dr=$(codesign -d -r- "$app" 2>&1 | grep '^designated => ')
if grep -q cdhash <<< "$dr"; then echo "Ad hoc requirement rejected" >&2; exit 1; fi
printf 'Version=%s\n' "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")"
grep -E '^(Identifier|TeamIdentifier|CDHash|Authority)=' <<< "$meta" | sed -E 's/Authority=Apple Development:.*/Authority=Apple Development/'
printf 'DR_SHA256=%s\n' "$(printf '%s' "$dr" | shasum -a 256 | cut -d' ' -f1)"
if [[ -n "${2:-}" ]]; then
  expected=$(codesign -d -r- "$2" 2>&1 | sed -n 's/^designated => //p')
  codesign --verify -R="$expected" "$app"
  codesign --verify -R="${dr#designated => }" "$2"
  echo 'Mutual designated requirements verified'
fi
