# MFC Desk 1.1.0

Scan and print with the Brother MFC-7360N on a Mac with Apple silicon or an Intel processor.

Author: FrankieMa77 - https://github.com/FrankieMa77/Brother-MFC-7360N

## New in 1.1.0

- One app for Apple silicon and Intel Macs. The image is named `MFC-Desk-1.1.0-universal.dmg`.
- It now runs on macOS 14 or later (1.0.1 needed macOS 26).
- On an Intel Mac the setup summary no longer says the vendor driver needs Rosetta.
- The release build is checked more strictly: every slice must run, and the project's CI now builds and tests on an
  Intel runner and opens the finished image on macOS 15 and 26.
- Thanks to [@maxxer](https://github.com/maxxer) for the universal build (pull request #2).
- If you set up the printer with an earlier version, the setup sheet may offer Update; it is optional.

## What it does

- Scans from the flatbed or the document feeder as color, gray or black and white, with preview and area selection.
- Saves PDF, JPEG, PNG or TIFF.
- Sets up a local print queue with one click so every app can print.
- Shows printer status and an estimate of toner and drum life.
- English and Russian.

## Requirements

Apple silicon or Intel Mac, macOS 14 or later, the printer connected with USB.

Tested: the automated tests ran natively on Apple silicon and on Intel (macOS 26). The release image was verified and
the app launched on macOS 15 and 26 on Intel (GitHub's build machines, without a printer), and on macOS 27 on Apple
silicon, natively and under Rosetta. With the printer on USB of an Apple silicon Mac, both the Apple silicon and the
Intel code (under Rosetta) detected the scanner, and a recorded flatbed scan gave identical images with both. Not
tested yet: macOS 14, macOS 15 on Apple silicon, and scanning or printing on a real Intel Mac.

**Disclaimer:** MFC Desk has been tested with the printer only on Apple silicon Macs. On Intel Macs only automated
checks have run so far. It is expected to work, but this is not confirmed yet. If you use it on an Intel Mac, please
report what you find in the issues.

## Install

1. Open `MFC-Desk-1.1.0-universal.dmg` and drag MFC Desk to Applications.
2. Open it. When macOS says it could not verify the app, choose Done, open System Settings > Privacy & Security, scroll
   to Security, click Open Anyway next to MFC Desk, enter your password and click Open. On macOS 14, Control-click >
   Open still works; from macOS 15 it does not. Advanced: `xattr -dr com.apple.quarantine "/Applications/MFC Desk.app"`.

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
is attached to this release as `MFC-Desk-1.1.0-source-with-third-party.tar.xz`.

There is no warranty.
