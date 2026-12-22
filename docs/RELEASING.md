# Releasing

The scripts never run git write commands and never upload anything. They print what to run.

## Prerequisites

An Apple silicon Mac with Rosetta (so the x86_64 slice is tested too) or an Intel Mac, Xcode with a macOS 26 SDK
(the 27 SDK weak-links `pipe2` and crashes libusb on macOS 26), `cmake`, `ninja`, `nasm` (always required, for the
x86_64 libjpeg-turbo SIMD code), `git`, network access to the upstream sources. Set `SDKROOT` to a macOS 26.x SDK if
the default is not one. Every binary is built for macOS 14.0 as the minimum, with the 26 SDK.

`release.sh` sets `MFC_REQUIRE_ALL_SLICES=1`: if the host cannot run both the arm64 and the x86_64 slice, the release
fails. Without it, a local build runs the slices the host can run and prints one `NOTE: ... not run for <arch>` line
for each slice it could not run.

## Build

1. Commit everything. `release.sh` refuses to run on a dirty tree.
2. Make sure `app/AppResources/Info.plist` (`CFBundleShortVersionString`) and the top entry of `CHANGELOG.md` equal the
   version.
3. Run `scripts/release.sh 1.1.0`.

`release.sh` builds from an export of `HEAD` in `build/release-<version>`, so stray local files cannot enter the image.
The gates run in this order and the first failure stops everything:

1. Clean tree, version equals `Info.plist` and `CHANGELOG.md`, export of `HEAD`.
2. `check-public.sh`.
3. `fetch-sources.sh`: pinned commits verified, patch applied.
4. `build-native.sh`: libusb, libjpeg-turbo, helper, brlaser with its tests, PPD with `cupstestppd`.
5. `test-all.sh`: unit tests, coverage gates, setup tests, native tests.
6. `make-app.sh`: bundle, catalogs with en/ru key parity, signing, `verify-binary.sh` on every executable, signature
   check, `MANIFEST.txt`.
7. `make-dmg.sh`: image `MFC-Desk-<version>-universal.dmg`, `hdiutil verify`, mounted copy re-checked (signature,
   every Mach-O, hashes against `MANIFEST.txt`, helper `selftest` on every slice). The dmg is deleted if anything
   fails.
8. `make-source-archive.sh`: `MFC-Desk-<version>-source-with-third-party.tar.xz`.
9. `SHA256SUMS` for the dmg and the source archive, copied with the other assets to `dist/`.

There is no skip flag. The one exception is `--skip-adf-trace`, which accepts exactly one skipped test, named
`replay-adf-2sheet` (the optional document feeder replay trace). Any other skipped test fails gate 5.

`scripts/test-release-gates.sh` proves with stubs that each gate fails closed and that no other bypass exists.

## Build on GitHub with Xcode 26

The `release` workflow runs `release.sh --skip-adf-trace <version>` on a `macos-26` runner with Xcode 26.5 and the
macOS 26 SDK, after it has checked that Rosetta works (and installed it if not), and uploads the dmg, the source
archive, `SHA256SUMS`, `MANIFEST.txt` and a `BUILD.txt` with the toolchain as the artifact `release-<version>`.
It runs `scripts/smoke-dmg.sh` on that image on the build machine. Then the `smoke` job downloads the artifact, the
exact image that ships, and runs `scripts/smoke-dmg.sh` on `macos-15-intel` and `macos-26-intel`. The workflow has
read-only access and publishes nothing.

If Rosetta cannot be installed on the runner, the release build has to move to two legs: arm64 slice checks on
`macos-26` and x86_64 on `macos-26-intel`, with the same contract.

```
gh workflow run release.yml --ref main -f version=1.1.0
gh run download <run id> -n release-1.1.0 -D dist
```

## Publish (you run these)

1. Run the hardware checklist ([HARDWARE-CHECKLIST.md](HARDWARE-CHECKLIST.md)) with the dmg from `dist/`.
2. Commit, then `git push origin main`, `git tag v1.1.0`, `git push origin v1.1.0`. Tag the commit the dmg was built
   from.
3. Create the release with the commands `release.sh` printed:
   `gh release create v1.1.0 --title "MFC Desk 1.1.0" --notes-file docs/release-notes-1.1.0.md` with the dmg,
   `SHA256SUMS` and the source archive as assets. The source archive must be attached to the same release as the dmg.
4. Download the published dmg on another account or Mac, compare it with `SHA256SUMS`, open it once.

## Reproducibility

Inputs are pinned and packaging is deterministic (fixed timestamps from the commit, sorted members). Swift, clang and
`hdiutil` do not guarantee bit-identical output, so compare `MANIFEST.txt`, the SHA-256 of every file in the app.

## Where each check runs

| Check | Where | Not covered |
|---|---|---|
| Full pipeline, arm64 host, both slices (Rosetta) | `macos-26` | |
| Full pipeline, every Swift test, natively on x86_64 | `macos-26-intel` | |
| Open the shipped image, filter and helper run, app stays alive | `macos-26` (build machine), `macos-15-intel`, `macos-26-intel` | |
| macOS 14 | nothing: GitHub retired its macOS 14 runners | static checks only (`minos 14.0`, symbols) |
| Printer on a real Intel Mac | the hardware checklist | no automated run |
