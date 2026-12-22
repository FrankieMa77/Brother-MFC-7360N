# Changelog

## [Unreleased]

- CI smoke-tests the image on the Apple silicon build machine instead of a separate macOS 15 Apple silicon runner,
  which GitHub often could not provide. The Intel smoke tests on macOS 15 and 26 stay.
- Tag pushes no longer start a second CI run for a commit that already has one.
- A `retry` workflow re-runs a `ci` or `release` run, up to three times, when GitHub cancelled jobs because no macOS
  runner was free. It never retries a run with a failed job or a run that a newer one replaced.
- The large-page tests print their time on Intel instead of failing on it: on shared Intel runners the same work took
  between 9 and 33 seconds. The 10-second limit stays on Apple silicon.

## [1.1.0] - 2026-12-22

- MFC Desk is a universal app for Apple silicon and Intel Macs. The minimum is macOS 14 for both architectures
  (it was macOS 26).
- `build-native.sh` builds every native component once per architecture with a macOS 14 deployment target and joins
  the slices with `lipo`; `make-app.sh` builds the Swift products once per architecture and joins them the same way.
- The disk image is named `MFC-Desk-<version>-universal.dmg`.
- `verify-binary.sh` requires both architectures, checks the minimum macOS version of each slice and rejects build
  paths inside binaries. `make-dmg.sh` runs the scan helper selftest on every slice.
- Release builds fail closed: `MFC_REQUIRE_ALL_SLICES=1` makes every slice run, and `nasm` is always required for the
  x86_64 libjpeg-turbo SIMD code.
- CI builds and tests on an Apple silicon runner (with Rosetta) and on an Intel runner. A new `smoke` job opens the
  built image on macOS 15 and 26, on Apple silicon and Intel runners, through `scripts/smoke-dmg.sh`.
- The setup summary no longer says the vendor driver needs Rosetta on an Intel Mac.
- Universal build contributed by [maxxer](https://github.com/maxxer) (pull request #2).

## [1.0.1] - 2026-11-28

- The source builds with Xcode 26 (26.5, Swift 6.3) as well as with later Xcode versions, checked by CI on every push.
- The release disk image is built by the `release` workflow on GitHub with Xcode 26.5 and the macOS 26 SDK, through
  the same `release.sh` gates.
- Black and white scans and bilevel TIFF and PDF pages are converted with byte arrays instead of raw buffers. The
  output is the same.
- The binary check accepts the `dispatch_once_f` weak import that Swift 6.3 emits.

## [1.0.0] - 2026-11-28

First public release.

- Scan from the flatbed or the document feeder through a bundled helper; color, gray and black and white; PDF, JPEG,
  PNG and TIFF output; preview with area selection.
- One-time "Set up printer": installs the print filter, the printer description and a local queue, or switches an
  existing queue, with a backup and a full removal path.
- Printer status, job list and an estimate of toner and drum life.
- English and Russian.
- Requires Apple silicon and macOS 26 or 27.
- Not included: network sharing and the SCAN button on the device.
