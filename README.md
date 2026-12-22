# MFC Desk

[![Downloads](https://img.shields.io/github/downloads/FrankieMa77/Brother-MFC-7360N/total?label=downloads)](https://github.com/FrankieMa77/Brother-MFC-7360N/releases)
[![Latest release](https://img.shields.io/github/v/release/FrankieMa77/Brother-MFC-7360N?label=release)](https://github.com/FrankieMa77/Brother-MFC-7360N/releases/latest)
![macOS 14 or later](https://img.shields.io/badge/macOS-14%20or%20later-blue?logo=apple)
![Apple silicon and Intel](https://img.shields.io/badge/Apple%20silicon%20%7C%20Intel-universal-555555)
![Printer](https://img.shields.io/badge/printer-MFC--7360N%20USB-informational)
[![CI](https://github.com/FrankieMa77/Brother-MFC-7360N/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/FrankieMa77/Brother-MFC-7360N/actions/workflows/ci.yml)
[![License: Unlicense](https://img.shields.io/badge/license-Unlicense-green)](LICENSE)

Scan and print with a Brother MFC-7360N on a modern Mac. One small app, no Rosetta, no vendor installer.

Author: FrankieMa77 - https://github.com/FrankieMa77/Brother-MFC-7360N

MFC Desk is not affiliated with, endorsed by or supported by Brother Industries. Brother and MFC are trademarks of
their owner. This is an independent, free project made for one specific device.

## What you get

- Scanning from the flatbed or the document feeder: color, gray or black and white, with a preview and area selection.
- Save as PDF, JPEG, PNG or TIFF.
- Printing through a normal Mac print queue, so every app can print.
- Printer status and an estimate of toner and drum life.

## What you need

- A Mac with Apple silicon or an Intel processor. The app is a universal binary.
- macOS 14 or later.
- The Brother MFC-7360N connected with a USB cable.

**Disclaimer:** MFC Desk has been tested with the printer only on Apple silicon Macs. On Intel Macs only automated
checks have run so far (GitHub's Intel build machines, without a printer). It is expected to work, but this is not
confirmed yet. If you use it on an Intel Mac, please report what you find in the issues.

Not included in version 1.1: sharing the printer over the network, and the SCAN button on the device. Toner and drum
levels are estimates, not sensor readings.

## Install

1. Download the file ending in `.dmg` from the latest release on the project page.
2. Open it and drag **MFC Desk** onto the **Applications** folder.
3. Open MFC Desk from Applications.

## macOS says it cannot verify the app

MFC Desk is free and is not signed with a paid Apple developer account, so macOS asks you to confirm it once.

1. Open MFC Desk. When macOS says it could not verify the app, choose **Done**.
2. Open **System Settings > Privacy & Security** and scroll down to **Security**.
3. Click **Open Anyway** next to MFC Desk, enter your password, then click **Open**.

On macOS 14, Control-click > Open still works as a shortcut. From macOS 15 it no longer bypasses this. If you are
comfortable with Terminal, you can instead run `xattr -dr com.apple.quarantine "/Applications/MFC Desk.app"`.

## Your first scan

Plug in the printer and switch it on. The Scan tab shows when the device is connected. Put a page on the glass, choose
a mode and resolution, press Preview, adjust the area if you want, then Scan and Save. Scanning needs no password and
no setup.

## Printing: "Set up printer"

Printing needs a driver that macOS does not ship for this model. Click **Set up printer** once. The app asks for an
administrator password and then:

- copies two small helper programs to `/Library/Printers/MFCDesk/Filter`,
- installs one printer description file into `/Library/Printers/PPDs/Contents/Resources`,
- stores a receipt and a backup of the old setup in `/Library/Application Support/MFCDesk`,
- creates a local print queue named `Brother_MFC_7360N` (not shared), or switches your existing queue for this printer
  to the new description, keeping a backup so it can be put back.

It changes nothing else. If you cancel the password prompt, nothing is changed.

## Uninstall

1. In MFC Desk click Setup in the sidebar and choose "Uninstall native driver". This removes the helpers, the description
   file, the receipt, and the queue it created, or puts your previous queue setting back.
2. Quit MFC Desk and drag it from Applications to the Trash.

## Problems

See [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

## Build from source

You need a Mac (Apple silicon or Intel), Xcode with a macOS 26 SDK (not the 27 SDK: it makes the bundled USB
library crash on macOS 26), `cmake`, `ninja`, `nasm` and `git`. The build produces universal (arm64 + x86_64)
binaries that run on macOS 14 or later. A release build on an Apple silicon Mac also needs Rosetta, so the x86_64
slice is tested too.

```
scripts/build-native.sh
scripts/test-all.sh
scripts/make-app.sh
```

`build-native.sh` fetches the pinned third-party sources, applies the patch in `patches/`, and builds the scan helper,
the print filter and the printer description. `make-app.sh` assembles and signs the app in `build/app`.

To produce the release image from a clean commit:

```
scripts/release.sh 1.1.0
```

Published images are built by the `release` workflow on GitHub with Xcode 26.5 and the macOS 26 SDK, which runs this
script. The workflow then opens the finished image on the Apple silicon build machine (macOS 26) and on macOS 15 and
26 Intel machines.

It runs every check in order, stops at the first failure, builds the `.dmg` and the source archive, writes
`SHA256SUMS`, and prints the git and GitHub commands for you to run. It never runs them itself. Inputs are pinned and
packaging is deterministic; the output is not promised to be bit-identical, so compare the app's `MANIFEST.txt`. See
[docs/RELEASING.md](docs/RELEASING.md).

## License

The code of this project is public domain under [The Unlicense](LICENSE). The app bundles separate programs that keep
their own licenses (brlaser, sane-backends with a patch for this device, libusb, libjpeg-turbo). They are explained in
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md), their license texts are inside the app under
`Contents/Resources/Licenses`, and the complete corresponding source is attached to each release as
`MFC-Desk-<version>-source-with-third-party.tar.xz`.

There is no warranty of any kind. You use this software at your own risk.
