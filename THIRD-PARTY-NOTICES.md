# Third-party notices

MFC Desk's own code is public domain (The Unlicense, see `LICENSE`). The app bundle also contains programs built from
the third-party projects below. Each keeps its own license. The license texts are shipped inside the app in
`Contents/Resources/Licenses` and in `build/native/licenses` after a native build.

## How the licenses fit together

The scan helper (`mfc7360n-scan`) and the print filter (`rastertobrlaser`) are separate executables. The Swift app starts
them as independent processes and talks to them through pipes and the CUPS filter interface; it does not link their
code. Because of that, the app stays public domain while the helper and the filter are distributed under the GPL.
Anyone receiving them can get the corresponding source: it is attached to the same release as the disk image, in
`MFC-Desk-<version>-source-with-third-party.tar.xz`, together with `PINS.txt` and `patches/`.

## Components

| Component | Version | Commit | License | Upstream |
|---|---|---|---|---|
| brlaser (print filter) | v6.2.8 | 9bfea996dcffb694b608d4f00224344af9091083 | GPL-2.0-or-later | https://github.com/Owl-Maintain/brlaser |
| sane-backends, `brother_mfp` backend (scan helper) | branch `brother_mfp_backend` | 641b75630dad5446e04c3927272b8b47e873d245 | GPL-2.0-or-later with the SANE linking exception | https://gitlab.com/sane-project/backends |
| libusb via libusb-cmake (statically linked into the scan helper) | v1.0.30-0 | c8477c10ac2ac6b1718d4d498e102b9f18b776f5 | LGPL-2.1-or-later | https://github.com/libusb/libusb-cmake |
| libjpeg-turbo (statically linked into the scan helper) | 3.2.1 | 7b4993786d856cbccabfc0ed2f923ba000e326cc | IJG license and BSD 3-clause (zlib for part of the code) | https://github.com/libjpeg-turbo/libjpeg-turbo |

## Modifications

`patches/sane-backends-brother_mfp-mfc7360n.patch` modifies the `brother_mfp` backend of sane-backends so that it works
with the MFC-7360N under macOS. It is a modified version of a GPL program and is itself distributed under
GPL-2.0-or-later. It is applied to the pinned commit above by `scripts/fetch-sources.sh`. The unmodified tree plus the
patch are both in the source archive.

## LGPL and static linking

libusb is linked statically into `mfc7360n-scan`. To let you replace it, the source archive contains the complete
source of the scan helper, the libusb tree and the build scripts, so a modified libusb can be relinked with
`scripts/build-native.sh`.

## Pins

The commits above are the ones `scripts/fetch-sources.sh` checks out and verifies; the source archive repeats them in
`PINS.txt`.

## Trademarks

Brother and MFC are trademarks of their owner. MFC Desk is not affiliated with, endorsed by or supported by Brother
Industries.
