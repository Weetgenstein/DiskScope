#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mode="${1:-release}"
area=Xcode
case "$mode" in
  tests|trash) area=UnitBuild ;;
  bench) area=BenchBuild ;;
  measure) area=MeasureBuild ;;
  debug|release|archive|ui|uibuild) ;;
  *) echo 'Usage: ./compile.sh [tests|trash|ui|uibuild|bench|measure|debug|release|archive]' >&2; exit 2;;
esac
mkdir -p .build
team=""
if [[ "$mode" != bench ]]; then
  team=$(python3 Scripts/signing.py)
fi
build=(xcodebuild -project DiskScope.xcodeproj -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/.build/$area" -quiet ARCHS=arm64)
if [[ -n "${DISKSCOPE_BUILD_NUMBER:-}" ]]; then build+=("CURRENT_PROJECT_VERSION=$DISKSCOPE_BUILD_NUMBER"); fi
case "$mode" in
  tests) "${build[@]}" -scheme DiskScopeTests -configuration Debug -skip-testing:DiskScopeTests/TrashTests/testNativeTrashOnlyTemporaryFile test ;;
  trash) "${build[@]}" -scheme DiskScopeTests -configuration Debug -only-testing:DiskScopeTests/TrashTests/testNativeTrashOnlyTemporaryFile test ;;
  ui) "${build[@]}" -scheme DiskScopeUITests -configuration Debug test ;;
  uibuild) "${build[@]}" -scheme DiskScopeUITests -configuration Debug build-for-testing ;;
  bench) "${build[@]}" -scheme DiskScopeBench -configuration Release build ;;
  release) "${build[@]}" -scheme DiskScope -configuration Release build ;;
  # The measuring code is compiled only with DEBUG, here together with release optimization.
  measure) "${build[@]}" -scheme DiskScope -configuration Debug SWIFT_OPTIMIZATION_LEVEL=-O SWIFT_COMPILATION_MODE=wholemodule GCC_OPTIMIZATION_LEVEL=3 ENABLE_TESTABILITY=NO build ;;
  debug) "${build[@]}" -scheme DiskScope -configuration Debug build ;;
  archive) "${build[@]}" -scheme DiskScope -configuration Release -archivePath "$PWD/.build/DiskScope.xcarchive" archive ;;
esac
case "$mode" in
  tests|trash|bench) exit 0;;
  archive) app=".build/DiskScope.xcarchive/Products/Applications/DiskScope.app" ;;
  release) app=".build/Xcode/Build/Products/Release/DiskScope.app" ;;
  measure) app=".build/MeasureBuild/Build/Products/Debug/DiskScope.app" ;;
  *) app=".build/Xcode/Build/Products/Debug/DiskScope.app" ;;
esac
codesign --verify --strict "$app"
identity=$(codesign -dvvv "$app" 2>&1)
grep -qx 'Identifier=local.diskscope.DiskScope' <<< "$identity"
if [[ -n "$team" ]]; then
  grep -qx "TeamIdentifier=$team" <<< "$identity"
  grep -q '^Authority=Apple Development:' <<< "$identity"
fi
