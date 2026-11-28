# Changelog

## [Unreleased]

- Building from source now also works with Xcode 26.5 (Swift 6.3): an ambiguous byte subscript in the lineart converter is typed explicitly. The 1.0.0 app is unchanged.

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
