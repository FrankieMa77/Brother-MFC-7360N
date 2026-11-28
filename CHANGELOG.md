# Changelog

## [Unreleased]

- Building from source now also works with Xcode 26.5 (Swift 6.3), checked by CI: raw byte buffers in the lineart and bilevel converters were replaced by byte arrays, and the binary check accepts the `dispatch_once_f` weak import that Swift 6.3 emits. The 1.0.0 app is unchanged.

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
