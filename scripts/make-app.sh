#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="MFC Desk"
RES_SRC="$ROOT/app/AppResources"
BUILD="$ROOT/build"
NATIVE="$BUILD/native"
APP="$BUILD/app/$APP_NAME.app"
ICON_DIR="$BUILD/app-icon"
MIN_OS="14.0"

if [ -z "${DEVELOPER_DIR:-}" ] && [ -d "$HOME/Applications/Xcode.app/Contents/Developer" ]; then
  export DEVELOPER_DIR="$HOME/Applications/Xcode.app/Contents/Developer"
fi

pick_sdk() {
  local candidate
  for candidate in "${SDKROOT:-}" \
    "$(xcrun --sdk macosx26.5 --show-sdk-path 2>/dev/null || true)" \
    "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"; do
    if [ -n "$candidate" ] && [ -f "$candidate/SDKSettings.plist" ]; then
      case "$(plutil -extract Version raw "$candidate/SDKSettings.plist")" in
        26.*) echo "$candidate"; return ;;
      esac
    fi
  done
  echo "no macOS 26.x SDK found; set SDKROOT" >&2
  exit 1
}

need() { [ -f "$1" ] || { echo "missing input: $1"; exit 1; }; }

need "$RES_SRC/Info.plist"
need "$RES_SRC/setup/setup.sh"
need "$RES_SRC/setup/version"
need "$NATIVE/mfc7360n-scan"
need "$NATIVE/rastertobrlaser"
need "$NATIVE/Brother-MFC-7360N-MFCDesk.ppd"
[ -d "$NATIVE/licenses" ] || { echo "missing input: $NATIVE/licenses"; exit 1; }
need "$ROOT/LICENSE"
need "$ROOT/THIRD-PARTY-NOTICES.md"

plutil -lint "$RES_SRC/Info.plist" > /dev/null
if grep -qE 'NSBonjourServices|NSLocalNetworkUsageDescription' "$RES_SRC/Info.plist"; then
  echo "Info.plist must not declare Bonjour or local network keys"
  exit 1
fi
[ "$(plutil -extract CFBundleIdentifier raw "$RES_SRC/Info.plist")" = "io.github.frankiema77.mfcdesk" ] || { echo "unexpected bundle identifier"; exit 1; }
[ "$(plutil -extract LSMinimumSystemVersion raw "$RES_SRC/Info.plist")" = "$MIN_OS" ] || { echo "unexpected minimum system version"; exit 1; }

export SDKROOT="$(pick_sdk)"
cd "$ROOT/app"
SCRATCH_ARGS=()
[ -z "${MFC_SCRATCH:-}" ] || SCRATCH_ARGS=(--scratch-path "$MFC_SCRATCH")
SLICE_DIR="$BUILD/app-slices"
rm -rf "$SLICE_DIR"
mkdir -p "$SLICE_DIR"
for arch in arm64 x86_64; do
  swift build -c release --build-system native --arch "$arch" ${SCRATCH_ARGS[@]+"${SCRATCH_ARGS[@]}"}
  bin_dir="$(swift build -c release --build-system native --arch "$arch" --show-bin-path ${SCRATCH_ARGS[@]+"${SCRATCH_ARGS[@]}"})"
  for product in MFCDeskApp commandtobrpjl; do
    mkdir -p "$SLICE_DIR/$arch"
    cp "$bin_dir/$product" "$SLICE_DIR/$arch/$product"
  done
done
BIN_DIR="$SLICE_DIR/universal"
mkdir -p "$BIN_DIR"
for product in MFCDeskApp commandtobrpjl; do
  lipo -create "$SLICE_DIR/arm64/$product" "$SLICE_DIR/x86_64/$product" -output "$BIN_DIR/$product"
done
cd "$ROOT"

rm -rf "$ICON_DIR"
mkdir -p "$ICON_DIR"
swiftc -O "$RES_SRC/AppIconGenerator.swift" -o "$ICON_DIR/icongen"
"$ICON_DIR/icongen" "$ICON_DIR/AppIcon.iconset"
iconutil -c icns "$ICON_DIR/AppIcon.iconset" -o "$ICON_DIR/AppIcon.icns"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources/setup" "$APP/Contents/Resources/Licenses"
install -m 755 "$BIN_DIR/MFCDeskApp" "$APP/Contents/MacOS/$APP_NAME"
install -m 755 "$NATIVE/mfc7360n-scan" "$APP/Contents/Helpers/mfc7360n-scan"
install -m 755 "$NATIVE/rastertobrlaser" "$APP/Contents/Helpers/rastertobrlaser"
install -m 755 "$BIN_DIR/commandtobrpjl" "$APP/Contents/Helpers/commandtobrpjl"
install -m 644 "$RES_SRC/Info.plist" "$APP/Contents/Info.plist"
install -m 644 "$ICON_DIR/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
install -m 755 "$RES_SRC/setup/setup.sh" "$APP/Contents/Resources/setup/setup.sh"
install -m 644 "$RES_SRC/setup/version" "$APP/Contents/Resources/setup/version"
install -m 644 "$NATIVE/Brother-MFC-7360N-MFCDesk.ppd" "$APP/Contents/Resources/setup/Brother-MFC-7360N-MFCDesk.ppd"
install -m 644 "$ROOT/LICENSE" "$APP/Contents/Resources/Licenses/LICENSE"
install -m 644 "$ROOT/THIRD-PARTY-NOTICES.md" "$APP/Contents/Resources/Licenses/THIRD-PARTY-NOTICES.md"
for file in "$NATIVE"/licenses/*; do
  install -m 644 "$file" "$APP/Contents/Resources/Licenses/$(basename "$file")"
done
if [ -d "$ROOT/patches" ]; then
  for file in "$ROOT"/patches/*.patch; do
    install -m 644 "$file" "$APP/Contents/Resources/Licenses/$(basename "$file")"
  done
fi
[ "$(head -n 1 "$RES_SRC/setup/version")" = "$(plutil -extract CFBundleShortVersionString raw "$RES_SRC/Info.plist")" ] || { echo "setup/version differs from the Info.plist version"; exit 1; }
printf 'APPL????' > "$APP/Contents/PkgInfo"

keys() {
  for file in "$1"/*.strings; do
    echo "$(basename "$file")"
    plutil -convert xml1 -o - "$file" | grep '<key>' | sort
  done
}

check_strings() {
  for lang in en ru; do
    [ -d "$1/$lang.lproj" ] || { echo "missing $lang.lproj in $1"; exit 1; }
  done
  [ "$(keys "$1/en.lproj")" = "$(keys "$1/ru.lproj")" ] || { echo "en and ru keys differ in $1"; exit 1; }
  [ -n "$(keys "$1/en.lproj")" ] || { echo "no strings compiled in $1"; exit 1; }
}

for catalog in "$RES_SRC"/*.xcstrings; do
  xcrun xcstringstool compile --output-directory "$APP/Contents/Resources" "$catalog"
done
check_strings "$APP/Contents/Resources"

plutil -lint "$APP/Contents/Info.plist" > /dev/null

for helper in mfc7360n-scan rastertobrlaser commandtobrpjl; do
  codesign --force --sign - --timestamp=none "$APP/Contents/Helpers/$helper"
done
codesign --force --sign - --timestamp=none "$APP/Contents/MacOS/$APP_NAME"
codesign --force --sign - --timestamp=none "$APP"

"$ROOT/scripts/verify-binary.sh" "$APP/Contents/MacOS/$APP_NAME" swift
"$ROOT/scripts/verify-binary.sh" "$APP/Contents/Helpers/mfc7360n-scan" c
"$ROOT/scripts/verify-binary.sh" "$APP/Contents/Helpers/rastertobrlaser" c
"$ROOT/scripts/verify-binary.sh" "$APP/Contents/Helpers/commandtobrpjl" swift
codesign --verify --strict --deep --verbose=2 "$APP"

(cd "$APP" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256) > "$BUILD/app/MANIFEST.txt"
[ -s "$BUILD/app/MANIFEST.txt" ] || { echo "empty manifest"; exit 1; }
echo "built $APP: universal (arm64 + x86_64), macOS $MIN_OS+, system libraries only, en/ru keys identical, signature valid, manifest written"
