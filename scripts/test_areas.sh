#!/bin/sh
# Runs the package tests for the given areas, as printed by scripts/changed_areas.sh. Areas without tests are ignored.
# Usage: scripts/test_areas.sh <area...>   (BASE: the ref new card ids are compared with, origin/main without it)
set -eu
cd "$(dirname "$0")/.."
areas=" $* " status=0 kit=""

has() { case $areas in *" $1 "*) ;; *) return 1;; esac; }
run() { "$@" || status=1; }

if has scanner; then
  run python3 -I Packages/CardScanner/Tools/test_tcgdex.py
  run swift test --package-path Packages/CardScanner --skip CardDataTests
fi
if has cards; then
  run swift test --package-path Packages/CardScanner --filter CardDataTests
  if [ -f scripts/check_card_ids.sh ]; then run scripts/check_card_ids.sh "${BASE:-origin/main}"; fi
fi
if has kit; then kit="--filter KortopiaKitTests"; fi
if has logic; then kit="$kit --filter AppLogicTests"; fi
if [ -n "$kit" ]; then run swift test --package-path Packages/KortopiaKit $kit; fi
exit $status
