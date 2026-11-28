#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GATES="$ROOT/scripts/coverage-gates.txt"
SRC_ROOT="$ROOT"
JSON=""
SCRATCH="${SCRATCH_PATH:-$ROOT/build/swift-tests}"
REPORT=""

usage() {
  echo "usage: coverage.sh [--json <llvm-cov-export.json>] [--gates <file>] [--root <repo>] [--scratch-path <dir>] [--report <file>]" >&2
  exit 2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --json) JSON="${2:?}"; shift 2 ;;
    --gates) GATES="${2:?}"; shift 2 ;;
    --root) SRC_ROOT="${2:?}"; shift 2 ;;
    --scratch-path) SCRATCH="${2:?}"; shift 2 ;;
    --report) REPORT="${2:?}"; shift 2 ;;
    *) usage ;;
  esac
done

fail() { echo "coverage: $*" >&2; exit 1; }

command -v jq >/dev/null || fail "jq is required"
[ -f "$GATES" ] || fail "gates file missing: $GATES"

if [ -z "$JSON" ]; then
  profdata="$(find "$SCRATCH" -name default.profdata -path '*codecov*' 2>/dev/null | head -1)"
  [ -n "$profdata" ] || fail "no merged profile data under $SCRATCH (run swift test --enable-code-coverage first)"
  bundles=()
  while IFS= read -r b; do
    bundles+=("$b")
  done < <(find "$SCRATCH" -name '*.xctest' -type d -ipath '*debug*' 2>/dev/null | sort)
  [ "${#bundles[@]}" -gt 0 ] || fail "no test bundles under $SCRATCH"
  args=()
  for b in "${bundles[@]}"; do
    exe="$b/Contents/MacOS/$(basename "$b" .xctest)"
    [ -f "$exe" ] || fail "test bundle executable missing: $exe"
    if [ "${#args[@]}" -eq 0 ]; then args+=("$exe"); else args+=("-object" "$exe"); fi
  done
  JSON="$(mktemp -t coverage.XXXXXX)"
  trap 'rm -f "$JSON"' EXIT
  xcrun llvm-cov export -instr-profile="$profdata" -ignore-filename-regex='(/\.build/|/build/swift-tests/|/Tests/|/third_party/)' "${args[@]}" > "$JSON" \
    || fail "llvm-cov export failed"
fi

[ -s "$JSON" ] || fail "empty coverage json: $JSON"
jq -e '.data[0].files | type == "array" and length > 0' "$JSON" >/dev/null 2>&1 \
  || fail "coverage json has no file data (missing profile data)"

reported="$(jq -r '.data[0].files[] | [.filename, .summary.lines.count, .summary.lines.covered] | @tsv' "$JSON" \
  | awk -F'\t' -v root="$SRC_ROOT/" '{
      f = $1
      if (index(f, root) == 1) f = substr(f, length(root) + 1)
      if (f !~ /^app\/Sources\/[^\/]+\/./) next
      f = substr(f, length("app/Sources/") + 1)
      print "R\t" f "\t" $2 "\t" $3
    }')"

disk="$(cd "$SRC_ROOT/app/Sources" 2>/dev/null && find . -name '*.swift' -type f | sed 's|^\./||' | sort | awk '{ print "D\t" $0 }')" \
  || fail "sources directory missing: $SRC_ROOT/app/Sources"

gates="$(awk '$1 == "total" || $1 == "module" || $1 == "exclude" { print "G\t" $1 "\t" $2 "\t" $3; next }
              NF > 0 && $1 !~ /^#/ { print "BAD\t" $0 }' "$GATES")"

out="$(printf '%s\n%s\n%s\n' "$gates" "$reported" "$disk" | awk -F'\t' '
function pct(c, t) { return t == 0 ? "0.0" : sprintf("%.1f", 100 * c / t) }
function row(a, b, c, d, e, f) { printf "%-16s %8s %8s %9s %6s  %s\n", a, b, c, d, e, f }
function err(m) { errors[++ne] = m }
$1 == "BAD" { err("bad gates line: " $2) }
$1 == "G" && $2 == "total" { totalgate = $3 }
$1 == "G" && $2 == "module" { gate[$3] = $4; order[++nm] = $3 }
$1 == "G" && $2 == "exclude" { excl[$3 "/" $4] = 1; exlist[++nx] = $3 "/" $4 }
$1 == "R" {
  key = $2
  split(key, parts, "/")
  mod = parts[1]
  if (!(mod in gate)) next
  seen[key] = 1
  if (key in excl) next
  cov[mod] += $4
  tot[mod] += $3
}
$1 == "D" {
  split($2, parts, "/")
  disklist[++nd] = $2
  ondisk[$2] = 1
}
END {
  if (totalgate == "") err("gates file lacks a total line")
  if (nm == 0) err("gates file lacks modules")
  for (i = 1; i <= nx; i++) {
    split(exlist[i], parts, "/")
    if (!(parts[1] in gate)) err("exclusion for ungated module: " exlist[i])
    else if (!(exlist[i] in ondisk)) err("excluded file does not exist: " exlist[i])
  }
  for (i = 1; i <= nd; i++) {
    split(disklist[i], parts, "/")
    if (!(parts[1] in gate)) continue
    if (!(disklist[i] in seen) && !(disklist[i] in excl)) err("file missing from coverage report and not excluded: " disklist[i])
  }
  row("Module", "Covered", "Total", "Coverage", "Gate", "Result")
  sc = 0; st = 0
  for (i = 1; i <= nm; i++) {
    m = order[i]
    p = pct(cov[m], tot[m])
    res = "ok"
    if (tot[m] == 0) { res = "FAIL"; err(m " has no measured lines") }
    else if (p + 0 < gate[m] + 0) { res = "FAIL"; err(m " line coverage " p "% is below gate " gate[m] "%") }
    row(m, cov[m] + 0, tot[m] + 0, p "%", gate[m] "%", res)
    sc += cov[m]; st += tot[m]
  }
  p = pct(sc, st)
  res = "ok"
  if (st == 0) { res = "FAIL"; err("whole package has no measured lines") }
  else if (p + 0 < totalgate + 0) { res = "FAIL"; err("whole package line coverage " p "% is below gate " totalgate "%") }
  row("Whole package", sc, st, p "%", totalgate "%", res)
  for (i = 1; i <= ne; i++) print "ERR\t" errors[i]
}')"

printf '%s\n' "$out" | grep -v '^ERR' || true
[ -z "$REPORT" ] || printf '%s\n' "$out" | grep -v '^ERR' > "$REPORT"

if printf '%s\n' "$out" | grep -q '^ERR'; then
  printf '%s\n' "$out" | grep '^ERR' | cut -f2- | sed 's/^/coverage: /' >&2
  exit 1
fi
echo "coverage: all gates met"
