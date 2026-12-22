#!/usr/bin/env bash
set -euo pipefail

MIN_OS="${MIN_OS:-14.0}"

[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo "usage: verify-binary.sh <file> [swift|c]"; exit 2; }
bin="$1"
kind="${2:-c}"
[ -f "$bin" ] || { echo "missing file: $bin"; exit 1; }

case "$kind" in
  swift) allow='__Z|__swift_FORCE_LOAD_|external _\$s|external __availability_version_check |external _dispatch_once_f |external ____chkstk_darwin |external _swift_coroFrameAlloc ' ;;
  c) allow='__Z|__swift_FORCE_LOAD_' ;;
  *) echo "unknown kind: $kind"; exit 2 ;;
esac

EXPECTED_ARCHS="arm64 x86_64"
file "$bin" | grep -q "Mach-O universal binary with 2 architectures" || { echo "not a universal (arm64 + x86_64) executable: $bin"; exit 1; }
archs="$(lipo -archs "$bin" 2>/dev/null | tr ' ' '\n' | LC_ALL=C sort | xargs || true)"
[ "$archs" = "$EXPECTED_ARCHS" ] || { echo "unexpected architectures '$archs' in $bin"; exit 1; }
for arch in $EXPECTED_ARCHS; do
  file -b "$bin" | grep -q "executable $arch" || { echo "the $arch slice of $bin is not an executable"; exit 1; }
  minos="$(vtool -arch "$arch" -show-build "$bin" | awk '/minos/ {print $2}')"
  [ "$minos" = "$MIN_OS" ] || { echo "minos $minos for the $arch slice of $bin"; exit 1; }
done
weak="$(nm -m "$bin" | grep "(undefined) weak external" | grep -vE "$allow" || true)"
[ -z "$weak" ] || { echo "weak imports newer than macOS $MIN_OS in $bin:"; echo "$weak"; exit 1; }
paths="$(strings -a "$bin" | grep -E '/Users/|/home/|/var/folders/|/private/tmp/' | head -3 || true)"
[ -z "$paths" ] || { echo "build path embedded in $bin:"; echo "$paths"; exit 1; }
foreign="$(otool -L "$bin" | awk '/^\t/ {print $1}' | grep -vE "^(/usr/lib/|/System/Library/)" || true)"
[ -z "$foreign" ] || { echo "non-system library in $bin: $foreign"; exit 1; }
codesign --verify --strict "$bin" || { echo "signature invalid: $bin"; exit 1; }
echo "verified $bin: arm64 + x86_64, macOS $MIN_OS, no new weak imports, system libraries only, signature valid"
