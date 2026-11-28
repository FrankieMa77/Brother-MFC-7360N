#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="$HOME/.local/bin:$PATH"
MIN_OS="26.0"
FILTER_DIR="/Library/Printers/MFCDesk/Filter"
BUILD="$ROOT/build"
DEPS="$BUILD/deps"
OUT="$BUILD/native"
TESTOUT="$BUILD/native-test"
START="$(date +%s)"

if [ "${1:-}" = "--clean" ]; then
  rm -rf "$BUILD"
  shift
fi
[ "$#" -eq 0 ] || { echo "usage: build-native.sh [--clean]"; exit 2; }

pick_sdk() {
  local candidate
  for candidate in "${SDKROOT:-}" \
    "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" \
    "$HOME/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX26.5.sdk" \
    "/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX26.5.sdk" \
    "$(xcrun --sdk macosx26.5 --show-sdk-path 2>/dev/null || true)"; do
    if [ -n "$candidate" ] && [ -f "$candidate/SDKSettings.plist" ]; then
      case "$(plutil -extract Version raw "$candidate/SDKSettings.plist")" in
        26.*) echo "$candidate"; return ;;
      esac
    fi
  done
  echo "no macOS 26.x SDK found; set SDKROOT" >&2
  exit 1
}

SDK="$(pick_sdk)"
export SDKROOT="$SDK"
echo "sdk $SDK"
mkdir -p "$BUILD"
printf "%s\n" "$SDK" > "$BUILD/sdk-root"

"$ROOT/scripts/fetch-sources.sh"

PREFIX_MAP="-ffile-prefix-map=$ROOT=."
COMMON=(-G Ninja
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_OSX_ARCHITECTURES=arm64
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_OS"
  -DCMAKE_OSX_SYSROOT="$SDK"
  -DCMAKE_INSTALL_PREFIX="$DEPS"
  -DCMAKE_PREFIX_PATH="$DEPS"
  -DCMAKE_C_FLAGS="$PREFIX_MAP"
  -DCMAKE_CXX_FLAGS="$PREFIX_MAP"
  -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/opt/local;/usr/local")

mkdir -p "$BUILD" "$OUT" "$TESTOUT"

step() {
  local name="$1" src="$2"
  shift 2
  cmake -S "$src" -B "$BUILD/$name" "${COMMON[@]}" "$@" > "$BUILD/$name.configure.log" 2>&1
  cmake --build "$BUILD/$name" > "$BUILD/$name.build.log"
  echo "built $name"
}

install_step() {
  cmake --install "$BUILD/$1" > "$BUILD/$1.install.log"
}

step libusb "$ROOT/third_party/libusb-cmake" -DLIBUSB_BUILD_SHARED_LIBS=OFF -DLIBUSB_BUILD_TESTING=OFF -DLIBUSB_BUILD_EXAMPLES=OFF -DLIBUSB_INSTALL_TARGETS=ON
install_step libusb
step libjpeg "$ROOT/third_party/libjpeg-turbo" -DENABLE_SHARED=OFF -DENABLE_STATIC=ON -DWITH_TURBOJPEG=OFF -DWITH_TOOLS=OFF -DWITH_TESTS=OFF
install_step libjpeg

step sane "$ROOT/sane" -DDEPS_PREFIX="$DEPS"
install -m 755 "$BUILD/sane/mfc7360n-scan" "$OUT/mfc7360n-scan"

step sane-replay "$ROOT/sane" -DDEPS_PREFIX="$DEPS" -DSANE_REPLAY=ON
install -m 755 "$BUILD/sane-replay/mfc7360n-scan-replay" "$TESTOUT/mfc7360n-scan-replay"

step brlaser "$ROOT/third_party/brlaser"
ctest --test-dir "$BUILD/brlaser" --output-on-failure > "$BUILD/brlaser.test.log"
echo "brlaser tests passed"
cmake --build "$BUILD/brlaser" --target brdecode > /dev/null
install -m 755 "$BUILD/brlaser/rastertobrlaser" "$OUT/rastertobrlaser"
install -m 755 "$BUILD/brlaser/brdecode" "$TESTOUT/brdecode"

mkdir -p "$BUILD/ppd"
ppdc -d "$BUILD/ppd" "$BUILD/brlaser/brlaser.drv" > "$BUILD/ppd/ppdc.log" 2>&1
RASTER_LINE="*cupsFilter: \"application/vnd.cups-raster 33 $FILTER_DIR/rastertobrlaser\""
COMMAND_LINE="*cupsFilter: \"application/vnd.cups-command 0 $FILTER_DIR/commandtobrpjl\""
COMMANDS_LINE='*cupsCommands: "ReportLevels ReportStatus"'
PPD="$OUT/Brother-MFC-7360N-MFCDesk.ppd"
awk -v raster="$RASTER_LINE" -v command="$COMMAND_LINE" -v commands="$COMMANDS_LINE" '
  /^\*cupsFilter: "application\/vnd.cups-raster 33 rastertobrlaser"/ {
    print raster
    print command
    print commands
    next
  }
  { print }
' "$BUILD/ppd/br7360.ppd" > "$PPD"
grep -qxF "$RASTER_LINE" "$PPD"
grep -qxF "$COMMAND_LINE" "$PPD"
grep -qxF "$COMMANDS_LINE" "$PPD"
export LC_ALL=C
cupstestppd -I filters "$PPD" > "$BUILD/ppd/cupstestppd.log"
echo "ppd generated, cupstestppd passed"

LIC="$OUT/licenses"
rm -rf "$LIC"
mkdir -p "$LIC"
TP="$ROOT/third_party"
install -m 644 "$TP/brlaser/COPYING" "$LIC/brlaser-COPYING"
install -m 644 "$TP/sane-backends/COPYING" "$LIC/sane-backends-COPYING"
install -m 644 "$TP/sane-backends/LICENSE" "$LIC/sane-backends-LICENSE"
install -m 644 "$TP/libusb-cmake/libusb/COPYING" "$LIC/libusb-COPYING"
install -m 644 "$TP/libusb-cmake/LICENSE" "$LIC/libusb-cmake-LICENSE"
install -m 644 "$TP/libjpeg-turbo/LICENSE.md" "$LIC/libjpeg-turbo-LICENSE.md"
install -m 644 "$TP/libjpeg-turbo/README.ijg" "$LIC/libjpeg-turbo-README.ijg"

for bin in "$OUT/mfc7360n-scan" "$OUT/rastertobrlaser" "$TESTOUT/mfc7360n-scan-replay" "$TESTOUT/brdecode"; do
  codesign --force --sign - --timestamp=none "$bin" 2>/dev/null
  "$ROOT/scripts/verify-binary.sh" "$bin" c
done

echo "native build finished in $(( $(date +%s) - START )) s"
