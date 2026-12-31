#!/bin/sh
# Runs the package tests for the given areas, as printed by scripts/changed_areas.sh. Areas without tests are ignored.
# Usage: scripts/test_areas.sh <area...>
set -eu
cd "$(dirname "$0")/.."
areas=" $* " status=0 kit=""

# Swift Testing starts every test at once by default, and a test's time limit counts from that
# moment, so on a slow machine the wait for a turn alone can exceed the limit. Let at most one
# test per core run at once: a test's limit then starts when it gets its turn, not when the run
# begins, and a test that really hangs still stops by itself and is named. A testing library that
# doesn't know the variable ignores it, which is no worse than today.
export SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=$(sysctl -n hw.ncpu 2>/dev/null || echo 4)

has() { case $areas in *" $1 "*) ;; *) return 1;; esac; }
run() { "$@" || status=1; }

if has scanner; then run swift test --package-path Packages/CardScanner; fi
if has kit; then kit="--filter KortopiaKitTests"; fi
if has logic; then kit="$kit --filter AppLogicTests"; fi
if [ -n "$kit" ]; then run swift test --package-path Packages/KortopiaKit $kit; fi
exit $status
