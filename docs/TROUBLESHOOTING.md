# Troubleshooting

## macOS will not open the app

Follow the "Open Anyway" steps in the README: open the app, choose Done, then System Settings > Privacy & Security >
Security > Open Anyway. Control-click > Open does not work any more. Advanced: `xattr -dr com.apple.quarantine
"/Applications/MFC Desk.app"`.

## The Scan tab says the device is not connected

- Use a USB cable straight into the Mac, not through a hub, and switch the printer on.
- Wait a few seconds after waking the printer; it may be asleep.
- Quit other scanning software that may hold the device (vendor utilities, Image Capture).
- Unplug the cable, wait ten seconds, plug it in again.

## A scan stops or reports busy

Cancel, wait for the carriage to park, and start again. If it persists, unplug and replug the USB cable and switch the
printer off and on.

## "Feeder empty" or a jam message

Check the paper in the feeder and the cover. Close the cover and scan again.

## Printing does not work

- Click Set up printer once and enter an administrator password. Without it the Mac has no driver for this model.
- Make sure the printer is selected as `Brother_MFC_7360N` (or your existing queue) in the print dialog.
- Open System Settings > Printers & Scanners and check that the queue is not paused or showing an error.
- Print a test page from the app.

## The printer status shows an estimate

Toner and drum levels are estimated from the page count and the replacement dates you record. They are not sensor
readings.

## Remove everything

Click Setup in the sidebar and choose "Uninstall native driver", then drag the app to the Trash. The setup only ever
touches `/Library/Printers/MFCDesk`, one printer description file, `/Library/Application Support/MFCDesk` and one print
queue.

## Reporting a problem

Open an issue at https://github.com/FrankieMa77/Brother-MFC-7360N with your macOS version, what you did and what you
saw. Do not post your device serial number.
