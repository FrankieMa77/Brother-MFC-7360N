#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FX="$ROOT/scripts/fixtures/coverage"
COV="$ROOT/scripts/coverage.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/repo/app/Sources" "$WORK/empty"
while IFS= read -r f; do
  mkdir -p "$WORK/repo/app/Sources/$(dirname "$f")"
  : > "$WORK/repo/app/Sources/$f"
done < "$FX/tree.txt"

failures=0

run() {
  local name="$1" expect="$2" fixture="$3" pattern="${4:-}"
  local json="$WORK/$fixture"
  sed "s|/repo/|$WORK/repo/|g" "$FX/$fixture" > "$json"
  local out rc=0
  out="$("$COV" --json "$json" --gates "$FX/gates.txt" --root "$WORK/repo" 2>&1)" || rc=$?
  local ok=1
  if [ "$expect" = pass ] && [ "$rc" -ne 0 ]; then ok=0; fi
  if [ "$expect" = fail ] && [ "$rc" -eq 0 ]; then ok=0; fi
  if [ -n "$pattern" ] && ! printf '%s\n' "$out" | grep -q -- "$pattern"; then ok=0; fi
  if [ "$ok" -eq 1 ]; then echo "ok   $name"; else echo "FAIL $name (exit $rc)"; printf '%s\n' "$out"; failures=$((failures + 1)); fi
}

run "all gates met" pass pass.json "Whole package"
run "module below gate" fail fail-module.json "Alpha line coverage 75.0% is below gate 90%"
run "total below gate" fail fail-total.json "whole package line coverage"
run "unlisted file missing from report" fail missing-file.json "file missing from coverage report and not excluded: Beta/B1.swift"
run "empty profile data" fail empty.json "missing profile data"

rc=0
out="$("$COV" --scratch-path "$WORK/empty" --gates "$FX/gates.txt" --root "$WORK/repo" 2>&1)" || rc=$?
if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "no merged profile data"; then
  echo "ok   missing profile data file"
else
  echo "FAIL missing profile data file (exit $rc)"; printf '%s\n' "$out"; failures=$((failures + 1))
fi

rc=0
printf '%s\n' "exclude Alpha Ghost.swift" "total 85" "module Alpha 90" > "$WORK/ghost.txt"
sed "s|/repo/|$WORK/repo/|g" "$FX/pass.json" > "$WORK/ghost.json"
out="$("$COV" --json "$WORK/ghost.json" --gates "$WORK/ghost.txt" --root "$WORK/repo" 2>&1)" || rc=$?
if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "excluded file does not exist"; then
  echo "ok   stale exclusion"
else
  echo "FAIL stale exclusion (exit $rc)"; printf '%s\n' "$out"; failures=$((failures + 1))
fi

[ "$failures" -eq 0 ] || { echo "coverage self-test: $failures failure(s)"; exit 1; }
echo "coverage self-test: all passed"
