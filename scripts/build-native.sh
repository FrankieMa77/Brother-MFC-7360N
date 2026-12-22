#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="$HOME/.local/bin:$PATH"
MIN_OS="14.0"
FILTER_DIR="/Library/Printers/MFCDesk/Filter"
BUILD="$ROOT/build"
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
AVAIL="-Werror=unguarded-availability-new"
ARCHS=(arm64 x86_64)
COMMON=(-G Ninja
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_OS"
  -DCMAKE_OSX_SYSROOT="$SDK"
  -DCMAKE_C_FLAGS="$PREFIX_MAP $AVAIL"
  -DCMAKE_CXX_FLAGS="$PREFIX_MAP $AVAIL"
  -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/opt/local;/usr/local")

NASM="$(command -v nasm || true)"
if [ -z "$NASM" ]; then
  echo "nasm is required for the x86_64 libjpeg-turbo SIMD code; install it with: brew install nasm" >&2
  exit 1
fi

can_run() { arch "-$1" /usr/bin/true 2>/dev/null; }

if [ "${MFC_REQUIRE_ALL_SLICES:-0}" = 1 ]; then
  for arch in "${ARCHS[@]}"; do
    can_run "$arch" || { echo "MFC_REQUIRE_ALL_SLICES=1 but this Mac cannot run $arch code (on Apple silicon: softwareupdate --install-rosetta)" >&2; exit 1; }
  done
fi

rm -rf "$OUT" "$TESTOUT"
mkdir -p "$BUILD" "$OUT" "$TESTOUT"

step() {
  local arch="$1" name="$2" src="$3"
  shift 3
  local dir="$BUILD/$arch/$name" deps="$BUILD/$arch/deps"
  cmake -S "$src" -B "$dir" "${COMMON[@]}" -DCMAKE_OSX_ARCHITECTURES="$arch" \
    -DCMAKE_INSTALL_PREFIX="$deps" -DCMAKE_PREFIX_PATH="$deps" "$@" > "$dir.configure.log" 2>&1
  cmake --build "$dir" > "$dir.build.log"
  echo "built $name ($arch)"
}

install_step() {
  cmake --install "$BUILD/$1/$2" > "$BUILD/$1/$2.install.log"
}

for arch in "${ARCHS[@]}"; do
  mkdir -p "$BUILD/$arch"
  JPEG_SIMD=()
  if [ "$arch" = x86_64 ]; then JPEG_SIMD=(-DCMAKE_ASM_NASM_COMPILER="$NASM"); fi
  step "$arch" libusb "$ROOT/third_party/libusb-cmake" -DLIBUSB_BUILD_SHARED_LIBS=OFF -DLIBUSB_BUILD_TESTING=OFF -DLIBUSB_BUILD_EXAMPLES=OFF -DLIBUSB_INSTALL_TARGETS=ON
  install_step "$arch" libusb
  step "$arch" libjpeg "$ROOT/third_party/libjpeg-turbo" -DENABLE_SHARED=OFF -DENABLE_STATIC=ON -DWITH_TURBOJPEG=OFF -DWITH_TOOLS=OFF -DWITH_TESTS=OFF ${JPEG_SIMD[@]+"${JPEG_SIMD[@]}"}
  install_step "$arch" libjpeg

  step "$arch" sane "$ROOT/sane" -DDEPS_PREFIX="$BUILD/$arch/deps"
  step "$arch" sane-replay "$ROOT/sane" -DDEPS_PREFIX="$BUILD/$arch/deps" -DSANE_REPLAY=ON

  step "$arch" brlaser "$ROOT/third_party/brlaser"
  if can_run "$arch"; then
    ctest --test-dir "$BUILD/$arch/brlaser" --output-on-failure > "$BUILD/$arch/brlaser.test.log"
    echo "brlaser tests passed ($arch)"
  else
    echo "NOTE: brlaser tests not run for $arch"
  fi
  cmake --build "$BUILD/$arch/brlaser" --target brdecode > /dev/null
done

universal() {
  local dest="$1" rel="$2" arch inputs=()
  for arch in "${ARCHS[@]}"; do inputs+=("$BUILD/$arch/$rel"); done
  lipo -create "${inputs[@]}" -output "$dest"
  chmod 755 "$dest"
}

universal "$OUT/mfc7360n-scan" sane/mfc7360n-scan
universal "$OUT/rastertobrlaser" brlaser/rastertobrlaser
universal "$TESTOUT/mfc7360n-scan-replay" sane-replay/mfc7360n-scan-replay
universal "$TESTOUT/brdecode" brlaser/brdecode

mkdir -p "$BUILD/ppd"
ppdc -d "$BUILD/ppd" "$BUILD/arm64/brlaser/brlaser.drv" > "$BUILD/ppd/ppdc.log" 2>&1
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
