#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
base=UnitBuild
if [[ "${1:-tests}" == ui ]]; then base=Xcode; fi
result=$(ls -td ".build/$base/Logs/Test/"*.xcresult | head -1)
xcrun xcresulttool get test-results summary --path "$result"
