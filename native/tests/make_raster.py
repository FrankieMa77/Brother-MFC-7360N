import struct
import sys

WIDTH = 4960
HEIGHT = 480
BYTES_PER_LINE = WIDTH // 8
SYNC = b"RaSt"


FIELDS = ["AdvanceDistance", "AdvanceMedia", "Collate", "CutMedia", "Duplex", "HWResolution0", "HWResolution1",
          "BoundingBox0", "BoundingBox1", "BoundingBox2", "BoundingBox3", "InsertSheet", "Jog", "LeadingEdge",
          "Margins0", "Margins1", "ManualFeed", "MediaPosition", "MediaWeight", "MirrorPrint", "NegativePrint",
          "NumCopies", "Orientation", "OutputFaceUp", "PageSize0", "PageSize1", "Separations", "TraySwitch",
          "Tumble", "cupsWidth", "cupsHeight", "cupsMediaType", "cupsBitsPerColor", "cupsBitsPerPixel",
          "cupsBytesPerLine", "cupsColorOrder", "cupsColorSpace", "cupsCompression", "cupsRowCount",
          "cupsRowFeed", "cupsRowStep"]


def header(page):
    values = dict.fromkeys(FIELDS, 0)
    values.update({
        "HWResolution0": 600,
        "HWResolution1": 600,
        "NumCopies": 1,
        "PageSize0": 595,
        "PageSize1": 842,
        "cupsWidth": WIDTH,
        "cupsHeight": HEIGHT,
        "cupsBitsPerColor": 1,
        "cupsBitsPerPixel": 1,
        "cupsBytesPerLine": BYTES_PER_LINE,
        "cupsColorSpace": 3,
    })
    strings = b"".join(value.ljust(64, b"\0") for value in (b"", b"", b"", b""))
    return strings + struct.pack(">41I", *[values[name] for name in FIELDS])


def line(page, y):
    if page == 0:
        return bytes([(0xFF if (y // 16) % 2 == 0 else 0x00)] * BYTES_PER_LINE)
    pattern = bytes([(x * 7 + y * 3) & 0xFF for x in range(BYTES_PER_LINE)])
    return pattern


def main(path):
    with open(path, "wb") as out:
        out.write(SYNC)
        for page in range(2):
            out.write(header(page))
            for y in range(HEIGHT):
                out.write(line(page, y))


main(sys.argv[1])
