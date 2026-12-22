#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="MFC Desk"
LAUNCH_SECONDS=15
REPORTS="$HOME/Library/Logs/DiagnosticReports"

[ "$#" -eq 2 ] || { echo "usage: smoke-dmg.sh <dmg> <manifest>"; exit 2; }
DMG="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
MANIFEST="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
[ -f "$DMG" ] || { echo "missing dmg: $DMG"; exit 1; }
[ -s "$MANIFEST" ] || { echo "missing manifest: $MANIFEST"; exit 1; }
for need in "$ROOT/scripts/make-dmg.sh" "$ROOT/scripts/verify-binary.sh" "$ROOT/native/tests/make_raster.py" "$ROOT/native/tests/expected/brlaser-smoke.sha256"; do
  [ -f "$need" ] || { echo "missing input: $need"; exit 1; }
done
command -v python3 > /dev/null || { echo "python3 is required"; exit 1; }

WORK="$(mktemp -d)"
MNT=""
PID=""

cleanup() {
  local rc=$?
  if [ -n "$PID" ] && kill -0 "$PID" 2> /dev/null; then
    kill "$PID" 2> /dev/null || true
    wait "$PID" 2> /dev/null || true
  fi
  if [ -n "$MNT" ] && [ -d "$MNT" ]; then
    hdiutil detach "$MNT" -force > /dev/null 2>&1 || true
    rmdir "$MNT" 2> /dev/null || true
  fi
  rm -rf "$WORK"
  exit "$rc"
}
trap cleanup EXIT

reports() {
  { ls "$REPORTS"/"$APP_NAME"*.ips 2> /dev/null || true; } | LC_ALL=C sort
}

echo "== verify image"
MFC_MANIFEST="$MANIFEST" "$ROOT/scripts/make-dmg.sh" --verify-dmg "$DMG"

echo "== copy app out of the image"
MNT="$(mktemp -d)"
hdiutil attach "$DMG" -readonly -nobrowse -noautoopen -mountpoint "$MNT" > /dev/null
[ -d "$MNT/$APP_NAME.app" ] || { echo "app missing from mounted image"; exit 1; }
ditto --noqtn "$MNT/$APP_NAME.app" "$WORK/$APP_NAME.app"
hdiutil detach "$MNT" > /dev/null
rmdir "$MNT"
MNT=""
APP="$WORK/$APP_NAME.app"

echo "== host"
sw_vers
echo "machine: $(uname -m)"

echo "== bundled filter"
PPD="$APP/Contents/Resources/setup/Brother-MFC-7360N-MFCDesk.ppd"
[ -f "$PPD" ] || { echo "missing bundled PPD"; exit 1; }
python3 -I "$ROOT/native/tests/make_raster.py" "$WORK/smoke.ras"
PPD="$PPD" "$APP/Contents/Helpers/rastertobrlaser" 1 user title 1 "" "$WORK/smoke.ras" > "$WORK/smoke.prn" 2> "$WORK/smoke.err" || { echo "rastertobrlaser failed"; cat "$WORK/smoke.err"; exit 1; }
got="$(shasum -a 256 "$WORK/smoke.prn" | awk '{print $1}')"
want="$(tr -d '[:space:]' < "$ROOT/native/tests/expected/brlaser-smoke.sha256")"
[ "$got" = "$want" ] || { echo "filter output hash $got differs from $want"; exit 1; }
echo "filter output matches the expected hash"

echo "== bundled command filter"
"$APP/Contents/Helpers/commandtobrpjl" 1 user title 1 "" /dev/null || { echo "commandtobrpjl failed"; exit 1; }
echo "commandtobrpjl exited 0"

echo "== launch"
BEFORE="$(reports)"
"$APP/Contents/MacOS/$APP_NAME" > /dev/null 2>&1 &
PID=$!
sleep "$LAUNCH_SECONDS"
kill -0 "$PID" 2> /dev/null || { echo "$APP_NAME exited within $LAUNCH_SECONDS s"; PID=""; exit 1; }
kill "$PID" 2> /dev/null || true
wait "$PID" 2> /dev/null || true
PID=""
AFTER="$(reports)"
NEW="$(comm -13 <(printf '%s\n' "$BEFORE") <(printf '%s\n' "$AFTER") | grep -v '^$' || true)"
[ -z "$NEW" ] || { echo "new crash report:"; echo "$NEW"; exit 1; }
echo "$APP_NAME stayed alive for $LAUNCH_SECONDS s and left no crash report"

echo "smoke passed: $DMG"
