# MFC Desk 1.0.1

Scan and print with the Brother MFC-7360N on a Mac with Apple silicon.

Author: FrankieMa77 - https://github.com/FrankieMa77/Brother-MFC-7360N

## New in 1.0.1

- Built with Xcode 26.5 and the macOS 26 SDK by the project's `release` workflow on GitHub. The source builds with
  Xcode 26 as well as with later Xcode versions.
- Black and white scans and bilevel TIFF and PDF pages use a simpler conversion. The output is the same.
- Nothing else changed. If you set up the printer with 1.0.0, the setup sheet offers Update; it is optional.

## What it does

- Scans from the flatbed or the document feeder as color, gray or black and white, with preview and area selection.
- Saves PDF, JPEG, PNG or TIFF.
- Sets up a local print queue with one click so every app can print.
- Shows printer status and an estimate of toner and drum life.
- English and Russian.

## Requirements

Apple silicon Mac, macOS 26 or 27, the printer connected with USB.

Tested: 1.0.0 scanning was checked on a real device on macOS 26. For 1.0.1 the automated tests replay a recorded USB
session of that device through the bundled scan helper, and printer setup is covered by automated tests, not by a
hardware run. On macOS 27 the app was launched from the disk image without the printer attached.

## Install

1. Open `MFC-Desk-1.0.1-arm64.dmg` and drag MFC Desk to Applications.
2. Open it. When macOS says it could not verify the app, choose Done, open System Settings > Privacy & Security, scroll
   to Security, click Open Anyway next to MFC Desk, enter your password and click Open. Control-click > Open no longer
   works. Advanced: `xattr -dr com.apple.quarantine "/Applications/MFC Desk.app"`.

## What "Set up printer" installs

After you enter an administrator password it installs two helper programs in `/Library/Printers/MFCDesk/Filter`, one
printer description file in `/Library/Printers/PPDs/Contents/Resources`, a receipt and backup in
`/Library/Application Support/MFCDesk`, and creates a local, unshared queue (or switches your existing queue for this
printer, with a backup). Nothing else. It can be removed from the same sheet.

## Known limits

- No network sharing of the printer.
- No support for the SCAN button on the device.
- Toner and drum levels are estimates.

## Verify the download

`SHA256SUMS` lists the SHA-256 of the dmg and of the source archive. Check with `shasum -a 256 -c SHA256SUMS`.

## License and source

Not affiliated with, endorsed by or supported by Brother Industries; Brother and MFC are trademarks of their owner.

The project's own code is public domain (The Unlicense). The app bundles separate third-party programs under their own
licenses: brlaser and sane-backends with a patch for this device (GPL-2.0-or-later), libusb (LGPL-2.1-or-later) and
libjpeg-turbo (BSD-style/IJG). See `THIRD-PARTY-NOTICES.md`. The complete corresponding source of the bundled programs
is attached to this release as `MFC-Desk-1.0.1-source-with-third-party.tar.xz`.

There is no warranty.
