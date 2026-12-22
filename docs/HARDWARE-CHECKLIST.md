# Hardware checklist

Run with the dmg produced by `scripts/release.sh`, not with a development build. Record the macOS version for every
run; the release notes state exactly which versions were covered.

## Scope for 1.0.0

Only remote scan checks on a macOS 26 host with a real MFC-7360N were possible. Printer setup, the queue handling and
the uninstall path are covered by the automated tests (`scripts/test-setup.sh` and the SetupKit tests), not by a
hardware run. The release notes therefore say "tested on macOS 26" and nothing about macOS 27.

| Item | 1.0.0 status |
|---|---|
| 2 (device presence), 3 (flatbed), 4 (area) | remote hardware run on macOS 26 |
| 15 (USB traces) | gray flatbed replay trace required; document feeder trace optional |
| 1, 5 to 14 | not run on hardware for 1.0.0; automated tests only where a test exists |

## Scope for 1.1.0

1.1.0 is a universal app with macOS 14 as the minimum. Automated runs cover macOS 26 on Apple silicon and macOS 15
and 26 on Intel runners (build, tests, and opening the image). Nothing ran on macOS 14, and no run on an Intel Mac
had the printer attached. Run the items below on those two setups when you have them, and record each macOS version and
processor; the release notes state exactly which were covered.

| Setup | Items | 1.1.0 status |
|---|---|---|
| Intel Mac, printer on USB | 1 to 14 | not run by the project; reported by users only |
| Any Mac on macOS 14 | 1, 2, 3, 8, 9, 12 | not run |
| Apple silicon, macOS 26 | 1 to 14 | as for 1.0.1 (scan checked on hardware, the rest by automated tests) |

## Items

1. Download the dmg in a browser, drag to Applications, first launch: record the exact Gatekeeper wording and steps.
2. Fresh launch before any setup: device shown as connected; unplug USB, the state changes within a few seconds.
3. Flatbed scans: color 300, gray 150, lineart 600; save as PDF, JPEG, PNG and TIFF; open each file.
4. Area selection after preview: the saved size matches the selection.
5. Document feeder: 3 sheets to one PDF; an empty feeder gives the "feeder empty" message, not a hang.
6. Cancel mid-scan: the carriage parks, the next scan works. Unplug mid-scan: an error is shown, the app stays responsive.
7. Scan while a long print job runs.
8. "Set up printer" on a Mac with the vendor queue: switch, the password prompt names the app, a test page prints.
9. "Set up printer" on a Mac with no queue: the queue is created and not shared, a test page prints from the app and
   from TextEdit.
10. Defaults change (paper, toner save) is honored by the next job; the job list shows and cancels a held job.
11. Status: ready, sleep, cover open; the page count is shown; record a toner replacement and the estimate changes.
12. Uninstall: the created queue is gone or the switched queue is restored; `/Library/Printers/MFCDesk` and the receipt
    are gone; vendor folders are untouched. Cancel the password prompt once: nothing changed.
13. Standard (non-admin) account: scanning works; setup accepts an administrator's credentials.
14. Russian system language: no clipped or untranslated strings in Scan, Printer and Setup.
15. With a development build, record the USB traces with the replay-enabled helper (gray flatbed, empty glass is fine;
    document feeder optional). Check the XML for the device serial and host data before committing.
