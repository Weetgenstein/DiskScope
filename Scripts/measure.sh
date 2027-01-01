#!/bin/bash
# Measures the real window in the background on generated files. Usage: Scripts/measure.sh [count] [existing DiskScope-bench folder]
# The window opens behind other apps and takes no input. Each run quits by itself.
set -euo pipefail
cd "$(dirname "$0")/.."
count="${1:-100000}"
app="$PWD/.build/MeasureBuild/Build/Products/Debug/DiskScope.app"
bench="$PWD/.build/BenchBuild/Build/Products/Release/DiskScopeBench"
[[ -d "$app" ]] || ./compile.sh measure
[[ -x "$bench" ]] || ./compile.sh bench
work=$(mktemp -d /private/tmp/DiskScope-measure-XXXXXX)
data="${2:-}"; own=""
cleanup(){ rm -rf "$work"; if [[ -n "$own" ]]; then rm -rf "$own"; fi; }
trap cleanup EXIT
if [[ -z "$data" ]]; then own=$(mktemp -d /private/tmp/DiskScope-bench-XXXXXX); data="$own"; "$bench" --create "$data" --count "$count"; fi
run(){ # name, seconds allowed, arguments
  local name="$1" limit="$2"; shift 2
  open -g -n "$app" --args -ApplePersistenceIgnoreState YES -NSTreatUnknownArgumentsAsOpen NO --isolated ${VISITS:+--measure-visits $VISITS} --measure "$name" --measure-report "$work/$name.txt" "$@"
  for ((i=0;i<limit*2;i++)); do [[ -f "$work/$name.txt" ]] && break; sleep 0.5; done
  echo "== $name"; cat "$work/$name.txt" 2>/dev/null || { echo "No report"; return 1; }
  sleep 1
}
case "${MEASURE:-all}" in *all*|*idle*) run idle 60 ;; esac
case "${MEASURE:-all}" in *all*|*scan*)
  run scan 400 --measure-root "$data" --measure-cache "$work/index"
  run cached 120 --measure-cache "$work/index" ;; esac
case "${MEASURE:-all}" in *all*|*wide*)
  mkdir -p "$work/wide/Folder"
  python3 - "$work/wide/Folder" <<'P'
import os,sys
for i in range(100000):os.close(os.open(f"{sys.argv[1]}/File {i*7919%100003} report.txt",os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o600))
P
  run wide 120 --measure-root "$work/wide" ;; esac
