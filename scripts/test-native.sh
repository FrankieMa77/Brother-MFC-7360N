#!/usr/bin/env bash
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/native"
TESTOUT="$ROOT/build/native-test"
TESTS="$ROOT/native/tests"
WORK="$ROOT/build/native-test/work"
HELPER="$OUT/mfc7360n-scan"
REPLAY="$TESTOUT/mfc7360n-scan-replay"
PPD="$OUT/Brother-MFC-7360N-MFCDesk.ppd"
CHECKER="$TESTS/check_stream.py"
TWICE=0
PASSED=0
FAILED=0
SKIPPED=0

[ "${1:-}" != "--twice" ] || { TWICE=1; shift; }
[ "$#" -eq 0 ] || { echo "usage: test-native.sh [--twice]"; exit 2; }

SLICE=""
RUN=()

pass() { echo "PASS  $1${SLICE:+ [$SLICE]}"; PASSED=$((PASSED + 1)); }
fail() { echo "FAIL  $1${SLICE:+ [$SLICE]}${2:+: $2}"; FAILED=$((FAILED + 1)); }
skip() { echo "SKIP  $1: $2"; SKIPPED=$((SKIPPED + 1)); }

expect_exit() {
  local name="$1" want="$2"
  shift 2
  "$@" > /dev/null 2>&1
  local got=$?
  if [ "$got" = "$want" ]; then pass "$name"; else fail "$name" "exit $got, wanted $want"; fi
}

ARCHS=(arm64 x86_64)
RUNNABLE=()
for arch in "${ARCHS[@]}"; do
  if arch "-$arch" /usr/bin/true 2> /dev/null; then
    RUNNABLE+=("$arch")
  elif [ "${MFC_REQUIRE_ALL_SLICES:-0}" = 1 ]; then
    fail "slice $arch is executable on this Mac" "MFC_REQUIRE_ALL_SLICES=1"
  else
    echo "NOTE: native tests not run for $arch"
  fi
done
FIRST_SLICE="${RUNNABLE[0]:-}"

for_slices() {
  local fn="$1" slice
  shift
  for slice in ${RUNNABLE[@]+"${RUNNABLE[@]}"}; do
    SLICE="$slice"
    RUN=(arch "-$slice")
    "$fn" "$@"
  done
  SLICE=""
  RUN=()
}

for required in "$HELPER" "$REPLAY" "$OUT/rastertobrlaser" "$TESTOUT/brdecode" "$PPD"; do
  [ -e "$required" ] || { echo "missing $required; run scripts/build-native.sh first"; exit 1; }
done
rm -rf "$WORK"
mkdir -p "$WORK"

protocol_tests() {
  "${RUN[@]}" "$HELPER" selftest > "$WORK/selftest.bin" 2> "$WORK/selftest.err"
  [ $? -eq 0 ] && pass "selftest exits 0" || fail "selftest exits 0"
  [ ! -s "$WORK/selftest.err" ] && pass "selftest writes nothing to stderr" || fail "selftest writes nothing to stderr"
  if python3 -I "$CHECKER" "$WORK/selftest.bin" --selftest; then pass "selftest stream valid (independent checker)"; else fail "selftest stream valid (independent checker)"; fi

  head -c 100 "$WORK/selftest.bin" > "$WORK/truncated.bin"
  python3 -I "$CHECKER" "$WORK/truncated.bin" --selftest 2> /dev/null && fail "checker rejects truncated stream" || pass "checker rejects truncated stream"
  sed 's/^F 2$/F 3/' "$WORK/selftest.bin" > "$WORK/badcount.bin" 2> /dev/null
  python3 -I "$CHECKER" "$WORK/badcount.bin" --selftest 2> /dev/null && fail "checker rejects wrong page count" || pass "checker rejects wrong page count"

  expect_exit "no arguments exit 2" 2 "${RUN[@]}" "$HELPER"
  expect_exit "unknown subcommand exit 2" 2 "${RUN[@]}" "$HELPER" bogus
  expect_exit "probe with argument exit 2" 2 "${RUN[@]}" "$HELPER" probe extra
  expect_exit "selftest unknown option exit 2" 2 "${RUN[@]}" "$HELPER" selftest --fast
  expect_exit "scan without options exit 2" 2 "${RUN[@]}" "$HELPER" scan
  expect_exit "scan missing resolution exit 2" 2 "${RUN[@]}" "$HELPER" scan --source flatbed --mode gray
  expect_exit "scan bad source exit 2" 2 "${RUN[@]}" "$HELPER" scan --source tray --mode gray --resolution 150
  expect_exit "scan bad mode exit 2" 2 "${RUN[@]}" "$HELPER" scan --source flatbed --mode sepia --resolution 150
  expect_exit "scan bad resolution exit 2" 2 "${RUN[@]}" "$HELPER" scan --source flatbed --mode gray --resolution abc
  expect_exit "scan resolution out of range exit 2" 2 "${RUN[@]}" "$HELPER" scan --source flatbed --mode gray --resolution 99999
  expect_exit "scan area with three values exit 2" 2 "${RUN[@]}" "$HELPER" scan --source flatbed --mode gray --resolution 150 --area 1,2,3
  expect_exit "scan area with zero size exit 2" 2 "${RUN[@]}" "$HELPER" scan --source flatbed --mode gray --resolution 150 --area 0,0,0,10
  expect_exit "scan repeated option exit 2" 2 "${RUN[@]}" "$HELPER" scan --source flatbed --source adf --mode gray --resolution 150

  local started ended code
  started=$(date +%s)
  "${RUN[@]}" "$HELPER" probe > /dev/null 2>&1
  code=$?
  ended=$(date +%s)
  if [ "$code" = 10 ] && [ $((ended - started)) -lt 5 ]; then pass "probe without device exits 10 within 5 s"; else fail "probe without device exits 10 within 5 s" "exit $code after $((ended - started)) s"; fi

  mkdir -p "$WORK/emptyconf"
  SANE_CONFIG_DIR="$WORK/emptyconf" "${RUN[@]}" "$HELPER" probe > /dev/null 2>&1
  [ $? -eq 10 ] && pass "probe with SANE_CONFIG_DIR set to an empty directory exits 10" || fail "probe with SANE_CONFIG_DIR set to an empty directory exits 10"

  "${RUN[@]}" "$HELPER" selftest --slow > /dev/null 2>&1 &
  local pid=$!
  sleep 0.7
  kill -TERM "$pid"
  wait "$pid"
  [ $? -eq 14 ] && pass "SIGTERM during selftest --slow exits 14" || fail "SIGTERM during selftest --slow exits 14"

  "${RUN[@]}" "$HELPER" selftest --slow > /dev/null 2>&1 &
  pid=$!
  sleep 0.7
  kill -INT "$pid"
  wait "$pid"
  [ $? -eq 14 ] && pass "SIGINT during selftest --slow exits 14" || fail "SIGINT during selftest --slow exits 14"

  "${RUN[@]}" "$HELPER" selftest >&- 2> /dev/null
  [ $? -eq 15 ] && pass "closed stdout exits 15" || fail "closed stdout exits 15"
}

smoke_test() {
  local label="$1"
  python3 -I "$TESTS/make_raster.py" "$WORK/smoke.ras"
  PPD="$PPD" "${RUN[@]}" "$OUT/rastertobrlaser" 1 user title 1 "" "$WORK/smoke.ras" > "$WORK/smoke.prn" 2> "$WORK/smoke.err"
  local got want
  got="$(shasum -a 256 "$WORK/smoke.prn" | awk '{print $1}')"
  want="$(tr -d '[:space:]' < "$TESTS/expected/brlaser-smoke.sha256")"
  if [ "$got" = "$want" ]; then pass "brlaser smoke hash matches ($label)"; else fail "brlaser smoke hash matches ($label)" "$got != $want"; fi
  rm -rf "$WORK/decode"
  mkdir -p "$WORK/decode"
  (cd "$WORK/decode" && "${RUN[@]}" "$TESTOUT/brdecode" < "$WORK/smoke.prn" > /dev/null 2>&1)
  if [ -f "$WORK/decode/page-1.pbm" ] && [ -f "$WORK/decode/page-2.pbm" ] && [ ! -f "$WORK/decode/page-3.pbm" ] &&
     [ "$(head -c 12 "$WORK/decode/page-1.pbm" | tr '\n' ' ')" = "P4 4960 480 " ] &&
     [ "$(head -c 12 "$WORK/decode/page-2.pbm" | tr '\n' ' ')" = "P4 4960 480 " ]; then
    pass "brdecode parses the filter output as two 4960x480 pages ($label)"
  else
    fail "brdecode parses the filter output as two 4960x480 pages ($label)"
  fi
}

ppd_tests() {
  grep -qxF '*cupsFilter: "application/vnd.cups-raster 33 /Library/Printers/MFCDesk/Filter/rastertobrlaser"' "$PPD" && pass "PPD has absolute raster filter line" || fail "PPD has absolute raster filter line"
  grep -qxF '*cupsFilter: "application/vnd.cups-command 0 /Library/Printers/MFCDesk/Filter/commandtobrpjl"' "$PPD" && pass "PPD has command filter line" || fail "PPD has command filter line"
  grep -qxF '*cupsCommands: "ReportLevels ReportStatus"' "$PPD" && pass "PPD has cupsCommands" || fail "PPD has cupsCommands"
  cupstestppd -I filters "$PPD" > /dev/null 2>&1 && pass "cupstestppd passes" || fail "cupstestppd passes"
}

negative_binary_tests() {
  local sdk dir
  sdk="$(cat "$ROOT/build/sdk-root")"
  dir="$WORK/neg"
  mkdir -p "$dir"
  printf 'int main(void) { return 0; }\n' > "$dir/ok.c"
  printf 'const char *mfc_path(void) { return "/Us" "ers/x/build"; }\nint main(void) { return mfc_path()[0] == 0; }\n' > "$dir/path.c"
  printf 'int mfc_value(void) { return 7; }\n' > "$dir/lib.c"
  printf 'int mfc_value(void);\nint main(void) { return mfc_value() == 7 ? 0 : 1; }\n' > "$dir/dep.c"
  printf 'extern void mfc_newer_api(void) __attribute__((weak_import));\nint main(void) { if (mfc_newer_api) mfc_newer_api(); return 0; }\n' > "$dir/weak.c"
  local base=(cc -isysroot "$sdk") name
  local uni=(-arch arm64 -arch x86_64)
  "${base[@]}" "${uni[@]}" -mmacosx-version-min=14.0 "$dir/ok.c" -o "$dir/good" 2> /dev/null
  "${base[@]}" -arch arm64 -mmacosx-version-min=14.0 "$dir/ok.c" -o "$dir/thin" 2> /dev/null
  "${base[@]}" -arch arm64 -mmacosx-version-min=13.0 "$dir/ok.c" -o "$dir/oldmin-arm64" 2> /dev/null
  "${base[@]}" -arch x86_64 -mmacosx-version-min=14.0 "$dir/ok.c" -o "$dir/oldmin-x86_64" 2> /dev/null
  "${base[@]}" "${uni[@]}" -mmacosx-version-min=26.0 "$dir/ok.c" -o "$dir/newmin" 2> /dev/null
  "${base[@]}" "${uni[@]}" -mmacosx-version-min=14.0 "$dir/path.c" -o "$dir/path" 2> /dev/null
  lipo -create "$dir/oldmin-arm64" "$dir/oldmin-x86_64" -output "$dir/oldmin" 2> /dev/null
  "${base[@]}" "${uni[@]}" -mmacosx-version-min=14.0 -dynamiclib "$dir/lib.c" -install_name "$dir/libmfc.dylib" -o "$dir/libmfc.dylib" 2> /dev/null
  "${base[@]}" "${uni[@]}" -mmacosx-version-min=14.0 "$dir/dep.c" "$dir/libmfc.dylib" -o "$dir/foreign" 2> /dev/null
  "${base[@]}" "${uni[@]}" -mmacosx-version-min=14.0 -Wl,-undefined,dynamic_lookup "$dir/weak.c" -o "$dir/weak" 2> /dev/null
  for name in good thin oldmin newmin foreign weak path; do
    [ ! -f "$dir/$name" ] || codesign --force --sign - --timestamp=none "$dir/$name" 2> /dev/null
  done
  "$ROOT/scripts/verify-binary.sh" "$dir/good" c > /dev/null 2>&1 && pass "verify-binary accepts a clean crafted binary" || fail "verify-binary accepts a clean crafted binary"
  for name in thin oldmin newmin foreign weak path; do
    if [ ! -f "$dir/$name" ]; then fail "verify-binary rejects $name" "crafted binary was not built"; continue; fi
    if "$ROOT/scripts/verify-binary.sh" "$dir/$name" c > "$dir/$name.out" 2>&1; then fail "verify-binary rejects $name" "accepted"; else pass "verify-binary rejects $name ($(head -1 "$dir/$name.out" | cut -c1-60))"; fi
  done
  "$ROOT/scripts/verify-binary.sh" "$dir/good" bogus > /dev/null 2>&1
  [ $? -eq 2 ] && pass "verify-binary rejects an unknown kind with exit 2" || fail "verify-binary rejects an unknown kind with exit 2"
}

binary_tests() {
  local bin
  for bin in "$HELPER" "$OUT/rastertobrlaser" "$REPLAY" "$TESTOUT/brdecode"; do
    "$ROOT/scripts/verify-binary.sh" "$bin" c > /dev/null 2>&1 && pass "verify-binary $(basename "$bin")" || fail "verify-binary $(basename "$bin")"
  done
  if [ "$(find "$OUT/licenses" -type f | wc -l | tr -d ' ')" -ge 7 ]; then pass "license files collected"; else fail "license files collected"; fi
}

replay_tests() {
  MFC_USB_REPLAY="$TESTS/synthetic-trace/probe.xml" "${RUN[@]}" "$REPLAY" probe > "$WORK/replay-probe.json" 2> "$WORK/replay-probe.err"
  if [ $? -eq 0 ] && python3 -I -c '
import json, sys
data = json.load(open(sys.argv[1]))
assert "MFC-7360N" in data["device"]
assert data["sources"] == ["flatbed", "adf"]
assert data["modes"] == ["color", "gray", "lineart"]
assert data["maxAreaMm"] == {"width": 209.0, "height": 290.0}
assert 600 in data["resolutions"]
' "$WORK/replay-probe.json"; then
    pass "replay helper replays the synthetic probe trace"
  else
    fail "replay helper replays the synthetic probe trace"
  fi
  "${RUN[@]}" "$HELPER" probe > /dev/null 2>&1
  MFC_USB_REPLAY="$TESTS/synthetic-trace/probe.xml" "${RUN[@]}" "$HELPER" probe > /dev/null 2>&1
  [ $? -eq 10 ] && pass "shipped helper ignores replay variables" || fail "shipped helper ignores replay variables"

  local name args trace expected
  for name in gray-flatbed adf-2sheet; do
    trace="$TESTS/usb-traces/$name.xml"
    expected="$TESTS/usb-traces/$name.expected"
    if [ ! -f "$trace" ] || [ ! -f "$expected" ]; then
      [ "$SLICE" = "$FIRST_SLICE" ] || continue
      skip "replay-$name" "no recorded trace in native/tests/usb-traces (see native/tests/README-traces.md)"
      continue
    fi
    args="$(grep '^args ' "$expected" | cut -d' ' -f2-)"
    # shellcheck disable=SC2086
    MFC_USB_REPLAY="$trace" "${RUN[@]}" "$REPLAY" scan $args > "$WORK/replay-$name.bin" 2> "$WORK/replay-$name.err"
    if [ $? -eq 0 ] && python3 -I "$CHECKER" "$WORK/replay-$name.bin" --compare "$expected"; then
      pass "replay-$name pages, dimensions and pixel hashes match"
    else
      fail "replay-$name pages, dimensions and pixel hashes match"
    fi
  done
}

for_slices protocol_tests
ppd_tests
binary_tests
negative_binary_tests
for_slices smoke_test "first build"
for_slices replay_tests

if [ "$TWICE" = 1 ]; then
  echo "rebuilding from a clean build directory"
  "$ROOT/scripts/build-native.sh" --clean > "$WORK/../rebuild.log" 2>&1 || { echo "rebuild failed"; exit 1; }
  rm -rf "$WORK"
  mkdir -p "$WORK"
  for_slices smoke_test "second clean build"
fi

echo "passed $PASSED, failed $FAILED, skipped $SKIPPED"
[ "$FAILED" -eq 0 ]
