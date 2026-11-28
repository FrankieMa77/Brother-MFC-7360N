# Scan helper protocol

The app spawns the helper executable `mfc7360n-scan` once per operation, as the logged-in user. The helper talks to the
scanner over USB through the vendored SANE backend. Diagnostics go to stderr only; stdout carries the data described
here.

## Commands

| Command | Behavior |
|---|---|
| `mfc7360n-scan probe` | Prints one JSON object: device name, sources, modes, resolutions, maximum area in millimeters. |
| `mfc7360n-scan scan --source flatbed\|adf --mode color\|gray\|lineart --resolution N [--area x,y,w,h]` | Scans and writes the framed stream. The area is in millimeters. The ADF source repeats `sane_start` until the feeder is empty. |
| `mfc7360n-scan selftest` | Writes a synthetic two-page stream without touching USB. Used by tests and CI. |

## Stream framing

stdout is a sequence of ASCII header lines, each ending in a newline, followed by raw bytes where noted.

| Frame | Meaning |
|---|---|
| `P <width> <bits> <channels> <dpi>` | Starts a page. Width in pixels, bits per sample, samples per pixel, resolution in dots per inch. |
| `D <length>` followed by `<length>` bytes | One chunk of raw scanline data for the current page. Repeated. |
| `E <lines>` | Ends the page and states the number of scanlines delivered. |
| `F <pages>` | Ends the stream and states the number of pages. |

## Exit codes

| Code | Meaning | Swift `ScanFailure` |
|---|---|---|
| 0 | Success | none |
| 2 | Usage error | none |
| 10 | Device not found | `unreachable` |
| 11 | Busy or access denied | `busy` |
| 12 | Feeder empty | `feederEmpty` |
| 13 | Jam or cover open | `jamOrCoverOpen` |
| 14 | Cancelled | `cancelled` |
| 15 | I/O error | `server` |

## Cancellation and supervision

- SIGTERM and SIGINT set a flag. The read loop then calls `sane_cancel` and `sane_close`, so the carriage parks, and
  the helper exits with code 14.
- The Swift client converts raw frames to PNG data with ImageIO, so the page processor is reused unchanged.
- The client kills the helper after 60 seconds without output and never runs two helpers at once.
- `SANE_CONFIG_DIR` is pointed at an empty per-user temporary directory (outside the signed bundle) when the helper is spawned.
