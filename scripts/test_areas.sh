#!/bin/sh
# Runs the package tests for the given areas, as printed by scripts/changed_areas.sh. Areas without tests are ignored.
# Usage: scripts/test_areas.sh <area...>
set -eu
cd "$(dirname "$0")/.."
areas=" $* " status=0 kit=""

has() { case $areas in *" $1 "*) ;; *) return 1;; esac; }
run() { "$@" || status=1; }

if has scanner; then run swift test --package-path Packages/CardScanner; fi
if has kit; then kit="--filter KortopiaKitTests"; fi
if has logic; then kit="$kit --filter AppLogicTests"; fi
if [ -n "$kit" ]; then run swift test --package-path Packages/KortopiaKit $kit; fi
exit $status
