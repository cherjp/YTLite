#!/usr/bin/env bash
set -euo pipefail
# Runs the Foundation-only core tests on macOS (where Xcode command line tools exist).
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
xcrun clang -fobjc-arc -fblocks -I"$ROOT/include" \
  "$ROOT/tests/core_tests.m" \
  "$ROOT/src/MPCUpdateParser.m" \
  "$ROOT/src/MPCActivity.m" \
  -framework Foundation -framework CoreFoundation \
  -o "$TMP/mpc-core-tests"
"$TMP/mpc-core-tests"
# CI trigger
