import re
import sys


def sanitize_bytes(raw, secret):
    return raw.replace(secret, b"X" * len(secret))


def main(argv):
    if len(argv) != 4:
        print("usage: sanitize_trace.py <trace.xml> <secret-text> <output.xml>", file=sys.stderr)
        return 2
    secret = argv[2].encode("utf-8")
    if len(secret) < 4:
        print("secret too short", file=sys.stderr)
        return 2
    with open(argv[1], "r", encoding="utf-8") as handle:
        text = handle.read()
    replaced = 0

    def fix_node(match):
        nonlocal replaced
        content = match.group(2)
        if not re.fullmatch(r"[0-9a-fA-F\s]+", content):
            return match.group(0)
        raw = bytes.fromhex("".join(content.split()))
        cleaned = sanitize_bytes(raw, secret)
        if cleaned != raw:
            replaced += 1
        return match.group(1) + " ".join("%02x" % byte for byte in cleaned) + match.group(3)

    text = re.sub(r"(<(?:bulk_tx|control_tx|interrupt_tx)\b[^>]*>)([^<]*)(</(?:bulk_tx|control_tx|interrupt_tx)>)", fix_node, text)
    if secret.decode("utf-8", "ignore") in text:
        print("secret still present in the trace as text", file=sys.stderr)
        return 1
    with open(argv[3], "w", encoding="utf-8") as handle:
        handle.write(text)
    print("sanitized %d data nodes" % replaced)
    return 0


sys.exit(main(sys.argv))
