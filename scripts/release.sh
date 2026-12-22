#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ALLOWED_SKIP="replay-adf-2sheet"
ALLOW_ADF_SKIP=0

usage() {
  echo "usage: release.sh [--skip-adf-trace] <version>"
  exit 2
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --skip-adf-trace) ALLOW_ADF_SKIP=1; shift ;;
    -*) usage ;;
    *) break ;;
  esac
done
[ "$#" -eq 1 ] || usage
VERSION="$1"
printf '%s\n' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || { echo "version must look like 1.2.3"; exit 2; }

WORK="$ROOT/build/release-$VERSION"
DIST="$ROOT/dist"
DMG_NAME="MFC-Desk-$VERSION-universal.dmg"
SRC_NAME="MFC-Desk-$VERSION-source-with-third-party.tar.xz"
TESTLOG="$ROOT/build/release-$VERSION-test-all.log"
SOURCE_DATE_EPOCH=""
export MFC_REQUIRE_ALL_SLICES=1

gate() {
  local number="$1" label="$2" rc
  shift 2
  echo
  echo "== gate $number: $label"
  set +e
  ( set -e; "$@" )
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    echo "RELEASE STOPPED: gate $number failed ($label)"
    exit 1
  fi
}

g_clean_tree() {
  git -C "$ROOT" rev-parse --is-inside-work-tree > /dev/null
  local dirty
  dirty="$(git -C "$ROOT" status --porcelain --untracked-files=all)"
  [ -z "$dirty" ] || { echo "uncommitted or untracked changes:"; echo "$dirty"; return 1; }
  git -C "$ROOT" rev-parse --verify HEAD > /dev/null
  local plist_version
  plist_version="$(plutil -extract CFBundleShortVersionString raw "$ROOT/app/AppResources/Info.plist")"
  [ "$plist_version" = "$VERSION" ] || { echo "Info.plist version $plist_version differs from $VERSION"; return 1; }
  grep -Eq "^## \[?$VERSION\]?( |\$)" "$ROOT/CHANGELOG.md" || { echo "CHANGELOG.md has no entry for $VERSION"; return 1; }
}

g_export() {
  rm -rf "$WORK"
  mkdir -p "$WORK"
  git -C "$ROOT" archive HEAD | tar -x -C "$WORK"
  [ -x "$WORK/scripts/build-native.sh" ] || { echo "export is missing scripts"; return 1; }
}

g_check_public() { "$WORK/scripts/check-public.sh"; }
g_fetch() { "$WORK/scripts/fetch-sources.sh"; }

g_native() {
  "$WORK/scripts/build-native.sh"
  local file
  for file in mfc7360n-scan rastertobrlaser Brother-MFC-7360N-MFCDesk.ppd; do
    [ -f "$WORK/build/native/$file" ] || { echo "native build did not produce $file"; return 1; }
  done
}

g_tests() {
  mkdir -p "$(dirname "$TESTLOG")"
  set -o pipefail
  "$WORK/scripts/test-all.sh" 2>&1 | tee "$TESTLOG"
  local skips name
  skips="$(grep -E '^SKIP ' "$TESTLOG" || true)"
  if [ -n "$skips" ]; then
    while IFS= read -r line; do
      name="$(printf '%s\n' "$line" | awk '{print $2}' | tr -d ':')"
      if [ "$name" != "$ALLOWED_SKIP" ] || [ "$ALLOW_ADF_SKIP" -ne 1 ]; then
        echo "skipped test not allowed: $line"
        return 1
      fi
    done <<< "$skips"
  fi
}

g_app() {
  "$WORK/scripts/make-app.sh"
  [ -d "$WORK/build/app/MFC Desk.app" ] || { echo "no app bundle"; return 1; }
  [ -s "$WORK/build/app/MANIFEST.txt" ] || { echo "no manifest"; return 1; }
}

g_dmg() {
  export SOURCE_DATE_EPOCH
  "$WORK/scripts/make-dmg.sh"
  [ -f "$WORK/dist/$DMG_NAME" ] || { echo "no dmg"; return 1; }
}

g_source() {
  export SOURCE_DATE_EPOCH
  THIRD_PARTY_DIR="$WORK/third_party" DIST_DIR="$WORK/dist" "$ROOT/scripts/make-source-archive.sh" "$VERSION"
  [ -f "$WORK/dist/$SRC_NAME" ] || { echo "no source archive"; return 1; }
}

g_sums() {
  (cd "$WORK/dist" && shasum -a 256 "$DMG_NAME" "$SRC_NAME" > SHA256SUMS)
  mkdir -p "$DIST"
  rm -f "$DIST/$DMG_NAME" "$DIST/$SRC_NAME" "$DIST/SHA256SUMS" "$DIST/MFC-Desk-$VERSION-MANIFEST.txt"
  cp "$WORK/dist/$DMG_NAME" "$WORK/dist/$SRC_NAME" "$WORK/dist/SHA256SUMS" "$WORK/dist/MFC-Desk-$VERSION-MANIFEST.txt" "$DIST/"
  (cd "$DIST" && shasum -a 256 -c SHA256SUMS)
}

gate 1 "clean tree, version consistency, export of HEAD" g_clean_tree
SOURCE_DATE_EPOCH="$(git -C "$ROOT" log -1 --format=%ct HEAD)"
gate 1 "export of HEAD" g_export
gate 2 "check-public" g_check_public
gate 3 "fetch-sources" g_fetch
gate 4 "build-native" g_native
gate 5 "test-all (tests, coverage gates, setup and native suites)" g_tests
gate 6 "make-app (bundle, catalogs, signing, binary verification)" g_app
gate 7 "make-dmg (image, mounted copy verification)" g_dmg
gate 8 "make-source-archive" g_source
gate 9 "SHA256SUMS" g_sums

cat <<OUT

All gates passed. Assets are in $DIST:
  $DMG_NAME
  $SRC_NAME
  SHA256SUMS

Nothing was committed, tagged, pushed or uploaded. After the hardware checklist, run these yourself:

  git tag v$VERSION
  git push origin main
  git push origin v$VERSION
  gh release create v$VERSION --title "MFC Desk $VERSION" --notes-file docs/release-notes-$VERSION.md \\
    "$DIST/$DMG_NAME" "$DIST/SHA256SUMS" "$DIST/$SRC_NAME"
OUT
