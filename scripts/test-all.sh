#!/usr/bin/env bash
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRATCH="${SCRATCH_PATH:-$ROOT/build/swift-tests}"
REPORT_DIR="${COVERAGE_REPORT_DIR:-$ROOT/build/reports}"
LOG_DIR="$(mktemp -d)"
trap 'rm -rf "$LOG_DIR"' EXIT
mkdir -p "$REPORT_DIR"
if [ -z "${SDKROOT:-}" ] && [ -s "$ROOT/build/sdk-root" ]; then
  export SDKROOT="$(cat "$ROOT/build/sdk-root")"
fi

NATIVE_BINARIES=(mfc7360n-scan rastertobrlaser)

failed=()
adf_skips=0

ADF_SKIP_NAME="replay-adf-2sheet"

record_skips() {
  local name="$1" log="$2" line
  while IFS= read -r line; do
    if [ "$name" = test-native ] && printf '%s' "$line" | grep -qE "^SKIP +$ADF_SKIP_NAME:"; then
      adf_skips=$((adf_skips + 1))
      echo "NOTE: named skip accepted in $name: $ADF_SKIP_NAME"
    elif [ "$name" = test-native ] && printf '%s' "$line" | grep -qE '^passed [0-9]+, failed [0-9]+, skipped [0-9]+$'; then
      :
    else
      echo "SKIPPED (not allowed) in $name: $line"
      failed+=("$name: skipped test")
    fi
  done < <(grep -iE '(^|[^[:alnum:]_])skip(ped|s)?([^[:alnum:]_]|$)' "$log" | grep -viE '(with|,) 0 (tests? )?skipped|0 skipped' || true)
}

step() {
  local name="$1"
  shift
  echo "=== $name"
  local log="$LOG_DIR/$(echo "$name" | tr -c 'A-Za-z0-9' '_').log"
  local rc=0
  "$@" 2>&1 | tee "$log"
  rc=${PIPESTATUS[0]}
  if [ "$rc" -ne 0 ]; then
    echo "FAILED: $name (exit $rc)"
    failed+=("$name")
  fi
  record_skips "$name" "$log"
}

require_script() {
  if [ ! -f "$ROOT/scripts/$1" ]; then
    echo "MISSING: scripts/$1"
    failed+=("missing scripts/$1")
    return 1
  fi
  if [ ! -x "$ROOT/scripts/$1" ]; then
    echo "NOT EXECUTABLE: scripts/$1"
    failed+=("not executable scripts/$1")
    return 1
  fi
}

for s in check-public.sh test-setup.sh test-native.sh verify-binary.sh coverage.sh test-coverage.sh; do
  require_script "$s" || true
done

verify_all_binaries() {
  local rc=0 b
  for b in "${NATIVE_BINARIES[@]}"; do
    if [ ! -f "$ROOT/build/native/$b" ]; then
      echo "missing native binary: build/native/$b"
      rc=1
      continue
    fi
    "$ROOT/scripts/verify-binary.sh" "$ROOT/build/native/$b" || rc=1
  done
  return $rc
}

[ -x "$ROOT/scripts/check-public.sh" ] && step "check-public" "$ROOT/scripts/check-public.sh"
[ -x "$ROOT/scripts/test-coverage.sh" ] && step "coverage self-test" "$ROOT/scripts/test-coverage.sh"

step "swift test" env MFC_SCAN_HELPER="$ROOT/build/native/mfc7360n-scan" swift test --build-system native --package-path "$ROOT/app" --scratch-path "$SCRATCH" --enable-code-coverage

[ -x "$ROOT/scripts/coverage.sh" ] && step "coverage gates" "$ROOT/scripts/coverage.sh" --scratch-path "$SCRATCH" --report "$REPORT_DIR/coverage.txt"
[ -x "$ROOT/scripts/test-setup.sh" ] && step "test-setup" "$ROOT/scripts/test-setup.sh"
[ -x "$ROOT/scripts/test-native.sh" ] && step "test-native" "$ROOT/scripts/test-native.sh"
[ -x "$ROOT/scripts/verify-binary.sh" ] && step "verify-binary" verify_all_binaries

echo
echo "named ADF-trace skips accepted: $adf_skips"
if [ "${#failed[@]}" -gt 0 ]; then
  echo "test-all: FAILED"
  printf '  %s\n' "${failed[@]}"
  exit 1
fi
echo "test-all: all suites passed"
