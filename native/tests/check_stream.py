import hashlib
import sys


class StreamError(Exception):
    pass


def read_line(data, position):
    end = data.find(b"\n", position)
    if end < 0:
        raise StreamError("unterminated line at offset %d" % position)
    return data[position:end].decode("ascii"), end + 1


def parse_int(text, name, minimum=0):
    if not text.isdigit() or int(text) < minimum:
        raise StreamError("bad %s %r" % (name, text))
    return int(text)


def parse(data):
    pages = []
    position = 0
    finished = False
    while position < len(data):
        line, position = read_line(data, position)
        fields = line.split(" ")
        if fields[0] == "F":
            if len(fields) != 2:
                raise StreamError("bad F record")
            if parse_int(fields[1], "page count") != len(pages):
                raise StreamError("F count %s != %d pages" % (fields[1], len(pages)))
            if position != len(data):
                raise StreamError("bytes after F record")
            finished = True
            break
        if fields[0] != "P" or len(fields) != 5:
            raise StreamError("expected P record, got %r" % line)
        width = parse_int(fields[1], "width", 1)
        bits = parse_int(fields[2], "bits")
        channels = parse_int(fields[3], "channels")
        dpi = parse_int(fields[4], "dpi", 1)
        if bits not in (1, 8) or channels not in (1, 3) or (bits == 1 and channels != 1):
            raise StreamError("unsupported sample layout %d/%d" % (bits, channels))
        pixels = bytearray()
        lines = None
        while True:
            line, position = read_line(data, position)
            fields = line.split(" ")
            if fields[0] == "D" and len(fields) == 2:
                length = parse_int(fields[1], "data length", 1)
                if position + length > len(data):
                    raise StreamError("data block runs past end of stream")
                pixels += data[position:position + length]
                position += length
            elif fields[0] == "E" and len(fields) == 2:
                lines = parse_int(fields[1], "line count")
                break
            else:
                raise StreamError("expected D or E record, got %r" % line)
        row_bytes = width * channels if bits == 8 else (width + 7) // 8
        if len(pixels) != row_bytes * lines:
            raise StreamError("page %d: %d bytes for %d lines of %d" % (len(pages) + 1, len(pixels), lines, row_bytes))
        pages.append({"width": width, "bits": bits, "channels": channels, "dpi": dpi, "lines": lines,
                      "row_bytes": row_bytes, "pixels": bytes(pixels)})
    if not finished:
        raise StreamError("missing F record")
    return pages


def expected_selftest(number, width, lines, channels):
    row_bytes = width * channels
    return bytes((x * 3 + y * 5 + number * 7) & 0xFF for y in range(lines) for x in range(row_bytes))


def check_selftest(pages):
    layout = [(64, 48, 1, 100), (48, 32, 3, 150)]
    if len(pages) != 2:
        raise StreamError("selftest must emit 2 pages, got %d" % len(pages))
    for number, (width, lines, channels, dpi) in enumerate(layout):
        page = pages[number]
        if (page["width"], page["lines"], page["channels"], page["bits"], page["dpi"]) != (width, lines, channels, 8, dpi):
            raise StreamError("selftest page %d has wrong geometry" % (number + 1))
        if page["pixels"] != expected_selftest(number, width, lines, channels):
            raise StreamError("selftest page %d has wrong pixels" % (number + 1))


def summary(pages):
    out = ["pages %d" % len(pages)]
    for number, page in enumerate(pages, 1):
        out.append("page%d width=%d lines=%d bits=%d channels=%d dpi=%d sha256=%s" % (
            number, page["width"], page["lines"], page["bits"], page["channels"], page["dpi"],
            hashlib.sha256(page["pixels"]).hexdigest()))
    return out


def main(argv):
    if len(argv) < 2:
        print("usage: check_stream.py <stream-file> [--selftest | --summary | --compare <expected-file>]", file=sys.stderr)
        return 2
    with open(argv[1], "rb") as handle:
        data = handle.read()
    try:
        pages = parse(data)
        mode = argv[2] if len(argv) > 2 else ""
        if mode == "--selftest":
            check_selftest(pages)
        elif mode == "--summary":
            print("\n".join(summary(pages)))
        elif mode == "--compare":
            with open(argv[3]) as handle:
                wanted = [line.rstrip("\n") for line in handle if line.strip() and not line.startswith("#")]
            wanted = [line for line in wanted if line.startswith("pages ") or line.startswith("page")]
            if summary(pages) != wanted:
                raise StreamError("stream differs from expected:\n%s\n--- expected ---\n%s" % (
                    "\n".join(summary(pages)), "\n".join(wanted)))
    except StreamError as error:
        print("stream invalid: %s" % error, file=sys.stderr)
        return 1
    return 0


sys.exit(main(sys.argv))
