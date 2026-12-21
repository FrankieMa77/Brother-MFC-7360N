# Changelog

## [Unreleased]

- MFC Desk is a universal app for Apple silicon and Intel Macs. `build-native.sh` builds every native component once
  per architecture and joins the slices with `lipo`; `make-app.sh` builds the Swift products for arm64 and x86_64.
- The disk image is named `MFC-Desk-<version>-universal.dmg`.
- `verify-binary.sh` requires both architectures and checks the minimum macOS version of each slice. `make-dmg.sh`
  also runs the scan helper selftest on the x86_64 slice under Rosetta.
- The x86_64 libjpeg-turbo uses its SIMD code when `nasm` is installed; `release.sh` requires it. CI installs `nasm`.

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
