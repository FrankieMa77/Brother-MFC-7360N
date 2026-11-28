# USB replay traces

`build/native-test/mfc7360n-scan-replay` is the scan helper built with the sane-backends `sanei_usb` record and replay
layer (`WITH_USB_RECORD_REPLAY`, libxml2 from the SDK). It is test-only and is never shipped. The shipped
`mfc7360n-scan` ignores the variables below.

| Variable | Effect |
|---|---|
| `MFC_USB_RECORD=<file.xml>` | records every USB transfer of the session to the file while talking to the real device |
| `MFC_USB_REPLAY=<file.xml>` | replays the file instead of opening USB; no device needed |

The two variables are mutually exclusive; replay wins if both are set. The file is written when the helper exits,
including after SIGTERM (exit 14), so let the scan finish or cancel it cleanly.

## Record the gray flatbed trace (host with the MFC attached)

An empty glass is fine. Close every program that talks to the scanner, build once, then:

```
scripts/build-native.sh
MFC_USB_RECORD="$PWD/native/tests/usb-traces/gray-flatbed.raw.xml" \
  build/native-test/mfc7360n-scan-replay scan --source flatbed --mode gray --resolution 150 \
  > build/gray-flatbed.stream
echo $?
```

The exit code must be 0. Then check the stream and write the expected values next to the trace:

```
python3 -I native/tests/check_stream.py build/gray-flatbed.stream --summary > build/gray-flatbed.summary
{ echo "args --source flatbed --mode gray --resolution 150"; cat build/gray-flatbed.summary; } \
  > native/tests/usb-traces/gray-flatbed.expected
```

Sanitize before committing. The trace holds only USB payloads, but the device answers can contain the serial number.
Pass the serial as printed on the device label (it is replaced with `X` of the same length, so replay still works):

```
python3 -I native/tests/sanitize_trace.py native/tests/usb-traces/gray-flatbed.raw.xml SERIAL_FROM_LABEL \
  native/tests/usb-traces/gray-flatbed.xml
rm native/tests/usb-traces/gray-flatbed.raw.xml
```

Also look for host names, user names and paths in the file (`grep -aiE 'users|home|\.local' native/tests/usb-traces/gray-flatbed.xml`);
there should be none.

## Record the optional 2-sheet ADF trace

Same procedure with two sheets in the feeder, `--source adf`, and the name `adf-2sheet`:

```
MFC_USB_RECORD="$PWD/native/tests/usb-traces/adf-2sheet.raw.xml" \
  build/native-test/mfc7360n-scan-replay scan --source adf --mode gray --resolution 150 > build/adf-2sheet.stream
```

The expected file starts with `args --source adf --mode gray --resolution 150`, and its summary must show `pages 2`.

## How test-native.sh uses the traces

`scripts/test-native.sh` always replays `native/tests/synthetic-trace/probe.xml` (a hand-written session: start
session, query block, stop session) and checks the probe JSON. For each of `gray-flatbed` and `adf-2sheet` it looks for
`native/tests/usb-traces/<name>.xml` and `<name>.expected`:

- both present: runs `MFC_USB_REPLAY=<trace> mfc7360n-scan-replay scan <args from the expected file>`, validates the
  frames with `native/tests/check_stream.py --compare <expected>` (page count, width, lines, bits, channels, dpi and the
  SHA-256 of each page's pixels) and prints `PASS replay-<name> ...`;
- either missing: prints `SKIP replay-<name>: no recorded trace ...` and the run still succeeds. Release tooling must
  refuse a missing `gray-flatbed` and may accept a missing `adf-2sheet`.

The replay build carries `patches/sane-backends-sanei-usb-replay-timeout.patch`: the recorder stores a read that
returned nothing as an empty IN node, and stock replay merged consecutive empty nodes into one read, so the backend's
polling loop (four reads per poll) drifted out of step with the recording. The patch replays each empty or
`error="timeout"` node as its own read.
