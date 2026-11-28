#!/bin/sh
dir=$(dirname "$0")
mode=$(cat "$dir/mode" 2>/dev/null)
code=$(cat "$dir/exit" 2>/dev/null || echo 0)
case "$mode" in
    slow) trap 'echo term > "$dir/terminated"; exit 14' TERM ;;
    ignoreterm) trap 'echo term > "$dir/terminated"' TERM ;;
esac
printf '%s\n' "$*" > "$dir/args"
env | grep '^SANE_CONFIG_DIR=' > "$dir/env"
if [ "$1" = "probe" ]; then
    cat "$dir/probe.json"
    exit "$code"
fi
case "$mode" in
    silent)
        while true; do sleep 0.1; done
        ;;
    slow|ignoreterm)
        cat "$dir/stream"
        while true; do sleep 0.1; done
        ;;
    crash)
        kill -9 $$
        ;;
    *)
        cat "$dir/stream"
        exit "$code"
        ;;
esac
