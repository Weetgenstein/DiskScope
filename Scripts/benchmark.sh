#!/bin/bash
# Full size benchmark on a private APFS disk image. Remounting the image drops its cached metadata (cold run).
# The image file itself may stay partly cached by the host volume. This is recorded as a limitation.
set -euo pipefail
cd "$(dirname "$0")/.."
count="${1:-1400000}"
bench="$PWD/.build/BenchBuild/Build/Products/Release/DiskScopeBench"
[[ -x "$bench" ]] || ./compile.sh bench
work=$(mktemp -d /private/tmp/DiskScope-bench-XXXXXX)
volume="$work-volume"
mkdir "$volume"
mounted=0
# ASIF images (macOS 26 and later) come close to the speed of the internal disk. Older systems use a sparse image.
format=sparseimage
if diskutil image create blank --format ASIF --size 40G --volumeName DiskScopeBench "$work/fixture.asif" >/dev/null 2>&1; then format=asif; fi
image="$work/fixture.$format"
mount_image(){
  if [[ $format == asif ]]; then diskutil image attach --mountOptions nobrowse --mountPoint "$volume" "$image" >/dev/null
  else hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$volume" "$image"; fi
  mounted=1
  # Never generate files unless the image is really mounted here.
  [[ "$(stat -f %d "$volume")" != "$(stat -f %d "$work")" ]] || { echo "Image is not mounted" >&2; mounted=0; exit 1; }
}
unmount_image(){ hdiutil detach -quiet "$volume" || { sleep 2; hdiutil detach -quiet "$volume"; }; mounted=0; }
cleanup(){
  if [[ $mounted == 1 ]]; then unmount_image || { echo "Still mounted: $volume" >&2; return; }; fi
  rm -f "$image"; rmdir "$volume" "$work"
}
trap cleanup EXIT
[[ $format == asif ]] || hdiutil create -quiet -size 40g -type SPARSE -fs APFS -volname DiskScopeBench "$image"
echo "image=$format"
mount_image
mdutil -i off "$volume" >/dev/null 2>&1 || true
"$bench" --create "$volume" --count "$count"
for run in 1 2; do
  unmount_image; mount_image
  printf 'cold%s ' "$run"; "$bench" "$volume"
done
for run in 1 2; do printf 'warm%s ' "$run"; "$bench" "$volume"; done
"$bench" --index "$volume"
"$bench" --cancel "$volume"
# APP=1 also measures the real window on the same files.
if [[ "${APP:-}" == 1 ]]; then MEASURE=scan Scripts/measure.sh "$count" "$volume"; fi
