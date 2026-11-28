#!/usr/bin/env bash
set -euo pipefail

MIN_OS="${MIN_OS:-26.0}"

[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo "usage: verify-binary.sh <file> [swift|c]"; exit 2; }
bin="$1"
kind="${2:-c}"
[ -f "$bin" ] || { echo "missing file: $bin"; exit 1; }

case "$kind" in
  swift) allow='__Z|__swift_FORCE_LOAD_|external _\$s|external __availability_version_check |external _dispatch_once_f ' ;;
  c) allow='__Z|__swift_FORCE_LOAD_' ;;
  *) echo "unknown kind: $kind"; exit 2 ;;
esac

file "$bin" | grep -q "Mach-O 64-bit executable arm64" || { echo "not a thin arm64 executable: $bin"; exit 1; }
archs="$(lipo -archs "$bin" 2>/dev/null || true)"
[ "$archs" = "arm64" ] || { echo "unexpected architectures '$archs' in $bin"; exit 1; }
minos="$(vtool -show-build "$bin" | awk '/minos/ {print $2}')"
[ "$minos" = "$MIN_OS" ] || { echo "minos $minos for $bin"; exit 1; }
weak="$(nm -m "$bin" | grep "(undefined) weak external" | grep -vE "$allow" || true)"
[ -z "$weak" ] || { echo "weak imports newer than macOS $MIN_OS in $bin:"; echo "$weak"; exit 1; }
foreign="$(otool -L "$bin" | tail -n +2 | awk '{print $1}' | grep -vE "^(/usr/lib/|/System/Library/)" || true)"
[ -z "$foreign" ] || { echo "non-system library in $bin: $foreign"; exit 1; }
codesign --verify --strict "$bin" || { echo "signature invalid: $bin"; exit 1; }
echo "verified $bin: arm64, macOS $MIN_OS, no new weak imports, system libraries only, signature valid"
