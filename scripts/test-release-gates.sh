#!/usr/bin/env bash
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
V="$(plutil -extract CFBundleShortVersionString raw "$ROOT/app/AppResources/Info.plist")"
PASS=0
FAIL=0
trap 'rm -rf "$TMP"' EXIT

ok() { PASS=$((PASS + 1)); echo "pass: $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }

expect_fail() {
  local label="$1" needle="$2"
  shift 2
  local out
  out="$("$@" 2>&1)"
  local rc=$?
  if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q -- "$needle"; then ok "$label"; else bad "$label (rc=$rc, wanted '$needle')"; printf '%s\n' "$out" | tail -n 8; fi
}

expect_pass() {
  local label="$1"
  shift
  local out
  out="$("$@" 2>&1)"
  local rc=$?
  if [ "$rc" -eq 0 ]; then ok "$label"; else bad "$label (rc=$rc)"; printf '%s\n' "$out" | tail -n 8; fi
}

stub() {
  local dir="$1" name="$2" body="$3"
  {
    echo '#!/usr/bin/env bash'
    echo 'set -euo pipefail'
    echo "[ \"\${STUB_FAIL:-}\" != \"$name\" ] || { echo \"stub $name failing on request\"; exit 1; }"
    echo "[ \"\${MFC_REQUIRE_ALL_SLICES:-}\" = 1 ] || { echo \"stub $name: MFC_REQUIRE_ALL_SLICES not exported\"; exit 1; }"
    printf '%s\n' "$body"
  } > "$dir/scripts/$name.sh"
  chmod +x "$dir/scripts/$name.sh"
}

make_repo() {
  local dir="$1" changelog="${2:-}"
  mkdir -p "$dir/scripts" "$dir/app/AppResources" "$dir/docs"
  cp "$ROOT/scripts/release.sh" "$dir/scripts/release.sh"
  cp "$ROOT/app/AppResources/Info.plist" "$dir/app/AppResources/Info.plist"
  printf '## [%s] - 2026-11-28\n- first release\n' "$V" > "$dir/CHANGELOG.md"
  [ -z "$changelog" ] || printf '%s\n' "$changelog" > "$dir/CHANGELOG.md"
  printf 'build/\ndist/\n*.stray\n' > "$dir/.gitignore"
  stub "$dir" check-public '[ ! -e "$(dirname "$0")/../x.stray" ] || { echo "ignored file leaked into export"; exit 1; }'
  stub "$dir" fetch-sources 'exit 0'
  stub "$dir" build-native 'root="$(cd "$(dirname "$0")/.." && pwd)"; mkdir -p "$root/build/native"; for f in mfc7360n-scan rastertobrlaser Brother-MFC-7360N-MFCDesk.ppd; do echo x > "$root/build/native/$f"; done'
  stub "$dir" test-all 'if [ -n "${STUB_SKIP:-}" ]; then echo "SKIP ${STUB_SKIP}: no trace"; fi'
  stub "$dir" make-app 'root="$(cd "$(dirname "$0")/.." && pwd)"; mkdir -p "$root/build/app/MFC Desk.app"; echo hash > "$root/build/app/MANIFEST.txt"'
  stub "$dir" make-dmg 'root="$(cd "$(dirname "$0")/.." && pwd)"; mkdir -p "$root/dist"; echo dmg > "$root/dist/MFC-Desk-'"$V"'-universal.dmg"; echo m > "$root/dist/MFC-Desk-'"$V"'-MANIFEST.txt"'
  stub "$dir" make-source-archive 'mkdir -p "$DIST_DIR"; echo src > "$DIST_DIR/MFC-Desk-$1-source-with-third-party.tar.xz"'
  git -C "$dir" init -q
  git -C "$dir" add -A
  git -C "$dir" -c user.name=tester -c user.email=none commit -q -m "stub tree"
}

run_release() {
  local dir="$1"
  shift
  (cd "$dir" && "$dir/scripts/release.sh" "$@")
}

R="$TMP/repo"
make_repo "$R"

expect_pass "happy path with stubs reaches the end" run_release "$R" "$V"
run_release "$R" "$V" 2>&1 | grep -q "git tag v$V" && ok "prints git tag command" || bad "prints git tag command"
run_release "$R" "$V" 2>&1 | grep -q "gh release create v$V" && ok "prints gh release command" || bad "prints gh release command"
[ -z "$(git -C "$R" tag)" ] && ok "release.sh created no tag" || bad "release.sh created a tag"
[ "$(git -C "$R" rev-list --count HEAD)" = "1" ] && ok "release.sh created no commit" || bad "release.sh created a commit"
[ -f "$R/dist/SHA256SUMS" ] && ok "SHA256SUMS written" || bad "SHA256SUMS written"

rm -rf "$R/dist"
echo dirty >> "$R/CHANGELOG.md"
expect_fail "gate 1: modified tracked file" "gate 1 failed" run_release "$R" "$V"
git -C "$R" checkout -q -- CHANGELOG.md
echo new > "$R/untracked.txt"
expect_fail "gate 1: untracked file" "gate 1 failed" run_release "$R" "$V"
rm -f "$R/untracked.txt"
expect_fail "gate 1: version differs from Info.plist" "gate 1 failed" run_release "$R" 9.9.9
expect_fail "malformed version" "version must look like" run_release "$R" v1
[ ! -e "$R/dist/MFC-Desk-9.9.9-universal.dmg" ] && ok "no dmg after refused version" || bad "dmg exists after refused version"

R2="$TMP/repo-changelog"
make_repo "$R2" "## [0.9.0]"
expect_fail "gate 1: CHANGELOG lacks the version" "gate 1 failed" run_release "$R2" "$V"

touch "$R/x.stray"
expect_pass "export of HEAD excludes ignored local files" run_release "$R" "$V"
rm -f "$R/x.stray"

check_stub_gate() {
  local name="$1" gate="$2"
  rm -rf "$R/dist" "$R/build"
  STUB_FAIL="$name" expect_fail "gate $gate: $name failing stops the release" "gate $gate failed" run_release "$R" "$V"
  if ls "$R"/dist/*.dmg > /dev/null 2>&1 || [ -f "$R/dist/SHA256SUMS" ]; then bad "gate $gate: assets published after failure"; else ok "gate $gate: no published assets after failure"; fi
}
check_stub_gate check-public 2
check_stub_gate fetch-sources 3
check_stub_gate build-native 4
check_stub_gate test-all 5
check_stub_gate make-app 6
check_stub_gate make-dmg 7
check_stub_gate make-source-archive 8

rm -rf "$R/dist" "$R/build"
STUB_SKIP="replay-adf-2sheet" expect_fail "gate 5: ADF trace skip refused without the named flag" "skipped test not allowed" run_release "$R" "$V"
STUB_SKIP="replay-adf-2sheet" expect_pass "gate 5: ADF trace skip accepted with the named flag" run_release "$R" --skip-adf-trace "$V"
STUB_SKIP="replay-gray" expect_fail "gate 5: any other skip refused even with the flag" "skipped test not allowed" run_release "$R" --skip-adf-trace "$V"
expect_fail "no other bypass flag exists" "usage" run_release "$R" --skip-tests "$V"
expect_fail "no skip-all flag exists" "usage" run_release "$R" --force "$V"

body="$(awk '/^cat <<OUT/ {exit} {print}' "$ROOT/scripts/release.sh")"
if printf '%s\n' "$body" | grep -Eq '(^|[^A-Za-z_-])git +(-C +[^ ]+ +)?(commit|push|tag|add|reset|checkout|worktree|stash|merge|rebase|branch|remote|config)|(^|[^A-Za-z_])gh +|scp |rsync |curl '; then
  bad "release.sh runs git write commands or uploads"
else
  ok "release.sh runs no git write command and no upload"
fi

fake_app() {
  local dir="$1" arch="${2:-universal}" minos="${3:-14.0}" selftest_exit="${4:-0}" x86_exit="${5:-}"
  [ -n "$x86_exit" ] || x86_exit="$selftest_exit"
  local sdk
  sdk="$(xcrun --sdk macosx26.5 --show-sdk-path 2> /dev/null || true)"
  [ -n "$sdk" ] || sdk="$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk 2> /dev/null | tail -n 1)"
  [ -n "$sdk" ] || sdk="$(xcrun --show-sdk-path)"
  mkdir -p "$dir/scripts" "$dir/app/AppResources" "$dir/build/app"
  cp "$ROOT/scripts/make-dmg.sh" "$ROOT/scripts/verify-binary.sh" "$dir/scripts/"
  cp "$ROOT/app/AppResources/Info.plist" "$dir/app/AppResources/Info.plist"
  local app="$dir/build/app/MFC Desk.app"
  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"
  cp "$ROOT/app/AppResources/Info.plist" "$app/Contents/Info.plist"
  echo data > "$app/Contents/Resources/data.txt"
  cat > "$dir/main.c" <<'SRC'
int main(void) { return 0; }
SRC
  cat > "$dir/helper.c" <<'SRC'
int printf(const char *, ...);
int strcmp(const char *, const char *);
int main(int argc, char **argv) {
  if (argc > 1 && strcmp(argv[1], "selftest") == 0) {
    printf("P 1 8 1 300\nD 1\nxE 1\nP 1 8 1 300\nD 1\nxE 1\nF 2\n");
    return SELFTEST_EXIT;
  }
  return 2;
}
SRC
  local slices=("$arch")
  [ "$arch" != universal ] || slices=(arm64 x86_64)
  local slice code
  for slice in "${slices[@]}"; do
    code="$selftest_exit"
    [ "$slice" != x86_64 ] || code="$x86_exit"
    clang -arch "$slice" -mmacosx-version-min="$minos" -isysroot "$sdk" -o "$dir/main-$slice" "$dir/main.c"
    clang -arch "$slice" -mmacosx-version-min="$minos" -isysroot "$sdk" -DSELFTEST_EXIT="$code" -o "$dir/helper-$slice" "$dir/helper.c"
  done
  if [ "${#slices[@]}" -eq 1 ]; then
    cp "$dir/main-$arch" "$app/Contents/MacOS/MFC Desk"
    cp "$dir/helper-$arch" "$app/Contents/Helpers/mfc7360n-scan"
  else
    lipo -create "$dir"/main-arm64 "$dir"/main-x86_64 -output "$app/Contents/MacOS/MFC Desk"
    lipo -create "$dir"/helper-arm64 "$dir"/helper-x86_64 -output "$app/Contents/Helpers/mfc7360n-scan"
  fi
  codesign --force --sign - --timestamp=none "$app/Contents/Helpers/mfc7360n-scan" 2> /dev/null
  codesign --force --sign - --timestamp=none "$app/Contents/MacOS/MFC Desk" 2> /dev/null
  codesign --force --sign - --timestamp=none "$app" 2> /dev/null
  (cd "$app" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256) > "$dir/build/app/MANIFEST.txt"
}

build_dmg() { (cd "$1" && SOURCE_DATE_EPOCH=1700000000 "$1/scripts/make-dmg.sh"); }

D="$TMP/dmg-good"
fake_app "$D"
expect_pass "make-dmg builds and re-verifies the mounted image" build_dmg "$D"
[ -f "$D/dist/MFC-Desk-$V-universal.dmg" ] && ok "dmg present after success" || bad "dmg present after success"
expect_pass "make-dmg --verify-dmg accepts the good image" "$D/scripts/make-dmg.sh" --verify-dmg "$D/dist/MFC-Desk-$V-universal.dmg"
expect_fail "make-dmg refuses a missing SOURCE_DATE_EPOCH" "SOURCE_DATE_EPOCH" env -u SOURCE_DATE_EPOCH "$D/scripts/make-dmg.sh"

T="$TMP/dmg-tampered"
mkdir -p "$T"
good="$D/dist/MFC-Desk-$V-universal.dmg"
hdiutil convert "$good" -format UDRW -o "$T/rw.dmg" > /dev/null 2>&1
mkdir -p "$T/mnt"
hdiutil attach "$T/rw.dmg" -nobrowse -noautoopen -mountpoint "$T/mnt" > /dev/null 2>&1
echo tampered >> "$T/mnt/MFC Desk.app/Contents/Resources/data.txt"
hdiutil detach "$T/mnt" -force > /dev/null 2>&1
hdiutil convert "$T/rw.dmg" -format UDZO -o "$T/tampered.dmg" > /dev/null 2>&1
expect_fail "tampered mounted image is rejected" "" "$D/scripts/make-dmg.sh" --verify-dmg "$T/tampered.dmg"

B="$TMP/dmg-sig"
fake_app "$B"
echo tampered >> "$B/build/app/MFC Desk.app/Contents/Resources/data.txt"
expect_fail "broken signature is rejected" "" build_dmg "$B"
[ ! -f "$B/dist/MFC-Desk-$V-universal.dmg" ] && ok "no dmg after broken signature" || bad "dmg exists after broken signature"

M="$TMP/dmg-manifest"
fake_app "$M"
echo "0000000000000000000000000000000000000000000000000000000000000000  ./Contents/Resources/data.txt" > "$M/build/app/MANIFEST.txt"
expect_fail "manifest mismatch is rejected" "differ from MANIFEST" build_dmg "$M"
[ ! -f "$M/dist/MFC-Desk-$V-universal.dmg" ] && ok "no dmg after manifest mismatch" || bad "dmg exists after manifest mismatch"

X="$TMP/dmg-thin"
fake_app "$X" arm64
expect_fail "thin arm64-only binary is rejected" "" build_dmg "$X"
[ ! -f "$X/dist/MFC-Desk-$V-universal.dmg" ] && ok "no dmg after thin arm64 binary" || bad "dmg exists after thin arm64 binary"

O="$TMP/dmg-minos"
fake_app "$O" universal 26.0
expect_fail "wrong minos is rejected" "minos" build_dmg "$O"

S="$TMP/dmg-selftest"
fake_app "$S" universal 14.0 1
expect_fail "failing helper selftest is rejected" "selftest" build_dmg "$S"
[ ! -f "$S/dist/MFC-Desk-$V-universal.dmg" ] && ok "no dmg after failing selftest" || bad "dmg exists after failing selftest"

host_runs() { arch "-$1" /usr/bin/true 2> /dev/null; }
if [ "$(uname -m)" = arm64 ]; then OTHER=x86_64; else OTHER=arm64; fi

if host_runs "$OTHER"; then
  Q="$TMP/dmg-slice"
  fake_app "$Q" universal 14.0 0 1
  if [ "$OTHER" = x86_64 ]; then
    expect_fail "failing $OTHER helper selftest is rejected" "selftest failed ($OTHER)" build_dmg "$Q"
  else
    echo "NOTE: failing-slice selftest not run for $OTHER"
  fi
  [ ! -f "$Q/dist/MFC-Desk-$V-universal.dmg" ] && ok "no dmg after failing $OTHER slice" || bad "dmg exists after failing $OTHER slice"
else
  Q="$TMP/dmg-noslice"
  fake_app "$Q"
  out="$(build_dmg "$Q" 2>&1)"
  printf '%s' "$out" | grep -q "NOTE: helper selftest not run for $OTHER" && ok "missing $OTHER slice host prints a NOTE" || bad "missing $OTHER slice host prints a NOTE"
  [ -f "$Q/dist/MFC-Desk-$V-universal.dmg" ] && ok "dmg built when the $OTHER slice cannot run" || bad "dmg built when the $OTHER slice cannot run"
  rm -rf "$Q/dist"
  MFC_REQUIRE_ALL_SLICES=1 expect_fail "all slices required but $OTHER cannot run" "cannot run the $OTHER slice" build_dmg "$Q"
  [ ! -f "$Q/dist/MFC-Desk-$V-universal.dmg" ] && ok "no dmg when a required slice cannot run" || bad "dmg exists when a required slice cannot run"
fi

R3="$TMP/repo-noexport"
make_repo "$R3"
sed -i '' '/^export MFC_REQUIRE_ALL_SLICES=1$/d' "$R3/scripts/release.sh"
git -C "$R3" add -A
git -C "$R3" -c user.name=tester -c user.email=none commit -q --amend -m "stub tree"
expect_fail "release.sh without the slice export is caught by its stubs" "MFC_REQUIRE_ALL_SLICES not exported" env -u MFC_REQUIRE_ALL_SLICES "$R3/scripts/release.sh" "$V"
grep -q '^export MFC_REQUIRE_ALL_SLICES=1$' "$ROOT/scripts/release.sh" && ok "release.sh exports MFC_REQUIRE_ALL_SLICES=1" || bad "release.sh exports MFC_REQUIRE_ALL_SLICES=1"

if grep -qE 'NSBonjourServices|NSLocalNetworkUsageDescription' "$ROOT/app/AppResources/Info.plist"; then bad "Info.plist has Bonjour or local network keys"; else ok "Info.plist has no Bonjour or local network keys"; fi
[ "$(plutil -extract CFBundleIdentifier raw "$ROOT/app/AppResources/Info.plist")" = "io.github.frankiema77.mfcdesk" ] && ok "bundle identifier" || bad "bundle identifier"

if [ -f "$ROOT/scripts/fetch-sources.sh" ] && [ -f "$ROOT/THIRD-PARTY-NOTICES.md" ]; then
  pins_ok=1
  while read -r commit; do
    grep -q "$commit" "$ROOT/THIRD-PARTY-NOTICES.md" || { pins_ok=0; echo "notice lacks pin $commit"; }
  done < <(awk '/^fetch [A-Za-z0-9._-]+ https?:\/\// {print $5}' "$ROOT/scripts/fetch-sources.sh")
  [ "$pins_ok" -eq 1 ] && ok "THIRD-PARTY-NOTICES.md pins match fetch-sources.sh" || bad "THIRD-PARTY-NOTICES.md pins match fetch-sources.sh"
fi

echo
echo "passed $PASS, failed $FAIL"
[ "$FAIL" -eq 0 ]
