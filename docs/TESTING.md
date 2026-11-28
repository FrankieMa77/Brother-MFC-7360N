# Testing

One entry point runs every automated check, locally and in CI:

```
scripts/test-all.sh
```

It runs, in order: `check-public.sh`, the `coverage.sh` self-test, `swift test --enable-code-coverage` (scratch path `build/swift-tests`), `coverage.sh`, `test-setup.sh`, `test-native.sh`, and `verify-binary.sh` on every native binary in `build/native`. Every script must exist and be executable; a missing one fails the run. Any suite that reports a skipped test fails the run, with one exception: a skip in `test-native.sh` whose line is `SKIP replay-adf-2sheet:` (the optional ADF replay trace). The real-helper selftest in LocalScanKitTests reads the helper path from `MFC_SCAN_HELPER` (set by `test-all.sh`) and fails when the binary is absent. Exit code is non-zero if anything failed; all suites still run so one report lists every failure.

## Coverage gates

`scripts/coverage.sh` runs `llvm-cov export` over every test bundle with the merged profile and computes line coverage per module for files under `app/Sources/<Module>/`. Gates live in `scripts/coverage-gates.txt`:

- `total <percent>`: whole-package gate.
- `module <Name> <percent>`: per-module gate.
- `exclude <Module> <File.swift>`: one file removed from the denominator.

Rules, all failing the build:

- a module below its gate, or the whole package below its gate;
- a source file in a gated module that is neither in the coverage report nor listed as excluded;
- an exclusion naming a file that does not exist or a module without a gate;
- missing or empty profile data.

Exclusions are explicit file names: SwiftUI view files and the live adapters (`AppleScriptRunner`, the IOKit `DevicePresence` adapter) once those files exist. Add a file to the list only if it is a thin live adapter or a view; sessions, models and view models are never excluded. Gates may be lowered only with the owner's sign-off.

The table is printed and written to `build/reports/coverage.txt`.

## Self-test

`scripts/test-coverage.sh` drives `coverage.sh` with canned `llvm-cov export` JSON under `scripts/fixtures/coverage/` and checks the pass case, a module below gate, a total below gate, an unlisted file missing from the report, empty data, missing profile data and a stale exclusion.

## CI

`.github/workflows/ci.yml` runs on push and pull request on the `macos-26` arm64 runner with Xcode 26.5 selected through `DEVELOPER_DIR`; it fails when the SDK major is not 26. It calls only repository scripts, caches `third_party` keyed by the hash of `scripts/fetch-sources.sh` and `patches/`, and uploads the coverage report and the disk image as workflow artifacts. If the runner image drops Xcode 26.5, change the path in the workflow.
